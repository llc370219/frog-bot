package agy

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"testing"
)

func TestBrowseDirsAndCreateSubDir(t *testing.T) {
	tmp := t.TempDir()
	dataDir := filepath.Join(tmp, "data")
	projRoot := filepath.Join(tmp, "workspaces")
	browseRoot := filepath.Join(tmp, "user")

	repoA := filepath.Join(browseRoot, "alpha-repo")
	dirB := filepath.Join(browseRoot, "beta-folder")
	hiddenDir := filepath.Join(browseRoot, ".secret")
	for _, d := range []string{
		filepath.Join(repoA, ".git"),
		dirB,
		hiddenDir,
		filepath.Join(browseRoot, "plain-file-parent"),
	} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(browseRoot, "readme.txt"), []byte("hi"), 0o644); err != nil {
		t.Fatal(err)
	}

	h, err := NewHub(Config{DataDir: dataDir, ProjectsRoot: projRoot})
	if err != nil {
		t.Fatalf("NewHub: %v", err)
	}
	defer h.Close()

	// Link repoA so AlreadyLinked is marked true
	if _, err := h.CreateProject("alpha-repo", repoA); err != nil {
		t.Fatalf("CreateProject: %v", err)
	}

	handler := h.Handler()

	// 1. Default browse without hidden
	req := httptest.NewRequest(http.MethodGet, "/api/agy/fs/dirs?path="+url.QueryEscape(browseRoot), nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET fs/dirs status=%d body=%s", rec.Code, rec.Body.String())
	}
	var res DirBrowseResult
	if err := json.Unmarshal(rec.Body.Bytes(), &res); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if !res.CanSelect {
		t.Fatalf("expected CanSelect=true")
	}
	foundAlpha := false
	foundBeta := false
	for _, e := range res.Entries {
		if e.Name == ".secret" {
			t.Fatalf("hidden dir should not be returned when show_hidden=0")
		}
		if e.Name == "readme.txt" {
			t.Fatalf("regular file should not be listed as dir")
		}
		if e.Name == "alpha-repo" {
			foundAlpha = true
			if !e.IsGit || !e.AlreadyLinked {
				t.Fatalf("alpha-repo expected IsGit=true AlreadyLinked=true, got %+v", e)
			}
		}
		if e.Name == "beta-folder" {
			foundBeta = true
			if e.IsGit || e.AlreadyLinked {
				t.Fatalf("beta-folder expected IsGit=false AlreadyLinked=false, got %+v", e)
			}
		}
	}
	if !foundAlpha || !foundBeta {
		t.Fatalf("missing expected folders: alpha=%v beta=%v entries=%+v", foundAlpha, foundBeta, res.Entries)
	}

	// 2. Browse with show_hidden=1
	req = httptest.NewRequest(http.MethodGet, "/api/agy/fs/dirs?path="+url.QueryEscape(browseRoot)+"&show_hidden=1", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET fs/dirs show_hidden status=%d", rec.Code)
	}
	res = DirBrowseResult{}
	_ = json.Unmarshal(rec.Body.Bytes(), &res)
	foundHidden := false
	for _, e := range res.Entries {
		if e.Name == ".secret" && e.Hidden {
			foundHidden = true
		}
	}
	if !foundHidden {
		t.Fatalf("expected .secret when show_hidden=1")
	}

	// 3. Reject browsing frog dataDir
	req = httptest.NewRequest(http.MethodGet, "/api/agy/fs/dirs?path="+url.QueryEscape(dataDir), nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when browsing dataDir, got %d", rec.Code)
	}

	// 4. Create subfolder via POST /api/agy/fs/dirs
	payload, _ := json.Marshal(map[string]string{
		"parent": browseRoot,
		"name":   "gamma-new",
	})
	req = httptest.NewRequest(http.MethodPost, "/api/agy/fs/dirs", bytes.NewReader(payload))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST fs/dirs status=%d body=%s", rec.Code, rec.Body.String())
	}
	var created DirBrowseEntry
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatalf("decode created: %v", err)
	}
	if created.Name != "gamma-new" {
		t.Fatalf("unexpected created entry: %+v", created)
	}
	if st, err := os.Stat(filepath.Join(browseRoot, "gamma-new")); err != nil || !st.IsDir() {
		t.Fatalf("expected gamma-new dir on disk: %v", err)
	}

	// 5. Reject path traversal in CreateSubDir
	badPayload, _ := json.Marshal(map[string]string{
		"parent": browseRoot,
		"name":   "../escape",
	})
	req = httptest.NewRequest(http.MethodPost, "/api/agy/fs/dirs", bytes.NewReader(badPayload))
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for traversal name, got %d", rec.Code)
	}
}
