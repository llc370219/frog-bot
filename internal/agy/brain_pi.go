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

// BrainPiOptions configures a persistent Pi (`pi --mode rpc`) session locked down
// to pure-brain mode (--no-builtin-tools + ephemeral agent-dir with Frog MCP server).
type BrainPiOptions struct {
	BrainDir     string
	Model        string
	Effort       string
	SystemPrompt string
	MCPServers   []BrainMCPServer
}

// BrainPiSession wraps a persistent `pi --mode rpc` process acting strictly as a Bot Brain.
type BrainPiSession struct {
	runner      *piSessionRunner
	agentDir    string
	sessionFile string

	mu      sync.Mutex
	onDelta func(kind, text string)
	closed  bool
}

// OpenBrainPi launches an isolated Pi CLI Brain session wired to Frog Bot's MCP bridge.
func OpenBrainPi(_ context.Context, opts BrainPiOptions) (*BrainPiSession, error) {
	exe, err := ResolveAgentBinary("pi")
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

	ephemeralDir := filepath.Join(brainDir, "pi-brain-"+newShortID("dir"))
	if err := os.MkdirAll(ephemeralDir, 0o700); err != nil {
		return nil, err
	}

	// Link user's native Pi auth & model catalogs so Pi reuses official credentials without copying secrets.
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		nativeDir := filepath.Join(home, ".pi", "agent")
		for _, name := range []string{"auth.json", "models.json", "models-store.json", "settings.json"} {
			src := filepath.Join(nativeDir, name)
			if _, stErr := os.Stat(src); stErr == nil {
				dst := filepath.Join(ephemeralDir, name)
				if err := os.Symlink(src, dst); err != nil {
					if raw, rErr := os.ReadFile(src); rErr == nil {
						_ = os.WriteFile(dst, raw, 0o600)
					}
				}
			}
		}
	}

	// Write isolated mcp.json exposing ONLY the Frog Bot MCP server directly to the model.
	mcpMap := map[string]any{}
	for _, srv := range opts.MCPServers {
		name := strings.TrimSpace(srv.Name)
		if name == "" || strings.TrimSpace(srv.Command) == "" {
			continue
		}
		entry := map[string]any{
			"command":  srv.Command,
			"args":     srv.Args,
			"exposure": "direct",
		}
		if len(srv.Env) > 0 {
			envMap := map[string]string{}
			for _, kv := range srv.Env {
				if kv.Name != "" {
					envMap[kv.Name] = kv.Value
				}
			}
			if len(envMap) > 0 {
				entry["env"] = envMap
			}
		}
		mcpMap[name] = entry
	}
	mcpRaw, err := json.MarshalIndent(map[string]any{"mcpServers": mcpMap}, "", "  ")
	if err != nil {
		_ = os.RemoveAll(ephemeralDir)
		return nil, err
	}
	if err := os.WriteFile(filepath.Join(ephemeralDir, "mcp.json"), mcpRaw, 0o600); err != nil {
		_ = os.RemoveAll(ephemeralDir)
		return nil, err
	}

	sessionFile := filepath.Join(ephemeralDir, "session.jsonl")
	sess := &BrainPiSession{
		agentDir:    ephemeralDir,
		sessionFile: sessionFile,
	}

	args := []string{
		"--mode", "rpc",
		"--no-builtin-tools",
		"--no-extensions",
		"--no-skills",
		"--no-prompt-templates",
		"--agent-dir", ephemeralDir,
		"--session", sessionFile,
	}
	if m := strings.TrimSpace(opts.Model); m != "" && !strings.EqualFold(m, "default") {
		args = append(args, "--model", m)
	}
	if effort := strings.ToLower(strings.TrimSpace(opts.Effort)); effort != "" && effort != "default" {
		args = append(args, "--thinking", effort)
	}
	if sp := strings.TrimSpace(opts.SystemPrompt); sp != "" {
		args = append(args, "--system-prompt", sp)
	}

	r := &piSessionRunner{
		exe:         exe,
		cwd:         brainDir,
		model:       strings.TrimSpace(opts.Model),
		sessionFile: sessionFile,
		onDelta: func(kind, text string) {
			sess.mu.Lock()
			cb := sess.onDelta
			sess.mu.Unlock()
			if cb != nil {
				cb(kind, text)
			}
		},
		onTool: func(_ ToolCall) {},
	}

	cmd := exec.Command(exe, args...)
	procutil.HideWindow(cmd)
	cmd.Dir = brainDir
	cmd.Env = buildChildEnv(exe)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		_ = os.RemoveAll(ephemeralDir)
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		_ = os.RemoveAll(ephemeralDir)
		return nil, err
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		_ = stdin.Close()
		_ = os.RemoveAll(ephemeralDir)
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		_ = os.RemoveAll(ephemeralDir)
		return nil, fmt.Errorf("无法启动 Pi 大脑：%w", err)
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

func (s *BrainPiSession) RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
	s.mu.Lock()
	if s.closed || s.runner == nil {
		s.mu.Unlock()
		return errors.New("Pi 大脑会话已关闭")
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

func (s *BrainPiSession) Alive() bool {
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

func (s *BrainPiSession) Close() {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	r := s.runner
	dir := s.agentDir
	s.mu.Unlock()
	if r != nil {
		r.Close()
	}
	if dir != "" {
		_ = os.RemoveAll(dir)
	}
}
