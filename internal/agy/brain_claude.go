package agy

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"

	"frogbot/internal/procutil"
)

// BrainClaudeOptions configures a persistent Claude Code stream-json session
// locked down to pure-brain mode (--tools "" + --strict-mcp-config).
type BrainClaudeOptions struct {
	BrainDir     string
	Model        string
	Effort       string
	SystemPrompt string
	MCPServers   []BrainMCPServer
}

// BrainClaudeSession wraps a persistent `claude` stream-json process with zero built-in tools
// and strict MCP-only tooling so it acts strictly as a Bot Brain.
type BrainClaudeSession struct {
	runner        *claudeSessionRunner
	mcpConfigPath string

	mu      sync.Mutex
	onDelta func(kind, text string)
	closed  bool
}

// OpenBrainClaude launches an isolated Claude Code CLI Brain session.
func OpenBrainClaude(_ context.Context, opts BrainClaudeOptions) (*BrainClaudeSession, error) {
	exe, err := ResolveAgentBinary("claude")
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

	// Write ephemeral strict MCP config file inside brainDir (0600, cleaned up on Close).
	mcpMap := map[string]any{}
	for _, srv := range opts.MCPServers {
		envMap := map[string]string{}
		for _, kv := range srv.Env {
			if kv.Name != "" {
				envMap[kv.Name] = kv.Value
			}
		}
		entry := map[string]any{
			"command": srv.Command,
			"args":    srv.Args,
		}
		if len(envMap) > 0 {
			entry["env"] = envMap
		}
		mcpMap[srv.Name] = entry
	}
	cfgRaw, err := json.MarshalIndent(map[string]any{"mcpServers": mcpMap}, "", "  ")
	if err != nil {
		return nil, err
	}
	mcpPath := filepath.Join(brainDir, "brain-mcp-"+newShortID("cfg")+".json")
	if err := os.WriteFile(mcpPath, cfgRaw, 0o600); err != nil {
		return nil, err
	}

	sess := &BrainClaudeSession{mcpConfigPath: mcpPath}
	r := &claudeSessionRunner{
		exe:   exe,
		cwd:   brainDir,
		mode:  "bypassPermissions",
		model: strings.TrimSpace(opts.Model),
		onDelta: func(kind, text string) {
			sess.mu.Lock()
			cb := sess.onDelta
			sess.mu.Unlock()
			if cb != nil {
				cb(kind, text)
			}
		},
	}

	args := []string{
		"-p",
		"--verbose",
		"--input-format", "stream-json",
		"--output-format", "stream-json",
		"--include-partial-messages",
		"--tools", "",
		"--mcp-config", mcpPath,
		"--strict-mcp-config",
		"--dangerously-skip-permissions",
	}
	if r.model != "" && r.model != "default" {
		args = append(args, "--model", r.model)
	}
	if effort := strings.ToLower(strings.TrimSpace(opts.Effort)); effort != "" && effort != "default" {
		args = append(args, "--effort", effort)
	}
	if sp := strings.TrimSpace(opts.SystemPrompt); sp != "" {
		args = append(args, "--system-prompt", sp)
	}

	cmd := exec.Command(exe, args...)
	procutil.HideWindow(cmd)
	cmd.Dir = brainDir
	cmd.Env = buildChildEnv(exe)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		_ = os.Remove(mcpPath)
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		_ = os.Remove(mcpPath)
		return nil, err
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		_ = stdin.Close()
		_ = os.Remove(mcpPath)
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		_ = os.Remove(mcpPath)
		return nil, fmt.Errorf("无法启动 Claude Code 大脑：%w", err)
	}
	r.cmd = cmd
	r.stdin = stdin

	var stderrBuf bytes.Buffer
	stderrDone := make(chan struct{})
	go func() {
		defer close(stderrDone)
		_, _ = io.Copy(&stderrBuf, io.LimitReader(stderr, 16384))
	}()
	go r.readLoop(cmd, stdout, stderrDone, &stderrBuf)

	sess.runner = r
	return sess, nil
}

func (s *BrainClaudeSession) RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
	s.mu.Lock()
	if s.closed || s.runner == nil {
		s.mu.Unlock()
		return errors.New("Claude 大脑会话已关闭")
	}
	s.onDelta = onDelta
	r := s.runner
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.onDelta = nil
		s.mu.Unlock()
	}()
	_, err := r.RunTurn(ctx, prompt)
	return err
}

func (s *BrainClaudeSession) Alive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed || s.runner == nil {
		return false
	}
	s.runner.mu.Lock()
	ok := !s.runner.closed && s.runner.cmd != nil && s.runner.stdin != nil
	s.runner.mu.Unlock()
	return ok
}

func (s *BrainClaudeSession) Close() {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	r := s.runner
	p := s.mcpConfigPath
	s.mu.Unlock()
	if r != nil {
		r.Close()
	}
	if p != "" {
		_ = os.Remove(p)
	}
}
