package bot

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
)

func TestIOSBackendEndpoints(t *testing.T) {
	tmp := t.TempDir()
	bs, err := OpenBots(Config{
		Name:      "测试蛙",
		DataDir:   filepath.Join(tmp, "data"),
		Workspace: filepath.Join(tmp, "ws"),
		Demo:      true,
	})
	if err != nil {
		t.Fatalf("OpenBots failed: %v", err)
	}
	defer bs.Close()

	h := bs.Handler()

	doJSON := func(method, path string, payload any) *httptest.ResponseRecorder {
		t.Helper()
		var body bytes.Buffer
		if payload != nil {
			if err := json.NewEncoder(&body).Encode(payload); err != nil {
				t.Fatalf("encode payload: %v", err)
			}
		}
		req := httptest.NewRequest(method, path, &body)
		if payload != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		return rec
	}

	// 1. Bot workspace config GET default + POST save + GET roundtrip + host aggregate
	rec := doJSON(http.MethodGet, "/api/bots/main/workspace-config", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET workspace-config status=%d body=%s", rec.Code, rec.Body.String())
	}
	var cfg BotWorkspaceConfig
	if err := json.Unmarshal(rec.Body.Bytes(), &cfg); err != nil {
		t.Fatalf("decode default cfg: %v", err)
	}
	if !cfg.ThinkingEnabled {
		t.Fatalf("expected default thinking_enabled=true")
	}

	savePayload := BotWorkspaceConfig{
		ThinkingEnabled: false,
		PrimaryAgent:    "claude",
		Agents: []BotAgentBinding{
			{ID: "claude", Enabled: true, Permission: "acceptEdits"},
			{ID: "codex", Enabled: false, Permission: "on-request"},
		},
		LinkedProjects: []BotProjectLink{
			{ProjectID: "proj_demo", Writable: true},
		},
		LinkedBots: []string{"bot_peer_1"},
	}
	rec = doJSON(http.MethodPost, "/api/bots/main/workspace-config", savePayload)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST workspace-config status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = doJSON(http.MethodGet, "/api/workspace-configs", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/workspace-configs status=%d body=%s", rec.Code, rec.Body.String())
	}
	var allCfgs map[string]BotWorkspaceConfig
	if err := json.Unmarshal(rec.Body.Bytes(), &allCfgs); err != nil {
		t.Fatalf("decode all workspace configs: %v", err)
	}
	if got := allCfgs["main"]; got.PrimaryAgent != "claude" || len(got.LinkedProjects) != 1 || got.ThinkingEnabled {
		t.Fatalf("unexpected saved workspace config: %+v", got)
	}

	// 2. Schedule POST create + PUT update + GET /api/schedules/all
	rec = doJSON(http.MethodPost, "/api/bots/main/schedules", map[string]any{
		"title":    "每日晨报",
		"prompt":   "整理昨晚仓库变更与待办",
		"kind":     "daily",
		"hour":     9,
		"minute":   30,
		"timezone": "Asia/Shanghai",
		"enabled":  true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST schedule status=%d body=%s", rec.Code, rec.Body.String())
	}
	var createdSched map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &createdSched); err != nil {
		t.Fatalf("decode created schedule: %v", err)
	}
	schedID, _ := createdSched["id"].(string)
	if schedID == "" {
		t.Fatalf("expected non-empty schedule id, got %v", createdSched)
	}

	rec = doJSON(http.MethodPut, "/api/bots/main/schedules/"+schedID, map[string]any{
		"title":    "每日早报（更新）",
		"prompt":   "整理昨晚变更并附上测试状态",
		"kind":     "weekly",
		"hour":     10,
		"minute":   0,
		"weekdays": []int{1, 3, 5},
		"timezone": "Asia/Shanghai",
		"enabled":  true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("PUT schedule status=%d body=%s", rec.Code, rec.Body.String())
	}

	rec = doJSON(http.MethodGet, "/api/schedules/all", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/schedules/all status=%d body=%s", rec.Code, rec.Body.String())
	}
	var allScheds []map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &allScheds); err != nil {
		t.Fatalf("decode all schedules: %v", err)
	}
	if len(allScheds) != 1 || allScheds[0]["bot_id"] != "main" || allScheds[0]["title"] != "每日早报（更新）" {
		t.Fatalf("unexpected all schedules: %+v", allScheds)
	}

	// 3. Personal Calendar CRUD
	rec = doJSON(http.MethodPost, "/api/calendar/events", map[string]any{
		"title":            "产品评审",
		"date":             "2026-12-03",
		"start_hour":       14,
		"start_minute":     30,
		"duration_minutes": 45,
		"repeat_rule":      "once",
		"note":             "演示 iOS 新版 UI",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST calendar event status=%d body=%s", rec.Code, rec.Body.String())
	}
	var calEv PersonalCalendarEvent
	if err := json.Unmarshal(rec.Body.Bytes(), &calEv); err != nil {
		t.Fatalf("decode calendar event: %v", err)
	}
	if calEv.ID == "" || calEv.Title != "产品评审" {
		t.Fatalf("unexpected calendar event: %+v", calEv)
	}

	calEv.Title = "产品评审（改期）"
	calEv.StartHour = 15
	rec = doJSON(http.MethodPut, "/api/calendar/events/"+calEv.ID, calEv)
	if rec.Code != http.StatusOK {
		t.Fatalf("PUT calendar event status=%d body=%s", rec.Code, rec.Body.String())
	}

	rec = doJSON(http.MethodGet, "/api/calendar/events", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET calendar events status=%d", rec.Code)
	}
	var evs []PersonalCalendarEvent
	if err := json.Unmarshal(rec.Body.Bytes(), &evs); err != nil {
		t.Fatalf("decode events: %v", err)
	}
	if len(evs) != 1 || evs[0].Title != "产品评审（改期）" || evs[0].StartHour != 15 {
		t.Fatalf("unexpected events list: %+v", evs)
	}

	rec = doJSON(http.MethodDelete, "/api/calendar/events/"+calEv.ID, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE calendar event status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 4. Usage Summary
	rec = doJSON(http.MethodGet, "/api/usage/summary", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/usage/summary status=%d body=%s", rec.Code, rec.Body.String())
	}
	var usage UsageSummaryResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &usage); err != nil {
		t.Fatalf("decode usage summary: %v", err)
	}
	if usage.UpdatedAt.IsZero() {
		t.Fatalf("expected non-zero usage updated_at")
	}
	for _, it := range usage.Items {
		if it.UsedText == "未安装" || it.Detail == "未检测到本地 CLI" || it.UsedText == "已就绪" || it.Kind == "budget" {
			t.Fatalf("usage summary must only emit official real quotas: %+v", it)
		}
	}
}
