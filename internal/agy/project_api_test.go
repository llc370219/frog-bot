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
