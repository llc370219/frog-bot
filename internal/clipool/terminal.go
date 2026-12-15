package clipool

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	maxTerminalBuffer  = 256 * 1024
	maxTerminalSession = 8
	terminalTTL        = 20 * time.Minute
)

// TerminalStartRequest launches an interactive host PTY session for CLI install / login / shell.
type TerminalStartRequest struct {
	CLI    string `json:"cli"`    // claude | codex | agy | grok | pi | ""
	Action string `json:"action"` // install | login | login_device | login_oauth | logout | shell
	Cols   int    `json:"cols"`
	Rows   int    `json:"rows"`
}

// TerminalSessionInfo describes the state and live metadata of a host PTY session.
type TerminalSessionInfo struct {
	ID                 string    `json:"id"`
	CLI                string    `json:"cli,omitempty"`
	Action             string    `json:"action"`
	Title              string    `json:"title"`
	Command            string    `json:"command,omitempty"`
	Running            bool      `json:"running"`
	ExitCode           *int      `json:"exit_code,omitempty"`
	AuthURL            string    `json:"auth_url,omitempty"`
	UserCode           string    `json:"user_code,omitempty"`
	CanOpenHostBrowser bool      `json:"can_open_host_browser"`
	Offset             int64     `json:"offset"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

// TerminalEvent is pushed over SSE (`GET /api/v2/cli/terminal/{id}/stream`).
type TerminalEvent struct {
	Type               string `json:"type"` // "output" | "meta" | "exit"
	Offset             int64  `json:"offset,omitempty"`
	Data               string `json:"data,omitempty"` // base64 raw PTY bytes
	AuthURL            string `json:"auth_url,omitempty"`
	UserCode           string `json:"user_code,omitempty"`
	CanOpenHostBrowser bool   `json:"can_open_host_browser,omitempty"`
	ExitCode           int    `json:"exit_code,omitempty"`
}

type termSub struct {
	ch chan TerminalEvent
}

type cliTerminalSession struct {
	mu          sync.Mutex
	info        TerminalSessionInfo
	pty         *ptyHandle
	writer      io.Writer
	cancel      context.CancelFunc
	browserFile string
	scriptFile  string
	done        chan struct{}

	baseOffset int64
	buf        []byte
	lineAccum  string
	subs       map[*termSub]struct{}
}

func (s *cliTerminalSession) snapshot() TerminalSessionInfo {
	s.mu.Lock()
	defer s.mu.Unlock()
	cp := s.info
	cp.Offset = s.baseOffset + int64(len(s.buf))
	return cp
}

func (s *cliTerminalSession) appendBytes(p []byte) {
	if len(p) == 0 {
		return
	}
	var (
		offset      int64
		subs        []*termSub
		metaChanged bool
		newURL      string
		newCode     string
		canHost     bool
	)

	s.mu.Lock()
	s.buf = append(s.buf, p...)
	if len(s.buf) > maxTerminalBuffer {
		trim := len(s.buf) - maxTerminalBuffer
		s.baseOffset += int64(trim)
		s.buf = append([]byte(nil), s.buf[trim:]...)
	}
	offset = s.baseOffset + int64(len(s.buf))
	s.info.Offset = offset
	s.info.UpdatedAt = time.Now()

	// Scan lines incrementally for OAuth URLs and device codes (updating to the latest seen).
	s.lineAccum += string(p)
	if len(s.lineAccum) > 8192 {
		s.lineAccum = s.lineAccum[len(s.lineAccum)-4096:]
	}
	for {
		idx := strings.IndexAny(s.lineAccum, "\r\n")
		if idx < 0 {
			break
		}
		line := strings.TrimSpace(stripANSI(s.lineAccum[:idx]))
		s.lineAccum = s.lineAccum[idx+1:]
		if line == "" {
			continue
		}
		if u, code := parseAuthOutputLine(line); u != "" || code != "" {
			if u != "" && u != s.info.AuthURL {
				s.info.AuthURL = u
				metaChanged = true
			}
			if code != "" && code != s.info.UserCode {
				s.info.UserCode = code
				metaChanged = true
			}
		}
	}
	newURL = s.info.AuthURL
	newCode = s.info.UserCode
	canHost = s.info.CanOpenHostBrowser
	for sub := range s.subs {
		subs = append(subs, sub)
	}
	s.mu.Unlock()

	ev := TerminalEvent{
		Type:   "output",
		Offset: offset,
		Data:   base64.StdEncoding.EncodeToString(p),
	}
	for _, sub := range subs {
		select {
		case sub.ch <- ev:
		default:
		}
	}
	if metaChanged {
		mev := TerminalEvent{
			Type:               "meta",
			AuthURL:            newURL,
			UserCode:           newCode,
			CanOpenHostBrowser: canHost,
		}
		for _, sub := range subs {
			select {
			case sub.ch <- mev:
			default:
			}
		}
	}
}

func (s *cliTerminalSession) updateMeta(authURL, userCode string) {
	var (
		subs    []*termSub
		changed bool
		curURL  string
		curCode string
		canHost bool
	)
	s.mu.Lock()
	if authURL != "" && authURL != s.info.AuthURL {
		s.info.AuthURL = authURL
		changed = true
	}
	if userCode != "" && userCode != s.info.UserCode {
		s.info.UserCode = userCode
		changed = true
	}
	if changed {
		s.info.UpdatedAt = time.Now()
		curURL = s.info.AuthURL
		curCode = s.info.UserCode
		canHost = s.info.CanOpenHostBrowser
		for sub := range s.subs {
			subs = append(subs, sub)
		}
	}
	s.mu.Unlock()

	if changed {
		mev := TerminalEvent{
			Type:               "meta",
			AuthURL:            curURL,
			UserCode:           curCode,
			CanOpenHostBrowser: canHost,
		}
		for _, sub := range subs {
			select {
			case sub.ch <- mev:
			default:
			}
		}
	}
}

func (s *cliTerminalSession) finish(exitCode int) {
	var subs []*termSub
	s.mu.Lock()
	s.info.Running = false
	ec := exitCode
	s.info.ExitCode = &ec
	s.info.UpdatedAt = time.Now()
	for sub := range s.subs {
		subs = append(subs, sub)
	}
	s.mu.Unlock()

	ev := TerminalEvent{
		Type:     "exit",
		ExitCode: exitCode,
	}
	for _, sub := range subs {
		select {
		case sub.ch <- ev:
		default:
		}
	}
}

func (s *cliTerminalSession) subscribe(after int64) (initial []byte, endOffset int64, info TerminalSessionInfo, sub *termSub) {
	sub = &termSub{ch: make(chan TerminalEvent, 128)}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.subs[sub] = struct{}{}
	endOffset = s.baseOffset + int64(len(s.buf))
	if after < s.baseOffset {
		after = s.baseOffset
	}
	if after < endOffset {
		start := int(after - s.baseOffset)
		if start < len(s.buf) {
			initial = append([]byte(nil), s.buf[start:]...)
		}
	}
	info = s.info
	info.Offset = endOffset
	return initial, endOffset, info, sub
}

func (s *cliTerminalSession) unsubscribe(sub *termSub) {
	s.mu.Lock()
	delete(s.subs, sub)
	s.mu.Unlock()
}

func (s *cliTerminalSession) closeNow() {
	s.mu.Lock()
	cancel := s.cancel
	p := s.pty
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	if p != nil {
		p.Close()
	}
}

// StartTerminal launches a real host PTY terminal session (like temporary SSH over Frog's encrypted tunnel).
func (m *CLIAuthManager) StartTerminal(ctx context.Context, req TerminalStartRequest) (*TerminalSessionInfo, error) {
	if ctx != nil && ctx.Err() != nil {
		return nil, ctx.Err()
	}
	cliID := strings.ToLower(strings.TrimSpace(req.CLI))
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if action == "" {
		if cliID == "" {
			action = "shell"
		} else {
			action = "login"
		}
	}
	cols, rows := req.Cols, req.Rows
	if cols <= 0 {
		cols = 80
	}
	if rows <= 0 {
		rows = 24
	}

	var spec *CLIAuthSpec
	if cliID != "" {
		sp, ok := findCLIAuthSpec(cliID)
		if !ok {
			return nil, fmt.Errorf("不支持的官方 CLI：%s（支持 claude / codex / agy / grok / pi）", cliID)
		}
		spec = &sp
	}

	title, displayCmd, shellScript, err := m.buildTerminalPlan(spec, action)
	if err != nil {
		return nil, err
	}

	m.pruneOldTerminals()

	sid := "cliterm_" + randomHexID(6)
	tctx, cancel := context.WithTimeout(context.Background(), terminalTTL)

	browserFile := filepath.Join(os.TempDir(), fmt.Sprintf("frog-term-url-%s.txt", sid))
	scriptFile := filepath.Join(os.TempDir(), fmt.Sprintf("frog-term-browser-%s.sh", sid))
	if runtime.GOOS != "windows" {
		body := fmt.Sprintf("#!/bin/sh\nprintf '%%s\\n' \"$1\" >> %q\nexit 0\n", browserFile)
		_ = os.WriteFile(scriptFile, []byte(body), 0o700)
	}

	cmd := buildInteractiveShellCmd(tctx, shellScript)
	home := m.HomeDir
	if home == "" {
		home, _ = os.UserHomeDir()
	}
	if home != "" {
		cmd.Dir = home
	}
	cmd.Env = buildAuthChildEnv("", home, scriptFile)
	// Ensure user local bin dirs are always on PATH even for non-standard shell profiles
	cmd.Env = ensureUserBinsInEnv(cmd.Env, home)

	ph, reader, writer, err := startCommandPTY(cmd, cols, rows)
	if err != nil {
		cancel()
		cleanupTempFiles(browserFile, scriptFile)
		return nil, fmt.Errorf("启动主机终端失败：%w", err)
	}

	now := time.Now()
	sess := &cliTerminalSession{
		info: TerminalSessionInfo{
			ID:                 sid,
			CLI:                cliID,
			Action:             action,
			Title:              title,
			Command:            displayCmd,
			Running:            true,
			CanOpenHostBrowser: hostSupportsDesktopBrowser(),
			CreatedAt:          now,
			UpdatedAt:          now,
		},
		pty:         ph,
		writer:      writer,
		cancel:      cancel,
		browserFile: browserFile,
		scriptFile:  scriptFile,
		done:        make(chan struct{}),
		subs:        make(map[*termSub]struct{}),
	}

	m.termMu.Lock()
	if m.terminals == nil {
		m.terminals = make(map[string]*cliTerminalSession)
	}
	m.terminals[sid] = sess
	m.termMu.Unlock()

	// Watch BROWSER interceptor file continuously so refreshed logins also update AuthURL
	go m.watchTerminalBrowserFile(tctx, sess, browserFile)

	// Pump PTY stdout/stderr bytes to buffer & subscribers
	go func() {
		defer close(sess.done)
		defer cleanupTempFiles(browserFile, scriptFile)
		buf := make([]byte, 4096)
		for {
			n, rerr := reader.Read(buf)
			if n > 0 {
				sess.appendBytes(buf[:n])
			}
			if rerr != nil {
				break
			}
		}
		exitCode := 0
		if werr := cmd.Wait(); werr != nil {
			var ee *exec.ExitError
			if errors.As(werr, &ee) {
				exitCode = ee.ExitCode()
			} else {
				exitCode = -1
			}
		}
		sess.finish(exitCode)
	}()

	snap := sess.snapshot()
	return &snap, nil
}

func (m *CLIAuthManager) buildTerminalPlan(spec *CLIAuthSpec, action string) (title, displayCmd, shellScript string, err error) {
	if action == "shell" || spec == nil {
		return "主机终端", "", "", nil
	}

	name := spec.Name
	switch action {
	case "install":
		title = "安装 " + name
		if strings.TrimSpace(spec.InstallCmd) != "" {
			displayCmd = spec.InstallCmd
			shellScript = fmt.Sprintf(
				"printf '\\033[1;36m==> 正在安装 %s\\033[0m\\r\\n$ %s\\r\\n\\r\\n'; %s; code=$?; echo; if [ $code -eq 0 ]; then printf '\\033[1;32m✓ %s 安装命令已结束（你现在可以继续输入命令或关闭终端）\\033[0m\\r\\n'; else printf '\\033[1;31m✗ 安装退出码: %%s（可直接在下方排查或重试）\\033[0m\\r\\n' \"$code\"; fi; exec \"${SHELL:-/bin/sh}\" -l",
				spec.Name, spec.InstallCmd, spec.InstallCmd, spec.Name,
			)
		} else {
			displayCmd = spec.InstallHint
			shellScript = fmt.Sprintf(
				"printf '\\033[1;33m==> %s 安装说明\\033[0m\\r\\n%s\\r\\n\\r\\n'; exec \"${SHELL:-/bin/sh}\" -l",
				spec.Name, spec.InstallHint,
			)
		}
		return title, displayCmd, shellScript, nil

	case "login", "login_device", "login_oauth":
		exe, _ := m.resolveBinary(*spec)
		bin := spec.ID
		if exe != "" {
			bin = shellJoin([]string{exe})
		}
		switch spec.ID {
		case "claude":
			title = "登录 " + name
			displayCmd = "claude auth login"
			shellScript = wrapLoginShell(displayCmd, bin+" auth login")
		case "codex":
			if action == "login_oauth" {
				title = "OAuth 登录 " + name
				displayCmd = "codex login"
				shellScript = wrapLoginShell(displayCmd, bin+" login")
			} else {
				title = "设备码登录 " + name
				displayCmd = "codex login --device-auth"
				shellScript = wrapLoginShell(displayCmd, bin+" login --device-auth")
			}
		case "agy":
			title = "登录 " + name
			if action == "login_oauth" {
				displayCmd = "agy login"
				shellScript = wrapLoginShell(displayCmd, bin+" login")
			} else {
				displayCmd = "agy login --no-browser"
				shellScript = wrapLoginShell(displayCmd, bin+" login --no-browser")
			}
		case "grok":
			if action == "login_oauth" {
				title = "OAuth 登录 " + name
				displayCmd = "grok login --oauth"
				shellScript = wrapLoginShell(displayCmd, bin+" login --oauth")
			} else {
				title = "设备码登录 " + name
				displayCmd = "grok login --device-auth"
				shellScript = wrapLoginShell(displayCmd, bin+" login --device-auth")
			}
		case "pi":
			title = "登录 " + name
			displayCmd = "pi auth login <provider>"
			shellScript = fmt.Sprintf(
				"printf '\\033[1;36m==> Pi 官方账号登录\\033[0m\\r\\n'; "+
					"printf '示例命令：\\r\\n'; "+
					"printf '  pi auth login anthropic\\r\\n'; "+
					"printf '  pi auth login openai\\r\\n'; "+
					"printf '  pi auth login google-ai-ultra\\r\\n'; "+
					"printf '  pi auth login <provider> --api-key\\r\\n'; "+
					"printf '或直接输入 pi 进入交互配置。\\r\\n\\r\\n'; "+
					"exec \"${SHELL:-/bin/sh}\" -l",
			)
		default:
			return "", "", "", fmt.Errorf("不支持的登录 CLI：%s", spec.ID)
		}
		return title, displayCmd, shellScript, nil

	default:
		return name + " 终端", "", "", nil
	}
}

func wrapLoginShell(displayCmd, execCmd string) string {
	return fmt.Sprintf(
		"printf '\\033[1;36m$ %s\\033[0m\\r\\n'; %s; code=$?; echo; "+
			"if [ $code -eq 0 ]; then printf '\\033[1;32m✓ 命令已成功退出（可直接关闭终端刷新状态）\\033[0m\\r\\n'; "+
			"else printf '\\033[1;33m! 命令已退出（退出码 %%s），可直接在下方输入命令重试\\033[0m\\r\\n' \"$code\"; fi; "+
			"exec \"${SHELL:-/bin/sh}\" -l",
		displayCmd, execCmd,
	)
}

func buildInteractiveShellCmd(ctx context.Context, script string) *exec.Cmd {
	if runtime.GOOS == "windows" {
		if script == "" {
			return exec.CommandContext(ctx, "cmd.exe")
		}
		return exec.CommandContext(ctx, "cmd.exe", "/K", script)
	}
	shell := strings.TrimSpace(os.Getenv("SHELL"))
	if shell == "" {
		for _, cand := range []string{"/bin/zsh", "/bin/bash", "/bin/sh"} {
			if _, err := os.Stat(cand); err == nil {
				shell = cand
				break
			}
		}
	}
	if shell == "" {
		shell = "/bin/sh"
	}
	if script == "" {
		return exec.CommandContext(ctx, shell, "-l")
	}
	return exec.CommandContext(ctx, shell, "-l", "-c", script)
}

func ensureUserBinsInEnv(env []string, home string) []string {
	if home == "" || runtime.GOOS == "windows" {
		return env
	}
	extraDirs := []string{
		filepath.Join(home, ".local", "bin"),
		filepath.Join(home, ".local", "npm", "bin"),
		filepath.Join(home, ".grok", "bin"),
		filepath.Join(home, ".bun", "bin"),
		"/opt/homebrew/bin",
		"/usr/local/bin",
	}
	var existingDirs []string
	for _, d := range extraDirs {
		if fi, err := os.Stat(d); err == nil && fi.IsDir() {
			existingDirs = append(existingDirs, d)
		}
	}
	if len(existingDirs) == 0 {
		return env
	}
	prefix := strings.Join(existingDirs, string(os.PathListSeparator))
	for i, kv := range env {
		if strings.HasPrefix(kv, "PATH=") {
			env[i] = "PATH=" + prefix + string(os.PathListSeparator) + strings.TrimPrefix(kv, "PATH=")
			return env
		}
	}
	return append(env, "PATH="+prefix+string(os.PathListSeparator)+os.Getenv("PATH"))
}

func (m *CLIAuthManager) watchTerminalBrowserFile(ctx context.Context, sess *cliTerminalSession, path string) {
	tk := time.NewTicker(250 * time.Millisecond)
	defer tk.Stop()
	lastSeen := ""
	for {
		select {
		case <-ctx.Done():
			return
		case <-sess.done:
			return
		case <-tk.C:
			raw, err := os.ReadFile(path)
			if err != nil || len(raw) == 0 {
				continue
			}
			lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
			for i := len(lines) - 1; i >= 0; i-- {
				u := strings.TrimSpace(lines[i])
				if (strings.HasPrefix(u, "https://") || strings.HasPrefix(u, "http://")) && u != lastSeen {
					lastSeen = u
					_, code := parseAuthOutputLine(u)
					sess.updateMeta(u, code)
					break
				}
			}
		}
	}
}

func (m *CLIAuthManager) getTerminal(id string) *cliTerminalSession {
	m.termMu.Lock()
	defer m.termMu.Unlock()
	if m.terminals == nil {
		return nil
	}
	return m.terminals[id]
}

func (m *CLIAuthManager) pruneOldTerminals() {
	m.termMu.Lock()
	defer m.termMu.Unlock()
	if len(m.terminals) < maxTerminalSession {
		return
	}
	var oldestID string
	var oldestTime time.Time
	for id, s := range m.terminals {
		snap := s.snapshot()
		if !snap.Running {
			delete(m.terminals, id)
			continue
		}
		if oldestID == "" || snap.UpdatedAt.Before(oldestTime) {
			oldestID = id
			oldestTime = snap.UpdatedAt
		}
	}
	if len(m.terminals) >= maxTerminalSession && oldestID != "" {
		if s := m.terminals[oldestID]; s != nil {
			s.closeNow()
			delete(m.terminals, oldestID)
		}
	}
}

// StreamTerminalSSE streams raw PTY bytes (base64) and live auth metadata over SSE.
func (m *CLIAuthManager) StreamTerminalSSE(w http.ResponseWriter, r *http.Request, sessionID string, after int64) {
	sess := m.getTerminal(sessionID)
	if sess == nil {
		http.NotFound(w, r)
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache, no-store")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")

	sendEvent := func(ev TerminalEvent) bool {
		raw, err := json.Marshal(ev)
		if err != nil {
			return false
		}
		if _, err := fmt.Fprintf(w, "data: %s\n\n", raw); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	initial, endOffset, info, sub := sess.subscribe(after)
	defer sess.unsubscribe(sub)

	if len(initial) > 0 {
		if !sendEvent(TerminalEvent{
			Type:   "output",
			Offset: endOffset,
			Data:   base64.StdEncoding.EncodeToString(initial),
		}) {
			return
		}
	}
	if info.AuthURL != "" || info.UserCode != "" {
		if !sendEvent(TerminalEvent{
			Type:               "meta",
			AuthURL:            info.AuthURL,
			UserCode:           info.UserCode,
			CanOpenHostBrowser: info.CanOpenHostBrowser,
		}) {
			return
		}
	}
	if !info.Running {
		ec := 0
		if info.ExitCode != nil {
			ec = *info.ExitCode
		}
		_ = sendEvent(TerminalEvent{Type: "exit", ExitCode: ec})
		return
	}

	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case ev := <-sub.ch:
			if !sendEvent(ev) {
				return
			}
			if ev.Type == "exit" {
				return
			}
		case <-ping.C:
			if _, err := fmt.Fprint(w, ": ping\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

// TerminalInputRequest sends keystrokes, plain text, or smart-pasted callback URLs to the PTY.
type TerminalInputRequest struct {
	DataB64    string `json:"data_b64,omitempty"`
	Text       string `json:"text,omitempty"`
	SmartPaste string `json:"smart_paste,omitempty"`
}

// TerminalInputResponse describes whether input was replayed as loopback OAuth callback or written to PTY.
type TerminalInputResponse struct {
	OK       bool   `json:"ok"`
	Replayed bool   `json:"replayed,omitempty"`
	Message  string `json:"message,omitempty"`
}

// WriteTerminalInput writes bytes/text to the host PTY, or replays loopback OAuth callbacks on host when smart_paste is used.
func (m *CLIAuthManager) WriteTerminalInput(ctx context.Context, sessionID string, req TerminalInputRequest) (*TerminalInputResponse, error) {
	sess := m.getTerminal(sessionID)
	if sess == nil {
		return nil, errors.New("终端会话不存在或已关闭")
	}

	if sp := strings.TrimSpace(req.SmartPaste); sp != "" {
		if loopbackURL, isCallback, err := normalizeLoopbackCallbackURL(sp); isCallback && err == nil {
			client := m.CallbackHTTPClient
			if client == nil {
				client = &http.Client{Timeout: 12 * time.Second}
			}
			hreq, reqErr := http.NewRequestWithContext(ctx, http.MethodGet, loopbackURL, nil)
			if reqErr == nil {
				if resp, doErr := client.Do(hreq); doErr == nil {
					_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
					_ = resp.Body.Close()
					msg := fmt.Sprintf("已在本机回放回调（HTTP %d）", resp.StatusCode)
					sess.appendBytes([]byte("\r\n\x1b[32m[Frog] " + msg + "\x1b[0m\r\n"))
					return &TerminalInputResponse{OK: true, Replayed: true, Message: msg}, nil
				}
			}
			// Fallback: write the callback URL + Enter directly to PTY stdin (e.g. grok --oauth)
			if err := sess.writeBytes([]byte(sp + "\r")); err != nil {
				return nil, err
			}
			return &TerminalInputResponse{OK: true, Message: "已将回调链接写入终端"}, nil
		}
		if err := sess.writeBytes([]byte(sp)); err != nil {
			return nil, err
		}
		return &TerminalInputResponse{OK: true, Message: "已粘贴到终端"}, nil
	}

	var raw []byte
	if req.DataB64 != "" {
		dec, err := base64.StdEncoding.DecodeString(req.DataB64)
		if err != nil {
			return nil, fmt.Errorf("解码终端按键数据失败：%w", err)
		}
		raw = dec
	} else if req.Text != "" {
		raw = []byte(req.Text)
	}
	if len(raw) == 0 {
		return &TerminalInputResponse{OK: true}, nil
	}
	if err := sess.writeBytes(raw); err != nil {
		return nil, err
	}
	return &TerminalInputResponse{OK: true}, nil
}

func (s *cliTerminalSession) writeBytes(p []byte) error {
	s.mu.Lock()
	w := s.writer
	running := s.info.Running
	s.mu.Unlock()
	if !running || w == nil {
		return errors.New("终端会话已结束")
	}
	_, err := w.Write(p)
	return err
}

// ResizeTerminal updates the host PTY window dimensions.
func (m *CLIAuthManager) ResizeTerminal(sessionID string, cols, rows int) error {
	sess := m.getTerminal(sessionID)
	if sess == nil {
		return errors.New("终端会话不存在")
	}
	return sess.pty.Resize(cols, rows)
}

// OpenTerminalHostBrowser opens the URL detected inside a running terminal session on the host desktop browser.
func (m *CLIAuthManager) OpenTerminalHostBrowser(sessionID string) error {
	if !hostSupportsDesktopBrowser() {
		return errors.New("当前主机没有桌面浏览器环境，请使用手机 Safari 或复制链接")
	}
	sess := m.getTerminal(sessionID)
	if sess == nil {
		return errors.New("终端会话不存在或已关闭")
	}
	snap := sess.snapshot()
	rawURL := strings.TrimSpace(snap.AuthURL)
	if rawURL == "" {
		return errors.New("终端里尚未检测到登录链接")
	}
	u, err := url.Parse(rawURL)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") {
		return errors.New("登录链接格式无效")
	}
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", rawURL)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", rawURL)
	default:
		cmd = exec.Command("xdg-open", rawURL)
	}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("打开主机浏览器失败：%w", err)
	}
	go func() { _ = cmd.Wait() }()
	return nil
}

// CloseTerminal terminates and removes a host PTY session.
func (m *CLIAuthManager) CloseTerminal(sessionID string) error {
	m.termMu.Lock()
	sess := m.terminals[sessionID]
	delete(m.terminals, sessionID)
	m.termMu.Unlock()
	if sess != nil {
		sess.closeNow()
	}
	return nil
}
