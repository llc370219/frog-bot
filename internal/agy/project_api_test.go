package agy

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestProjectFilesUploadAndGitMetadata(t *testing.T) {
	tmp := t.TempDir()
	h, err := NewHub(Config{
		DataDir:      filepath.Join(tmp, "data"),
		ProjectsRoot: filepath.Join(tmp, "projects"),
	})
	if err != nil {
		t.Fatalf("NewHub: %v", err)
	}
	defer h.Close()

	proj, err := h.CreateProject("demo-app", "")
	if err != nil {
		t.Fatalf("CreateProject: %v", err)
	}
	if err := os.WriteFile(filepath.Join(proj.Path, "README.md"), []byte("# demo\n"), 0o644); err != nil {
		t.Fatalf("write README: %v", err)
	}
	if err := os.MkdirAll(filepath.Join(proj.Path, "src"), 0o755); err != nil {
		t.Fatalf("mkdir src: %v", err)
	}

	handler := h.Handler()

	// 1. Directory listing sorts directories before files and includes relative path
	req := httptest.NewRequest(http.MethodGet, "/api/agy/projects/"+proj.ID+"/files", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("list files status=%d body=%s", rec.Code, rec.Body.String())
	}
	var items []struct {
		Name  string `json:"name"`
		Path  string `json:"path"`
		IsDir bool   `json:"is_dir"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &items); err != nil {
		t.Fatalf("decode items: %v", err)
	}
	if len(items) < 2 || !items[0].IsDir || items[0].Name != "src" || items[1].Name != "README.md" {
		t.Fatalf("unexpected sorted file list: %+v", items)
	}

	// 2. Upload attachment into project .frog-uploads/
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	fw, err := mw.CreateFormFile("file", "spec.txt")
	if err != nil {
		t.Fatalf("CreateFormFile: %v", err)
	}
	_, _ = fw.Write([]byte("hello coding attachment"))
	_ = mw.Close()

	upReq := httptest.NewRequest(http.MethodPost, "/api/agy/projects/"+proj.ID+"/uploads", &buf)
	upReq.Header.Set("Content-Type", mw.FormDataContentType())
	upRec := httptest.NewRecorder()
	handler.ServeHTTP(upRec, upReq)
	if upRec.Code != http.StatusOK {
		t.Fatalf("upload status=%d body=%s", upRec.Code, upRec.Body.String())
	}
	var uploaded []projectUploadResult
	if err := json.Unmarshal(upRec.Body.Bytes(), &uploaded); err != nil {
		t.Fatalf("decode uploaded: %v", err)
	}
	if len(uploaded) != 1 || !strings.HasPrefix(uploaded[0].Path, ".frog-uploads/") || uploaded[0].Name != "spec.txt" {
		t.Fatalf("unexpected upload result: %+v", uploaded)
	}
	savedData, err := os.ReadFile(filepath.Join(proj.Path, filepath.FromSlash(uploaded[0].Path)))
	if err != nil || string(savedData) != "hello coding attachment" {
		t.Fatalf("uploaded file mismatch: err=%v content=%q", err, string(savedData))
	}
}

func TestParseAgyModelsOutput(t *testing.T) {
	raw := `Fetching available models...
gemini-4-neon-low	Gemini 4 Neon (low)
gemini-4-neon-medium	Gemini 4 Neon (medium)
gemini-4-neon-high	Gemini 4 Neon (high)
gemini-4-neon-xhigh	Gemini 4 Neon (xhigh)
claude-opus-5-5-low	Claude Opus 5.5 (low)
claude-opus-5-5-high	Claude Opus 5.5 (high)
orchestrator-neon	Orchestrator (Neon)
`
	models := parseAgyModelsOutput(raw)
	if len(models) != 7 {
		t.Fatalf("expected 7 parsed models, got %d: %+v", len(models), models)
	}
	if models[0].ID != "gemini-4-neon-low" || models[0].Name != "Gemini 4 Neon (low)" {
		t.Fatalf("unexpected first model: %+v", models[0])
	}
	if models[3].ID != "gemini-4-neon-xhigh" || models[6].ID != "orchestrator-neon" {
		t.Fatalf("unexpected parsed models: %+v", models)
	}
}

func TestParseAgyUsageJSONAndCodexRateLimits(t *testing.T) {
	rawAgy := []byte(`{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
		{"name":"Gemini Models","buckets":[
			{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.8104,"reset_time":"2026-12-08T06:04:07Z"},
			{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.7801,"reset_time":"2026-12-02T11:11:08Z"}
		]},
		{"name":"Claude and GPT models","buckets":[
			{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.7345,"reset_time":"2026-12-07T12:40:16Z"},
			{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
		]}
	]}}}`)
	groups := parseAgyUsageJSON(rawAgy)
	if len(groups) != 2 {
		t.Fatalf("expected 2 usage groups, got %d: %+v", len(groups), groups)
	}
	if groups[0].Short != "Gemini" || len(groups[0].Buckets) != 2 {
		t.Fatalf("unexpected group 0: %+v", groups[0])
	}
	// 5h 应排在周前面
	if groups[0].Buckets[0].Label != "5h" || groups[0].Buckets[0].RemainingPct != 78 || groups[0].Buckets[1].Label != "周" || groups[0].Buckets[1].RemainingPct != 81 {
		t.Fatalf("unexpected sorted buckets: %+v", groups[0].Buckets)
	}
	if groups[1].Short != "Claude/GPT" || groups[1].Buckets[0].RemainingPct != 100 || groups[1].Buckets[1].RemainingPct != 73 {
		t.Fatalf("unexpected group 1: %+v", groups[1])
	}

	rawCodex := []byte("{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"primary\":{\"used_percent\":22,\"window_minutes\":300,\"resets_at\":1999999999},\"secondary\":{\"used_percent\":15,\"window_minutes\":10080,\"resets_at\":1999999999}}}}\n")
	rl := parseCodexRateLimitsJSONL(rawCodex, time.Unix(1700000000, 0))
	if len(rl) != 2 || rl[0].Label != "5h" || rl[0].RemainingPct != 78 || rl[1].Label != "周" || rl[1].RemainingPct != 85 {
		t.Fatalf("unexpected codex rate limits: %+v", rl)
	}
}
