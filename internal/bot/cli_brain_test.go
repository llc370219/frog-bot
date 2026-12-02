package bot

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os/exec"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"frogbot/internal/clipool"
	"frogbot/internal/mcpbridge"
)

type fakeBrainDriver struct {
	alive  atomic.Bool
	turns  atomic.Int32
	onTurn func(ctx context.Context, prompt string, onDelta func(kind, text string)) error
}

func (f *fakeBrainDriver) RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
	f.turns.Add(1)
	return f.onTurn(ctx, prompt, onDelta)
}

func (f *fakeBrainDriver) Alive() bool { return f.alive.Load() }
func (f *fakeBrainDriver) Close()      { f.alive.Store(false) }

func callBridgeRPC(t *testing.T, url, token string, req any) map[string]any {
	t.Helper()
	raw, err := json.Marshal(req)
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := mcpbridge.RunStdioBridge(context.Background(), url, token, bytes.NewReader(append(raw, '\n')), &out); err != nil {
		t.Fatalf("RunStdioBridge: %v", err)
	}
	var resp map[string]any
	if err := json.Unmarshal(bytes.TrimSpace(out.Bytes()), &resp); err != nil {
		t.Fatalf("invalid bridge response %q: %v", out.String(), err)
	}
	return resp
}

func TestCLIBrainModeWithMCPBridgeFocusAndDispatch(t *testing.T) {
	tmp := t.TempDir()
	bs, err := OpenBots(Config{
		Name:      "BrainFrog",
		DataDir:   tmp + "/data",
		Workspace: tmp + "/ws",
	})
	if err != nil {
		t.Fatalf("OpenBots: %v", err)
	}
	defer bs.Close()

	// 1. Switch Bot to Mode 2 (CLI Brain: agy) with ZERO API channels configured!
	saved, err := bs.main.saveRoutes(APISettings{
		ChatEngine:   "cli",
		ChatCLI:      "agy",
		ChatCLIModel: "gemini-flash",
	})
	if err != nil {
		t.Fatalf("saveRoutes cli brain mode: %v", err)
	}
	if saved.ChatEngine != "cli" || saved.ChatCLI != "agy" || saved.ChatCLIModel != "gemini-flash" {
		t.Fatalf("unexpected saved settings: %+v", saved)
	}

	// Verify /api/bots/main/info reports CLI Brain mode clearly even with zero API channels
	h := bs.Handler()
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("GET", "/api/bots/main/info", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"chat_engine":"cli"`) || !strings.Contains(w.Body.String(), `CLI · agy (gemini-flash)`) {
		t.Fatalf("unexpected /api/bots/main/info: %d %s", w.Code, w.Body.String())
	}

	// Mock LocalCLIPool command so dispatched specialist agent succeeds deterministically
	bs.v2.Quota.AvailabilityCheck = func(string) bool { return true }
	bs.v2.CLIPool.BuildCommandEx = func(ctx context.Context, cli string, req clipool.CLITaskRequest, execDir, prompt string) (*exec.Cmd, error) {
		return exec.CommandContext(ctx, "/bin/sh", "-c", "echo 'SPECIALIST_DONE'"), nil
	}

	// 2. Wire a deterministic CLI Brain driver that talks to the real loopback frog-mcp via mcpbridge!
	var createdCount atomic.Int32
	var capMu sync.Mutex
	var capturedPrompts []string
	var lastCfg cliBrainConfig
	bs.main.cliBrain.factory = func(ctx context.Context, cfg cliBrainConfig) (cliBrainDriver, error) {
		createdCount.Add(1)
		capMu.Lock()
		lastCfg = cfg
		capMu.Unlock()
		drv := &fakeBrainDriver{}
		drv.alive.Store(true)
		drv.onTurn = func(ctx context.Context, prompt string, onDelta func(kind, text string)) error {
			capMu.Lock()
			capturedPrompts = append(capturedPrompts, prompt)
			turnNum := len(capturedPrompts)
			capMu.Unlock()

			// Verify unauthorized requests are rejected with 401
			unauthReq, _ := http.NewRequestWithContext(ctx, http.MethodPost, cfg.MCPURL, strings.NewReader(`{"jsonrpc":"2.0","id":1,"method":"ping"}`))
			unauthReq.Header.Set("Authorization", "Bearer wrong-token")
			unauthResp, err := http.DefaultClient.Do(unauthReq)
			if err != nil {
				return err
			}
			_ = unauthResp.Body.Close()
			if unauthResp.StatusCode != http.StatusUnauthorized {
				t.Errorf("expected 401 for wrong MCP token, got %d", unauthResp.StatusCode)
			}

			// Call MCP initialize & tools/list via real stdio mcpbridge
			initResp := callBridgeRPC(t, cfg.MCPURL, cfg.MCPToken, map[string]any{
				"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": map[string]any{},
			})
			if initResp["error"] != nil {
				t.Fatalf("mcp initialize failed: %+v", initResp)
			}
			listResp := callBridgeRPC(t, cfg.MCPURL, cfg.MCPToken, map[string]any{
				"jsonrpc": "2.0", "id": 2, "method": "tools/list",
			})
			listJSON, _ := json.Marshal(listResp)
			listStr := string(listJSON)
			if !strings.Contains(listStr, `"frog_focus_manage"`) || !strings.Contains(listStr, `"frog_dispatch_cli_task"`) {
				t.Fatalf("expected frog_focus_manage & frog_dispatch_cli_task in MCP tools/list: %s", listStr)
			}
			// Direct workspace write tools must be stripped in CLI Brain mode!
			if strings.Contains(listStr, `"frog_write_file"`) || strings.Contains(listStr, `"frog_edit_file"`) {
				t.Fatalf("write_file/edit_file must not be exposed to CLI Brain: %s", listStr)
			}

			onDelta("thinking", "先更新方向便利贴，再把前端活派给 claude。")
			onDelta("text", "好，我来安排。")

			// Invoke frog_focus_manage through real MCP bridge
			if turnNum == 1 {
				focusResp := callBridgeRPC(t, cfg.MCPURL, cfg.MCPToken, map[string]any{
					"jsonrpc": "2.0", "id": 3, "method": "tools/call",
					"params": map[string]any{
						"name": "frog_focus_manage",
						"arguments": map[string]any{
							"action":  "set",
							"content": "## 主线\n多 Agent 并行交付首页与接口",
						},
					},
				})
				if focusResp["error"] != nil {
					t.Fatalf("frog_focus_manage error: %+v", focusResp)
				}
				// Invoke frog_dispatch_cli_task to delegate work to claude
				dispResp := callBridgeRPC(t, cfg.MCPURL, cfg.MCPToken, map[string]any{
					"jsonrpc": "2.0", "id": 4, "method": "tools/call",
					"params": map[string]any{
						"name": "frog_dispatch_cli_task",
						"arguments": map[string]any{
							"cli_preference": "claude",
							"mode":           "auto",
							"role":           "frontend",
							"task_prompt":    "设计登录页面",
						},
					},
				})
				if dispResp["error"] != nil {
					t.Fatalf("frog_dispatch_cli_task error: %+v", dispResp)
				}
			}

			onDelta("text", "已更新方向并派单给 Claude。")
			return nil
		}
		return drv, nil
	}

	// 3. Turn 1: send user message -> handled by CLI Brain without any API Key!
	if _, err := bs.main.Send("帮我统筹首页开发"); err != nil {
		t.Fatalf("Send turn 1: %v", err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		msgs := bs.main.Store().Messages()
		found := false
		for _, m := range msgs {
			if m.Role == "assistant" && strings.Contains(m.Text, "已更新方向并派单给 Claude") {
				found = true
				break
			}
		}
		if found {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}

	// Verify isolated brain dir (NOT workspace)
	capMu.Lock()
	bDir := lastCfg.BrainDir
	capMu.Unlock()
	if !strings.HasSuffix(bDir, "/brain") && !strings.HasSuffix(bDir, `\brain`) {
		t.Fatalf("expected isolated brain dir, got %s", bDir)
	}

	// Verify FOCUS.md was persisted by MCP tool call
	focusContent, _, err := bs.main.v2.Hermes.FocusBlock.Read()
	if err != nil || !strings.Contains(focusContent, "多 Agent 并行交付首页与接口") {
		t.Fatalf("FOCUS.md not updated via MCP: %q err=%v", focusContent, err)
	}

	// 4. Turn 2: reuses the SAME persistent CLI Brain session (createdCount == 1) AND receives FOCUS.md in brief!
	if _, err := bs.main.Send("目前方向是什么？"); err != nil {
		t.Fatalf("Send turn 2: %v", err)
	}
	deadline = time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		capMu.Lock()
		n := len(capturedPrompts)
		capMu.Unlock()
		if n >= 2 {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	capMu.Lock()
	promptsCopy := append([]string(nil), capturedPrompts...)
	capMu.Unlock()
	if len(promptsCopy) < 2 {
		t.Fatalf("expected at least 2 brain turns, got %d", len(promptsCopy))
	}
	if createdCount.Load() != 1 {
		t.Fatalf("expected persistent brain session reused across turns, created=%d", createdCount.Load())
	}
	if !strings.Contains(promptsCopy[1], "多 Agent 并行交付首页与接口") {
		t.Fatalf("expected FOCUS.md injected dynamically in turn 2 brief, got:\n%s", promptsCopy[1])
	}

	// 5. Reset brain endpoint triggers fresh session on next turn
	rw := httptest.NewRecorder()
	h.ServeHTTP(rw, httptest.NewRequest("POST", "/api/v2/bots/main/brain/reset", nil))
	if rw.Code != 200 {
		t.Fatalf("POST /api/v2/bots/main/brain/reset failed: %d %s", rw.Code, rw.Body.String())
	}
	if _, err := bs.main.Send("新会话继续"); err != nil {
		t.Fatalf("Send turn 3: %v", err)
	}
	deadline = time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if createdCount.Load() >= 2 {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	if createdCount.Load() < 2 {
		t.Fatalf("expected brain reset to open fresh session, created=%d", createdCount.Load())
	}
}

func TestBotAgentWhitelistModelEffortAndCLIBrainEffort(t *testing.T) {
	tmp := t.TempDir()
	bs, err := OpenBots(Config{
		Name:      "WhitelistFrog",
		DataDir:   tmp + "/data",
		Workspace: tmp + "/ws",
	})
	if err != nil {
		t.Fatalf("OpenBots: %v", err)
	}
	defer bs.Close()

	// 1. Save CLI Brain with model + effort
	saved, err := bs.main.saveRoutes(APISettings{
		ChatEngine:    "cli",
		ChatCLI:       "claude",
		ChatCLIModel:  "sonnet",
		ChatCLIEffort: "high",
	})
	if err != nil {
		t.Fatalf("saveRoutes: %v", err)
	}
	if saved.ChatCLIEffort != "high" {
		t.Fatalf("expected ChatCLIEffort=high, got %+v", saved)
	}
	h := bs.Handler()
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("GET", "/api/bots/main/info", nil))
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"chat_cli_effort":"high"`) {
		t.Fatalf("expected chat_cli_effort in /api/bots/main/info, got %d %s", w.Code, w.Body.String())
	}

	// 2. Configure BotAgentBindings: enable claude (plan, opus, xhigh) and disable grok
	if _, err := bs.main.SaveWorkspaceConfig(BotWorkspaceConfig{
		ThinkingEnabled: true,
		Agents: []BotAgentBinding{
			{ID: "claude", Enabled: true, Permission: "plan", Model: "opus", Effort: "xhigh"},
			{ID: "grok", Enabled: false, Permission: "auto", Model: "grok-4.6", Effort: "medium"},
		},
	}); err != nil {
		t.Fatalf("SaveWorkspaceConfig: %v", err)
	}

	// Verify brief() lists claude with configured model/effort and NOT disabled grok
	brief := bs.main.brief()
	if !strings.Contains(brief, "claude") || !strings.Contains(brief, "opus") || !strings.Contains(brief, "xhigh") {
		t.Fatalf("expected enabled agent config in brief(), got:\n%s", brief)
	}
	if strings.Contains(brief, "grok") {
		t.Fatalf("disabled agent grok must not appear in brief(), got:\n%s", brief)
	}

	// Verify dispatch_cli_task rejects disabled CLI and propagates configured Model/Effort/Plan mode for enabled CLI
	bs.v2.Quota.AvailabilityCheck = func(string) bool { return true }
	var mu sync.Mutex
	var gotReq clipool.CLITaskRequest
	bs.v2.CLIPool.BuildCommandEx = func(ctx context.Context, cli string, req clipool.CLITaskRequest, execDir, prompt string) (*exec.Cmd, error) {
		mu.Lock()
		gotReq = req
		mu.Unlock()
		return exec.CommandContext(ctx, "/bin/sh", "-c", "echo OK"), nil
	}

	// Disabled grok -> rejected by whitelist!
	rec := httptest.NewRecorder()
	reqBad := httptest.NewRequest("POST", "/api/v2/cli/tasks", strings.NewReader(`{"bot_id":"main","cli_preference":"grok","task_prompt":"review code"}`))
	reqBad.Header.Set("Content-Type", "application/json")
	h.ServeHTTP(rec, reqBad)
	if rec.Code == 200 || !strings.Contains(rec.Body.String(), "未启用") {
		t.Fatalf("expected disabled CLI grok to be rejected by whitelist, got %d: %s", rec.Code, rec.Body.String())
	}

	// Enabled claude -> succeeds, inherits plan mode + opus + xhigh!
	rec2 := httptest.NewRecorder()
	reqGood := httptest.NewRequest("POST", "/api/v2/cli/tasks", strings.NewReader(`{"bot_id":"main","cli_preference":"claude","mode":"auto","task_prompt":"inspect architecture"}`))
	reqGood.Header.Set("Content-Type", "application/json")
	h.ServeHTTP(rec2, reqGood)
	if rec2.Code != 200 {
		t.Fatalf("expected enabled CLI claude to succeed, got %d: %s", rec2.Code, rec2.Body.String())
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		mu.Lock()
		m := gotReq.Model
		e := gotReq.Effort
		md := gotReq.Mode
		mu.Unlock()
		if m != "" {
			if m != "opus" || e != "xhigh" || md != "plan" {
				t.Fatalf("expected inherited model=opus effort=xhigh mode=plan, got model=%q effort=%q mode=%q", m, e, md)
			}
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("timed out waiting for dispatched CLI command")
}
