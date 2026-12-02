package agy

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"
)

// BrainMCPServer describes a stdio MCP server attached to an ACP CLI Brain session.
type BrainMCPServer struct {
	Name    string            `json:"name"`
	Command string            `json:"command"`
	Args    []string          `json:"args"`
	Env     []BrainMCPEnvItem `json:"env"`
}

// BrainMCPEnvItem represents an env entry in the ACP mcpServers schema.
type BrainMCPEnvItem struct {
	Name  string `json:"name"`
	Value string `json:"value"`
}

// BrainACPOptions configures a dedicated ACP CLI session acting purely as a Bot Brain.
type BrainACPOptions struct {
	AgentID      string // e.g. "agy"
	BrainDir     string // isolated directory without project source code
	Model        string // optional model override
	Effort       string // optional reasoning effort (low|medium|high|xhigh|max)
	SystemPrompt string // optional system prompt appended via ACP _meta
	MCPServers   []BrainMCPServer
	AllowedMCP   string // MCP tool prefix/server name allowed to auto-approve (e.g. "frog_")
}

// BrainACPSession wraps an isolated ACP CLI session whose built-in write/exec tools
// are strictly blocked while its Frog Bot MCP tools are auto-approved.
type BrainACPSession struct {
	client    *acpClient
	sessionID string
	agentID   string

	mu      sync.Mutex
	onDelta func(kind, text string)
	closed  bool
}

// IsAllowedBrainTool returns true ONLY for Frog Bot MCP tools; all built-in local
// file-write, shell, and command tools are rejected so the CLI stays pure-brain.
func IsAllowedBrainTool(name, title, allowedPrefix string) bool {
	if allowedPrefix == "" {
		allowedPrefix = "frog_"
	}
	check := func(s string) bool {
		low := strings.ToLower(strings.TrimSpace(s))
		if low == "" {
			return false
		}
		if strings.HasPrefix(low, allowedPrefix) {
			return true
		}
		if strings.Contains(low, "__"+allowedPrefix) ||
			strings.Contains(low, "frog-bot") ||
			strings.Contains(low, "frog_bot") ||
			strings.Contains(low, "mcp__frog") {
			return true
		}
		return false
	}
	return check(name) || check(title)
}

func chooseBrainPermOption(req permWireRequest, allowedPrefix string) string {
	allowed := IsAllowedBrainTool(req.ToolCall.Name, req.ToolCall.Title, allowedPrefix)
	if allowed {
		for _, opt := range req.Options {
			k := strings.ToLower(opt.Kind + " " + opt.OptionID + " " + opt.Name)
			if strings.Contains(k, "allow_once") || strings.Contains(k, "allow_always") || strings.Contains(k, "allow") {
				return opt.OptionID
			}
		}
		if len(req.Options) > 0 {
			return req.Options[0].OptionID
		}
		return ""
	}
	for _, opt := range req.Options {
		k := strings.ToLower(opt.Kind + " " + opt.OptionID + " " + opt.Name)
		if strings.Contains(k, "reject") || strings.Contains(k, "deny") || strings.Contains(k, "cancel") {
			return opt.OptionID
		}
	}
	return ""
}

// OpenBrainACP starts an isolated ACP CLI session wired to Frog Bot's MCP bridge.
func OpenBrainACP(ctx context.Context, opts BrainACPOptions) (*BrainACPSession, error) {
	agentID := strings.ToLower(strings.TrimSpace(opts.AgentID))
	if agentID == "" {
		agentID = "agy"
	}
	exe, err := ResolveAgentBinary(agentID)
	if err != nil {
		return nil, err
	}
	if opts.BrainDir != "" {
		if err := os.MkdirAll(opts.BrainDir, 0o700); err != nil {
			return nil, err
		}
	}

	acpArgs := []string{"acp"}
	for _, sp := range agentCatalog {
		if sp.ID == agentID && len(sp.ACPArgs) > 0 {
			acpArgs = append([]string(nil), sp.ACPArgs...)
			break
		}
	}

	sess := &BrainACPSession{agentID: agentID}
	onUpdate := func(sid string, raw json.RawMessage) {
		var u acpWireUpdate
		if json.Unmarshal(raw, &u) != nil {
			return
		}
		text := extractTextChunk(u.Content, u.Delta, u.Text)
		if text == "" {
			return
		}
		sess.mu.Lock()
		cb := sess.onDelta
		sess.mu.Unlock()
		if cb == nil {
			return
		}
		switch u.SessionUpdate {
		case "agent_thought_chunk":
			cb("thinking", text)
		case "agent_message_chunk":
			cb("text", text)
		}
	}
	onPerm := func(_ context.Context, req permWireRequest) string {
		return chooseBrainPermOption(req, opts.AllowedMCP)
	}

	client, err := startACPClient(exe, acpArgs, nil, onUpdate, onPerm, nil)
	if err != nil {
		return nil, err
	}
	sess.client = client

	mcpServers := opts.MCPServers
	if mcpServers == nil {
		mcpServers = []BrainMCPServer{}
	}
	params := map[string]any{
		"cwd":        opts.BrainDir,
		"mcpServers": mcpServers,
	}
	if strings.TrimSpace(opts.SystemPrompt) != "" {
		params["_meta"] = map[string]any{
			"antigravity": map[string]any{
				"systemPrompt": map[string]any{
					"append": opts.SystemPrompt,
				},
			},
		}
	}

	callCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	var res acpSessionMetaResp
	if err := client.call(callCtx, "session/new", params, &res); err != nil {
		client.Close()
		return nil, fmt.Errorf("初始化 %s 大脑会话失败：%w", agentID, err)
	}
	if res.SessionID == "" {
		client.Close()
		return nil, fmt.Errorf("%s 未返回会话 ID", agentID)
	}
	sess.sessionID = res.SessionID

	if model := strings.TrimSpace(opts.Model); model != "" && model != "default" {
		mCtx, mCancel := context.WithTimeout(ctx, 10*time.Second)
		_ = client.call(mCtx, "session/set_config_option", map[string]any{
			"sessionId": sess.sessionID,
			"configId":  "model",
			"value":     model,
		}, nil)
		mCancel()
	}
	if effort := strings.ToLower(strings.TrimSpace(opts.Effort)); effort != "" && effort != "default" {
		eCtx, eCancel := context.WithTimeout(ctx, 10*time.Second)
		_ = client.call(eCtx, "session/set_config_option", map[string]any{
			"sessionId": sess.sessionID,
			"configId":  "effort",
			"value":     effort,
		}, nil)
		eCancel()
	}

	return sess, nil
}

// RunTurn sends one user/system prompt turn into the persistent ACP Brain session and streams deltas.
func (s *BrainACPSession) RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
	s.mu.Lock()
	if s.closed || s.client == nil || !s.client.alive() {
		s.mu.Unlock()
		return errors.New("CLI 大脑会话已关闭")
	}
	s.onDelta = onDelta
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.onDelta = nil
		s.mu.Unlock()
	}()

	done := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			_ = s.client.notify("session/cancel", map[string]any{"sessionId": s.sessionID})
		case <-done:
		}
	}()
	defer close(done)

	var res struct {
		StopReason string `json:"stopReason"`
	}
	err := s.client.call(ctx, "session/prompt", map[string]any{
		"sessionId": s.sessionID,
		"prompt": []map[string]any{
			{"type": "text", "text": prompt},
		},
	}, &res)
	if err != nil {
		return err
	}
	return nil
}

// Alive reports whether the underlying ACP subprocess is still healthy.
func (s *BrainACPSession) Alive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return !s.closed && s.client != nil && s.client.alive()
}

// Close shuts down the ACP session cleanly.
func (s *BrainACPSession) Close() {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	c := s.client
	s.mu.Unlock()
	if c != nil {
		c.Close()
	}
}
