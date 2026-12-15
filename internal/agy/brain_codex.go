package agy

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"sync"
	"time"
)

// BrainCodexOptions configures a persistent Codex app-server session locked down
// to pure-brain mode (read-only sandbox + all local exec/patch approvals rejected + Frog MCP wired).
type BrainCodexOptions struct {
	BrainDir     string
	Model        string
	Effort       string
	SystemPrompt string
	MCPServers   []BrainMCPServer
}

// BrainCodexSession wraps a persistent `codex app-server` thread acting strictly as a Bot Brain.
type BrainCodexSession struct {
	client   *codexClient
	threadID string
	model    string
	effort   string

	mu       sync.Mutex
	onDelta  func(kind, text string)
	turnDone chan error
	closed   bool
}

// OpenBrainCodex launches an isolated Codex CLI Brain session connected to Frog Bot's MCP bridge.
func OpenBrainCodex(ctx context.Context, opts BrainCodexOptions) (*BrainCodexSession, error) {
	exe, err := ResolveAgentBinary("codex")
	if err != nil {
		return nil, err
	}
	brainDir := opts.BrainDir
	if brainDir == "" {
		brainDir = os.TempDir()
	}
	if err := os.MkdirAll(brainDir, 0o700); err != nil {
		return nil, err
	}

	sess := &BrainCodexSession{
		model:  strings.TrimSpace(opts.Model),
		effort: strings.ToLower(strings.TrimSpace(opts.Effort)),
	}

	wrapCmd := func(cmd *exec.Cmd) error {
		cmd.Dir = brainDir
		var extra []string
		for _, srv := range opts.MCPServers {
			name := strings.TrimSpace(srv.Name)
			if name == "" || strings.TrimSpace(srv.Command) == "" {
				continue
			}
			cmdJSON, _ := json.Marshal(srv.Command)
			argsJSON, _ := json.Marshal(srv.Args)
			extra = append(extra,
				"-c", fmt.Sprintf("mcp_servers.%s.command=%s", name, string(cmdJSON)),
				"-c", fmt.Sprintf("mcp_servers.%s.args=%s", name, string(argsJSON)),
			)
		}
		if sess.effort != "" && sess.effort != "default" {
			effJSON, _ := json.Marshal(sess.effort)
			extra = append(extra, "-c", "model_reasoning_effort="+string(effJSON))
		}
		if len(extra) > 0 {
			// Insert `-c ...` before `app-server` subcommand so Codex parses them as global config overrides.
			newArgs := make([]string, 0, len(cmd.Args)+len(extra))
			newArgs = append(newArgs, cmd.Args[0])
			newArgs = append(newArgs, extra...)
			newArgs = append(newArgs, cmd.Args[1:]...)
			cmd.Args = newArgs
		}
		return nil
	}

	onDelta := func(tid, kind, text string) {
		sess.mu.Lock()
		match := sess.threadID == "" || tid == sess.threadID
		cb := sess.onDelta
		sess.mu.Unlock()
		if match && cb != nil {
			cb(kind, text)
		}
	}
	onPerm := func(_ context.Context, _ string, req permWireRequest) string {
		if IsAllowedBrainTool(req.ToolCall.Name, req.ToolCall.Title, "frog_") {
			return "accept"
		}
		return "decline"
	}
	onTurnEnd := func(tid string, terr error) {
		sess.mu.Lock()
		match := sess.threadID == "" || tid == sess.threadID
		ch := sess.turnDone
		if match {
			sess.turnDone = nil
		}
		sess.mu.Unlock()
		if match && ch != nil {
			ch <- terr
		}
	}
	onDead := func(err error) {
		sess.mu.Lock()
		ch := sess.turnDone
		sess.turnDone = nil
		sess.mu.Unlock()
		if ch != nil {
			if err == nil {
				err = errors.New("Codex 大脑会话已退出")
			}
			ch <- err
		}
	}

	client, err := startCodexClient(exe, wrapCmd, onDelta, nil, onPerm, onTurnEnd, onDead)
	if err != nil {
		return nil, fmt.Errorf("启动 Codex 大脑失败：%w", err)
	}
	sess.client = client

	params := map[string]any{
		"cwd":            brainDir,
		"approvalPolicy": "untrusted",
		"sandbox":        "read-only",
	}
	if sess.model != "" && sess.model != "default" {
		params["model"] = sess.model
	}
	if sp := strings.TrimSpace(opts.SystemPrompt); sp != "" {
		params["baseInstructions"] = sp
	}

	var res struct {
		Thread struct {
			ID string `json:"id"`
		} `json:"thread"`
		ThreadID string `json:"threadId"`
	}
	callCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	if err := client.call(callCtx, "thread/start", params, &res); err != nil {
		client.Close()
		return nil, fmt.Errorf("初始化 Codex 大脑线程失败：%w", err)
	}
	tid := res.Thread.ID
	if tid == "" {
		tid = res.ThreadID
	}
	if tid == "" {
		client.Close()
		return nil, errors.New("Codex 未返回线程 ID")
	}
	sess.threadID = tid
	return sess, nil
}

func (s *BrainCodexSession) RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
	s.mu.Lock()
	if s.closed || s.client == nil || !s.client.alive() {
		s.mu.Unlock()
		return errors.New("Codex 大脑会话已关闭")
	}
	ch := make(chan error, 1)
	s.onDelta = onDelta
	s.turnDone = ch
	s.mu.Unlock()

	defer func() {
		s.mu.Lock()
		s.onDelta = nil
		if s.turnDone == ch {
			s.turnDone = nil
		}
		s.mu.Unlock()
	}()

	params := map[string]any{
		"threadId": s.threadID,
		"input": []map[string]any{
			{"type": "text", "text": prompt},
		},
	}
	if s.model != "" && s.model != "default" {
		params["model"] = s.model
	}
	if s.effort != "" && s.effort != "default" {
		params["effort"] = s.effort
	}

	startCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	err := s.client.call(startCtx, "turn/start", params, nil)
	cancel()
	if err != nil {
		return err
	}

	select {
	case terr := <-ch:
		return terr
	case <-ctx.Done():
		_ = s.client.writeRaw(map[string]any{
			"jsonrpc": "2.0",
			"method":  "turn/interrupt",
			"params":  map[string]any{"threadId": s.threadID},
		})
		return ctx.Err()
	}
}

func (s *BrainCodexSession) Alive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return !s.closed && s.client != nil && s.client.alive()
}

func (s *BrainCodexSession) Close() {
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
