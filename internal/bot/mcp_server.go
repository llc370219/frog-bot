package bot

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"frogbot/internal/onefrog"
)

const frogMCPToolPrefix = "frog_"

// botMCPServer is a per-Bot loopback-only HTTP JSON-RPC 2.0 MCP server.
// CLI Brain sessions (agy acp / claude --mcp-config) connect to it via `frogbot mcp-bridge`
// so all Bot memory, focus, approval cards, vault redaction, and multi-agent dispatches
// stay strictly inside Frog Bot's Go security boundary.
type botMCPServer struct {
	bot      *Bot
	token    string
	listener net.Listener
	srv      *http.Server
	url      string

	mu     sync.Mutex
	onTool func(name string, args json.RawMessage)
}

type mcpRPCRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type mcpRPCResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Result  any             `json:"result,omitempty"`
	Error   *mcpRPCError    `json:"error,omitempty"`
}

type mcpRPCError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func startBotMCPServer(b *Bot) (*botMCPServer, error) {
	var tb [32]byte
	if _, err := rand.Read(tb[:]); err != nil {
		return nil, err
	}
	tok := hex.EncodeToString(tb[:])
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	ms := &botMCPServer{
		bot:      b,
		token:    tok,
		listener: ln,
		url:      fmt.Sprintf("http://%s/mcp", ln.Addr().String()),
	}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /mcp", ms.handleRPC)
	ms.srv = &http.Server{
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
	}
	go func() {
		_ = ms.srv.Serve(ln)
	}()
	return ms, nil
}

func (m *botMCPServer) URL() string   { return m.url }
func (m *botMCPServer) Token() string { return m.token }

func (m *botMCPServer) SetToolHook(fn func(name string, args json.RawMessage)) {
	m.mu.Lock()
	m.onTool = fn
	m.mu.Unlock()
}

func (m *botMCPServer) Close() {
	if m == nil || m.srv == nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	_ = m.srv.Shutdown(ctx)
}

// pureBrainTools returns the Bot's chat & orchestration tools exposed over MCP,
// deliberately excluding direct local workspace file-write tools so CLI Brain stays pure-brain.
func (m *botMCPServer) pureBrainTools() []onefrog.Tool {
	if m.bot == nil || m.bot.chatTool == nil {
		return nil
	}
	specs := m.bot.chatTool.Specs()
	out := make([]onefrog.Tool, 0, len(specs))
	for _, sp := range specs {
		switch sp.Name {
		case "write_file", "edit_file":
			// CLI Brain must delegate code/file edits to worker CLIs or background tasks.
			continue
		default:
			if t := m.bot.chatTool.Get(sp.Name); t != nil {
				out = append(out, t)
			}
		}
	}
	return out
}

func (m *botMCPServer) lookupTool(mcpName string) (onefrog.Tool, string) {
	orig := strings.TrimPrefix(mcpName, frogMCPToolPrefix)
	for _, t := range m.pureBrainTools() {
		if t.Name() == orig || frogMCPToolPrefix+t.Name() == mcpName {
			return t, t.Name()
		}
	}
	return nil, orig
}

func (m *botMCPServer) handleRPC(w http.ResponseWriter, r *http.Request) {
	auth := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	if subtle.ConstantTimeCompare([]byte(auth), []byte(m.token)) != 1 {
		http.Error(w, "unauthorized", http.StatusUnauthorized)
		return
	}
	raw, err := io.ReadAll(io.LimitReader(r.Body, 4<<20))
	if err != nil {
		http.Error(w, "read error", http.StatusBadRequest)
		return
	}
	var req mcpRPCRequest
	if err := json.Unmarshal(raw, &req); err != nil {
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			Error:   &mcpRPCError{Code: -32700, Message: "parse error"},
		})
		return
	}
	// JSON-RPC notification (no id): acknowledge with 204 No Content.
	if len(req.ID) == 0 || string(req.ID) == "null" {
		w.WriteHeader(http.StatusNoContent)
		return
	}

	switch req.Method {
	case "initialize":
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"protocolVersion": "2024-11-05",
				"capabilities": map[string]any{
					"tools": map[string]any{"listChanged": false},
				},
				"serverInfo": map[string]any{
					"name":    "frog-bot",
					"version": currentVersion(),
				},
			},
		})
	case "ping":
		writeMCPJSON(w, mcpRPCResponse{JSONRPC: "2.0", ID: req.ID, Result: map[string]any{}})
	case "tools/list":
		tools := m.pureBrainTools()
		items := make([]map[string]any, 0, len(tools))
		for _, t := range tools {
			var schema any = map[string]any{"type": "object", "properties": map[string]any{}}
			if rawSchema := t.Schema(); len(rawSchema) > 0 {
				var parsed any
				if json.Unmarshal(rawSchema, &parsed) == nil {
					schema = parsed
				}
			}
			items = append(items, map[string]any{
				"name":        frogMCPToolPrefix + t.Name(),
				"description": t.Description(),
				"inputSchema": schema,
			})
		}
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result:  map[string]any{"tools": items},
		})
	case "tools/call":
		m.handleToolCall(w, r.Context(), req)
	default:
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Error:   &mcpRPCError{Code: -32601, Message: "method not found: " + req.Method},
		})
	}
}

func (m *botMCPServer) handleToolCall(w http.ResponseWriter, ctx context.Context, req mcpRPCRequest) {
	var p struct {
		Name      string          `json:"name"`
		Arguments json.RawMessage `json:"arguments"`
	}
	if err := json.Unmarshal(req.Params, &p); err != nil {
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Error:   &mcpRPCError{Code: -32602, Message: "invalid params"},
		})
		return
	}
	tool, origName := m.lookupTool(p.Name)
	if tool == nil {
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"isError": true,
				"content": []map[string]string{{"type": "text", "text": "未授权或不存在的工具：" + p.Name}},
			},
		})
		return
	}
	args := p.Arguments
	if len(args) == 0 || string(args) == "null" {
		args = json.RawMessage(`{}`)
	}

	m.mu.Lock()
	hook := m.onTool
	m.mu.Unlock()
	if hook != nil {
		hook(origName, args)
	}

	env := onefrog.ToolEnv{Workspace: m.bot.cfg.Workspace, TaskID: "cli-brain"}
	var (
		out string
		err error
	)
	if m.bot.chatG != nil {
		out, err = m.bot.chatG.Execute(ctx, tool, env, args)
	} else {
		out, err = tool.Execute(ctx, env, args)
	}
	if err != nil {
		errTxt := err.Error()
		if m.bot.vault != nil {
			errTxt = m.bot.vault.Redact(errTxt)
		}
		writeMCPJSON(w, mcpRPCResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"isError": true,
				"content": []map[string]string{{"type": "text", "text": errTxt}},
			},
		})
		return
	}
	if m.bot.vault != nil {
		out = m.bot.vault.Redact(out)
	}
	writeMCPJSON(w, mcpRPCResponse{
		JSONRPC: "2.0",
		ID:      req.ID,
		Result: map[string]any{
			"isError": false,
			"content": []map[string]string{{"type": "text", "text": out}},
		},
	})
}

func writeMCPJSON(w http.ResponseWriter, resp mcpRPCResponse) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(resp)
}
