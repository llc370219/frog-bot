package clipool

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"frogbot/internal/vault"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestCLIAuthManager_StatusDeviceCodeCallbackAndCredentials(t *testing.T) {
	dir := t.TempDir()
	key := make([]byte, 32)
	v, err := vault.Open(dir, key)
	if err != nil {
		t.Fatalf("open vault: %v", err)
	}
	home := filepath.Join(dir, "home")
	_ = os.MkdirAll(filepath.Join(home, ".codex"), 0o700)

	mgr := NewCLIAuthManager(v)
	mgr.HomeDir = home
	mgr.ResolveBinaryFn = func(id string) (string, error) {
		return "/usr/local/bin/" + id, nil
	}

	// 1. Initially all 5 official CLIs (claude, codex, agy, grok, pi) should report installed & logged out
	statuses := mgr.ListStatuses()
	if len(statuses) != 5 {
		t.Fatalf("expected 5 official CLIs, got %d", len(statuses))
	}
	wantOrder := []string{"claude", "codex", "agy", "grok", "pi"}
	for i, w := range wantOrder {
		if statuses[i].ID != w {
			t.Fatalf("unexpected CLI order[%d]: got %s want %s", i, statuses[i].ID, w)
		}
	}
	for _, st := range statuses {
		if !st.Installed {
			t.Fatalf("expected %s installed", st.ID)
		}
		if st.LoggedIn {
			t.Fatalf("expected %s initially logged out, got %+v", st.ID, st)
		}
	}

	// 2. Native ~/.gemini/antigravity-cli & ~/.codex/auth.json & ~/.pi/agent/auth.json detection
	if err := os.MkdirAll(filepath.Join(home, ".gemini", "antigravity-cli"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".gemini", "antigravity-cli", "google_accounts.json"), []byte(`{"active":"agy@example.com"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".codex", "auth.json"), []byte(`{"tokens":{"access_token":"tok123"},"email":"dev@example.com"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(home, ".pi", "agent"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".pi", "agent", "auth.json"), []byte(`{"anthropic":{"type":"oauth","access":"tok"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	statuses = mgr.ListStatuses()
	if !statuses[1].LoggedIn || statuses[1].AuthMethod != "oauth" || statuses[1].AccountHint != "dev@example.com" {
		t.Fatalf("unexpected codex native auth status: %+v", statuses[1])
	}
	if !statuses[2].LoggedIn || statuses[2].AuthMethod != "oauth" || statuses[2].AccountHint != "agy@example.com" {
		t.Fatalf("unexpected agy native auth status: %+v", statuses[2])
	}
	if !statuses[4].LoggedIn || statuses[4].AuthMethod != "oauth" || !strings.Contains(statuses[4].AccountHint, "anthropic") {
		t.Fatalf("unexpected pi native auth status: %+v", statuses[4])
	}
	if _, err := mgr.SaveCredential("agy", "api_key", "not-supported"); err == nil {
		t.Fatalf("expected SaveCredential for agy api_key to be rejected")
	}

	// 3. Parse ANSI-colored device code + URL
	u, code := parseAuthOutputLine("\x1b[32mOpen https://auth.openai.com/codex/device and enter code ABCD-9876\x1b[0m")
	if u != "https://auth.openai.com/codex/device" || code != "ABCD-9876" {
		t.Fatalf("parseAuthOutputLine failed: url=%q code=%q", u, code)
	}

	// 4. SSRF guard on localhost callback URL normalization
	if _, isURL, err := normalizeLoopbackCallbackURL("https://evil.example.com/steal"); !isURL || err == nil {
		t.Fatalf("expected non-http/external URL to be rejected, isURL=%v err=%v", isURL, err)
	}
	if _, isURL, err := normalizeLoopbackCallbackURL("http://169.254.169.254:80/latest"); !isURL || err == nil {
		t.Fatalf("expected metadata IP to be rejected, isURL=%v err=%v", isURL, err)
	}
	norm, isURL, err := normalizeLoopbackCallbackURL("http://localhost:1455/auth/callback?code=xyz&state=abc")
	if err != nil || !isURL || norm != "http://127.0.0.1:1455/auth/callback?code=xyz&state=abc" {
		t.Fatalf("unexpected normalized loopback URL: %q isURL=%v err=%v", norm, isURL, err)
	}

	// 5. Simulated headless OAuth session + loopback callback replay + code stdin submission
	var replayedURL string
	mgr.CallbackHTTPClient = &http.Client{
		Transport: roundTripFunc(func(r *http.Request) (*http.Response, error) {
			replayedURL = r.URL.String()
			return &http.Response{
				StatusCode: 200,
				Body:       io.NopCloser(strings.NewReader("OK")),
				Header:     make(http.Header),
			}, nil
		}),
	}
	mgr.ExecCommandFn = func(ctx context.Context, _ string, _ ...string) *exec.Cmd {
		// Echo an OAuth URL, read one line from stdin, then exit 0
		return exec.CommandContext(ctx, "/bin/sh", "-c", `echo "Visit https://accounts.google.com/o/oauth2/auth?client_id=test"; read line; echo "GOT:$line"`)
	}

	sess, err := mgr.StartLogin(context.Background(), "codex", "oauth")
	if err != nil {
		t.Fatalf("StartLogin codex: %v", err)
	}
	if sess.AuthURL != "https://accounts.google.com/o/oauth2/auth?client_id=test" {
		t.Fatalf("expected captured auth URL, got %+v", sess)
	}

	// Replay loopback callback URL
	if _, err := mgr.SubmitInput(context.Background(), sess.ID, "http://localhost:8085/oauth2callback?code=4/abc"); err != nil {
		t.Fatalf("SubmitInput callback replay: %v", err)
	}
	if replayedURL != "http://127.0.0.1:8085/oauth2callback?code=4/abc" {
		t.Fatalf("expected loopback replay, got %q", replayedURL)
	}

	// Also test raw auth code submission into stdin -> process exits 0 -> succeeded
	after, err := mgr.SubmitInput(context.Background(), sess.ID, "AUTH-CODE-XYZ")
	if err != nil {
		t.Fatalf("SubmitInput raw code: %v", err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for after.Status != "succeeded" && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
		if cur, ok := mgr.GetSession(sess.ID); ok {
			after = cur
		}
	}
	if after.Status != "succeeded" {
		t.Fatalf("expected succeeded after stdin submit, got %+v", after)
	}

	// 6. Save encrypted Claude OAuth setup-token + Grok API key, verify EnvOverrides and Logout
	stClaude, err := mgr.SaveCredential("claude", "oauth_token", "sk-ant-oat-secret-12345678")
	if err != nil || !stClaude.LoggedIn || stClaude.AuthMethod != "oauth_token" {
		t.Fatalf("SaveCredential claude failed: %+v err=%v", stClaude, err)
	}
	stGrok, err := mgr.SaveCredential("grok", "api_key", "xai-test-key-99999")
	if err != nil || !stGrok.LoggedIn || stGrok.AuthMethod != "api_key" {
		t.Fatalf("SaveCredential grok failed: %+v err=%v", stGrok, err)
	}
	envs := mgr.EnvOverrides()
	if envs["CLAUDE_CODE_OAUTH_TOKEN"] != "sk-ant-oat-secret-12345678" || envs["XAI_API_KEY"] != "xai-test-key-99999" {
		t.Fatalf("unexpected EnvOverrides: %+v", envs)
	}

	stAfterOut, err := mgr.Logout("grok", true)
	if err != nil || stAfterOut.LoggedIn {
		t.Fatalf("expected grok logged out, got %+v err=%v", stAfterOut, err)
	}

	// 7. Grok official issuer-keyed ~/.grok/auth.json detection & command flags
	if err := os.MkdirAll(filepath.Join(home, ".grok"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".grok", "auth.json"), []byte(`{"https://accounts.x.ai/sign-in":{"key":"grok-sess-tok"}}`), 0o600); err != nil {
		t.Fatal(err)
	}
	statuses = mgr.ListStatuses()
	if !statuses[3].LoggedIn || statuses[3].AuthMethod != "oauth" {
		t.Fatalf("expected grok issuer-keyed auth.json to be detected, got %+v", statuses[3])
	}
	if args, _ := buildLoginCommand("grok", "oauth"); len(args) != 2 || args[0] != "login" || args[1] != "--oauth" {
		t.Fatalf("unexpected grok oauth args: %v", args)
	}
	if args, _ := buildLoginCommand("agy", "oauth"); len(args) != 2 || args[0] != "login" || args[1] != "--no-browser" {
		t.Fatalf("unexpected agy oauth args: %v", args)
	}
	uGrok, codeGrok := parseAuthOutputLine("  https://accounts.x.ai/oauth2/device?user_code=933G-YQYF")
	if uGrok != "https://accounts.x.ai/oauth2/device?user_code=933G-YQYF" || codeGrok != "933G-YQYF" {
		t.Fatalf("unexpected grok device parse: url=%q code=%q", uGrok, codeGrok)
	}

	// 8. Official HTTPS callback URL (e.g. agy) fed safely to stdin without outbound HTTP
	mgr.ExecCommandFn = func(ctx context.Context, _ string, _ ...string) *exec.Cmd {
		return exec.CommandContext(ctx, "/bin/sh", "-c", `echo "Open https://accounts.google.com/o/oauth2/auth?client_id=agy"; read line; echo "PASTED:$line"`)
	}
	agySess, err := mgr.StartLogin(context.Background(), "agy", "oauth")
	if err != nil {
		t.Fatalf("StartLogin agy: %v", err)
	}
	if _, err := mgr.SubmitInput(context.Background(), agySess.ID, "https://evil.example.com/steal"); err == nil {
		t.Fatalf("expected non-official external HTTPS URL to be rejected")
	}
	afterAgy, err := mgr.SubmitInput(context.Background(), agySess.ID, "https://antigravity.google/oauth-callback?code=abc123&state=xyz")
	if err != nil {
		t.Fatalf("expected official agy HTTPS callback URL to be passed to stdin, got err: %v", err)
	}
	deadline = time.Now().Add(2 * time.Second)
	for afterAgy.Status != "succeeded" && time.Now().Before(deadline) {
		time.Sleep(50 * time.Millisecond)
		if cur, ok := mgr.GetSession(agySess.ID); ok {
			afterAgy = cur
		}
	}
	if afterAgy.Status != "succeeded" {
		t.Fatalf("expected agy session succeeded after HTTPS callback paste, got %+v", afterAgy)
	}

	// 9. Interactive host PTY terminal smoke test (start shell -> write echo -> verify buffer & close)
	term, err := mgr.StartTerminal(context.Background(), TerminalStartRequest{
		Action: "shell",
		Cols:   80,
		Rows:   24,
	})
	if err != nil {
		t.Fatalf("StartTerminal shell: %v", err)
	}
	defer func() { _ = mgr.CloseTerminal(term.ID) }()
	if _, err := mgr.WriteTerminalInput(context.Background(), term.ID, TerminalInputRequest{Text: "echo FROG_PTY_OK\r"}); err != nil {
		t.Fatalf("WriteTerminalInput: %v", err)
	}
	tsess := mgr.getTerminal(term.ID)
	termDeadline := time.Now().Add(4 * time.Second)
	seenOK := false
	for time.Now().Before(termDeadline) {
		initBytes, _, _, sub := tsess.subscribe(0)
		tsess.unsubscribe(sub)
		if strings.Contains(string(initBytes), "FROG_PTY_OK") {
			seenOK = true
			break
		}
		time.Sleep(80 * time.Millisecond)
	}
	if !seenOK {
		t.Fatalf("expected PTY terminal output to contain FROG_PTY_OK")
	}

	// 10. Terminal plan validation for all 5 CLIs + rejecting removed gemini CLI
	if _, err := mgr.StartTerminal(context.Background(), TerminalStartRequest{CLI: "gemini", Action: "login"}); err == nil {
		t.Fatalf("expected StartTerminal for removed gemini CLI to fail")
	}
	planCases := []struct {
		cli     string
		actions []string
	}{
		{"claude", []string{"install", "login"}},
		{"codex", []string{"install", "login_device", "login_oauth"}},
		{"agy", []string{"install", "login", "login_oauth"}},
		{"grok", []string{"install", "login_device", "login_oauth"}},
		{"pi", []string{"install", "login"}},
	}
	for _, tc := range planCases {
		sp, ok := findCLIAuthSpec(tc.cli)
		if !ok {
			t.Fatalf("expected spec for %s", tc.cli)
		}
		for _, act := range tc.actions {
			title, displayCmd, script, err := mgr.buildTerminalPlan(&sp, act)
			if err != nil || title == "" || displayCmd == "" || script == "" {
				t.Fatalf("buildTerminalPlan(%s, %s) failed: title=%q cmd=%q scriptLen=%d err=%v", tc.cli, act, title, displayCmd, len(script), err)
			}
		}
	}

	// 11. StreamTerminalSSE delivers initial buffered output and exits cleanly on CloseTerminal
	sseCtx, sseCancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer sseCancel()
	sseReq := httptest.NewRequest(http.MethodGet, "/api/v2/cli/terminal/"+term.ID+"/stream?after=0", nil).WithContext(sseCtx)
	sseRec := httptest.NewRecorder()
	sseDone := make(chan struct{})
	go func() {
		defer close(sseDone)
		mgr.StreamTerminalSSE(sseRec, sseReq, term.ID, 0)
	}()
	time.Sleep(120 * time.Millisecond)
	_ = mgr.CloseTerminal(term.ID)
	select {
	case <-sseDone:
	case <-time.After(3 * time.Second):
		sseCancel()
		t.Fatalf("StreamTerminalSSE did not exit after CloseTerminal")
	}
	if !strings.Contains(sseRec.Body.String(), `"type":"output"`) {
		t.Fatalf("expected SSE stream to emit output event, got: %s", sseRec.Body.String())
	}
}
