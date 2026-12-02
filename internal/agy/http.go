package agy

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"frogbot/internal/onefrog"
)

const (
	maxBody       = 1 << 20
	maxProjUpload = 20 << 20
)

// Handler 暴露 /api/agy/... 路由（直连 agy 状态、项目文件夹、对话会话、实时流与权限确认）。
func (h *Hub) Handler() http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /api/agy/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, h.Status(r.Context()), nil)
	})

	mux.HandleFunc("POST /api/agy/agent", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Agent string `json:"agent"`
		}
		if !decodeJSON(w, r, &body, 4096) {
			return
		}
		st, err := h.SetDefaultAgent(r.Context(), body.Agent)
		writeJSON(w, st, err)
	})

	mux.HandleFunc("GET /api/agy/fs/dirs", func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		showHidden := q.Get("show_hidden") == "1" || q.Get("show_hidden") == "true"
		discover := q.Get("discover") == "1" || q.Get("discover") == "true"
		res, err := h.BrowseDirs(q.Get("path"), showHidden, discover)
		writeJSON(w, res, err)
	})

	mux.HandleFunc("POST /api/agy/fs/dirs", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Parent string `json:"parent"`
			Name   string `json:"name"`
		}
		if !decodeJSON(w, r, &body, 8192) {
			return
		}
		entry, err := h.CreateSubDir(body.Parent, body.Name)
		writeJSON(w, entry, err)
	})

	mux.HandleFunc("GET /api/agy/projects", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, h.ListProjects(), nil)
	})

	mux.HandleFunc("POST /api/agy/projects", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Name string `json:"name"`
			Path string `json:"path"`
		}
		if !decodeJSON(w, r, &body, 8192) {
			return
		}
		p, err := h.CreateProject(body.Name, body.Path)
		writeJSON(w, p, err)
	})

	mux.HandleFunc("DELETE /api/agy/projects/{id}", func(w http.ResponseWriter, r *http.Request) {
		delFiles := r.URL.Query().Get("delete_files") == "1"
		err := h.DeleteProject(r.PathValue("id"), delFiles)
		writeJSON(w, map[string]bool{"ok": true}, err)
	})

	mux.HandleFunc("GET /api/agy/projects/{id}/files", func(w http.ResponseWriter, r *http.Request) {
		root, err := h.ResolveWorkspaceDir(r.Context(), r.PathValue("id"), r.URL.Query().Get("root"))
		if err != nil {
			http.Error(w, err.Error(), http.StatusNotFound)
			return
		}
		serveProjectFile(w, r, root)
	})

	mux.HandleFunc("GET /api/agy/files", func(w http.ResponseWriter, r *http.Request) {
		root, err := h.ResolveWorkspaceDir(r.Context(), r.URL.Query().Get("project_id"), r.URL.Query().Get("root"))
		if err != nil {
			http.Error(w, err.Error(), http.StatusNotFound)
			return
		}
		serveProjectFile(w, r, root)
	})

	mux.HandleFunc("GET /api/agy/worktrees", func(w http.ResponseWriter, r *http.Request) {
		list, err := h.ListWorktrees(r.Context(), r.URL.Query().Get("project_id"), r.URL.Query().Get("path"))
		if err != nil {
			writeJSON(w, []GitWorktreeEntry{}, nil)
			return
		}
		writeJSON(w, list, nil)
	})

	mux.HandleFunc("POST /api/agy/projects/{id}/uploads", func(w http.ResponseWriter, r *http.Request) {
		proj, ok := h.FindProject(r.PathValue("id"))
		if !ok {
			http.Error(w, "项目不存在", http.StatusNotFound)
			return
		}
		handleProjectUpload(w, r, proj.Path)
	})

	mux.HandleFunc("GET /api/agy/sessions", func(w http.ResponseWriter, r *http.Request) {
		list, err := h.ListSessions(r.Context(), r.URL.Query().Get("project_id"))
		if err == nil {
			if wantAgent := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("agent"))); wantAgent != "" && wantAgent != "all" {
				filtered := make([]SessionSummary, 0, len(list))
				for _, s := range list {
					if strings.EqualFold(s.Agent, wantAgent) {
						filtered = append(filtered, s)
					}
				}
				list = filtered
			}
		}
		writeJSON(w, list, err)
	})

	mux.HandleFunc("POST /api/agy/sessions", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			ProjectID string `json:"project_id"`
			Agent     string `json:"agent"`
			Mode      string `json:"mode"`
			Model     string `json:"model"`
		}
		if !decodeJSON(w, r, &body, 8192) {
			return
		}
		snap, err := h.CreateSession(r.Context(), body.ProjectID, body.Agent, body.Mode, body.Model)
		writeJSON(w, snap, err)
	})

	mux.HandleFunc("POST /api/agy/sessions/{id}/config", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Mode          string `json:"mode"`
			Model         string `json:"model"`
			Title         string `json:"title"`
			ThinkingDepth string `json:"thinking_depth"`
			FastMode      *bool  `json:"fast_mode"`
		}
		if !decodeJSON(w, r, &body, 8192) {
			return
		}
		sum, err := h.UpdateSessionOptions(r.Context(), r.PathValue("id"), body.Mode, body.Model, body.Title, body.ThinkingDepth, body.FastMode)
		writeJSON(w, sum, err)
	})

	mux.HandleFunc("DELETE /api/agy/sessions/{id}", func(w http.ResponseWriter, r *http.Request) {
		err := h.DeleteSession(r.Context(), r.PathValue("id"))
		writeJSON(w, map[string]bool{"ok": true}, err)
	})

	mux.HandleFunc("POST /api/agy/sessions/{id}/messages", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			ProjectID string `json:"project_id"`
			Text      string `json:"text"`
			Behavior  string `json:"behavior"` // "" | "follow_up" | "steer"
		}
		if !decodeJSON(w, r, &body, maxBody) {
			return
		}
		res, err := h.SendPrompt(r.Context(), r.PathValue("id"), body.ProjectID, body.Text, body.Behavior)
		writeJSON(w, res, err)
	})

	mux.HandleFunc("DELETE /api/agy/sessions/{id}/queue/{queueId}", func(w http.ResponseWriter, r *http.Request) {
		err := h.CancelQueued(r.PathValue("id"), r.PathValue("queueId"))
		writeJSON(w, map[string]bool{"ok": true}, err)
	})

	mux.HandleFunc("POST /api/agy/sessions/{id}/stop", func(w http.ResponseWriter, r *http.Request) {
		err := h.StopPrompt(r.PathValue("id"))
		writeJSON(w, map[string]bool{"ok": true}, err)
	})

	mux.HandleFunc("POST /api/agy/sessions/{id}/permissions/{permId}", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			OptionID string `json:"option_id"`
		}
		if !decodeJSON(w, r, &body, 4096) {
			return
		}
		err := h.DecidePermission(r.PathValue("id"), r.PathValue("permId"), body.OptionID)
		writeJSON(w, map[string]bool{"ok": true}, err)
	})

	mux.HandleFunc("GET /api/agy/sessions/{id}/stream", h.serveStream)
	return mux
}

func (h *Hub) serveStream(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	snap, live, unsub, err := h.Subscribe(r.Context(), r.PathValue("id"), r.URL.Query().Get("project_id"))
	if err != nil {
		writeJSON(w, nil, err)
		return
	}
	defer unsub()

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("X-Accel-Buffering", "no")

	send := func(ev StreamEvent) {
		if r.Context().Err() != nil {
			return
		}
		if ev.Seq > 0 {
			fmt.Fprintf(w, "id: %d\n", ev.Seq)
		}
		raw, _ := json.Marshal(ev)
		fmt.Fprintf(w, "data: %s\n\n", raw)
		flusher.Flush()
	}

	send(StreamEvent{Kind: "snapshot", Time: time.Now(), Data: snap})
	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()

	for {
		select {
		case ev, open := <-live:
			if !open {
				return
			}
			send(ev)
		case <-ping.C:
			fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		case <-r.Context().Done():
			return
		}
	}
}

func serveProjectFile(w http.ResponseWriter, r *http.Request, root string) {
	rel := strings.TrimSpace(r.URL.Query().Get("path"))
	if rel == "" {
		// 未传 path 时列出该目录第一层或指定子目录的内容，方便界面浏览项目文件夹
		dir := root
		if sub := strings.TrimSpace(r.URL.Query().Get("dir")); sub != "" {
			var err error
			dir, err = onefrog.ResolvePath(root, sub)
			if err != nil {
				writeJSON(w, nil, err)
				return
			}
		}
		entries, err := os.ReadDir(dir)
		if err != nil {
			writeJSON(w, nil, err)
			return
		}
		relDir, _ := filepath.Rel(root, dir)
		relDir = filepath.ToSlash(relDir)
		if relDir == "." {
			relDir = ""
		}
		gitMeta := inspectProjectGit(root)
		type item struct {
			Name      string `json:"name"`
			Path      string `json:"path,omitempty"`
			IsDir     bool   `json:"is_dir"`
			Size      int64  `json:"size,omitempty"`
			GitStatus string `json:"git_status,omitempty"`
		}
		out := make([]item, 0, len(entries))
		for _, e := range entries {
			if e.Name() == ".git" || e.Name() == "node_modules" || e.Name() == ".frog-uploads" {
				continue
			}
			var sz int64
			if info, err := e.Info(); err == nil && !e.IsDir() {
				sz = info.Size()
			}
			itemRel := e.Name()
			if relDir != "" {
				itemRel = relDir + "/" + e.Name()
			}
			st := gitMeta.StatusByPath[itemRel]
			if st == "" && e.IsDir() && len(gitMeta.StatusByPath) > 0 {
				prefix := itemRel + "/"
				for p, code := range gitMeta.StatusByPath {
					if strings.HasPrefix(p, prefix) {
						st = code
						break
					}
				}
			}
			out = append(out, item{Name: e.Name(), Path: itemRel, IsDir: e.IsDir(), Size: sz, GitStatus: st})
		}
		sort.Slice(out, func(i, j int) bool {
			if out[i].IsDir != out[j].IsDir {
				return out[i].IsDir
			}
			return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
		})
		writeJSON(w, out, nil)
		return
	}
	p, err := onefrog.ResolvePath(root, rel)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	st, err := os.Stat(p)
	if err != nil || st.IsDir() {
		http.Error(w, "文件不存在", http.StatusNotFound)
		return
	}
	f, err := os.Open(p)
	if err != nil {
		http.Error(w, "打不开文件", http.StatusInternalServerError)
		return
	}
	defer f.Close()
	ct := mime.TypeByExtension(strings.ToLower(filepath.Ext(p)))
	if ct == "" {
		ct = "application/octet-stream"
	}
	if strings.HasPrefix(ct, "text/html") || strings.Contains(ct, "svg") || strings.Contains(ct, "javascript") {
		ct = "text/plain; charset=utf-8"
	}
	w.Header().Set("Content-Type", ct)
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Security-Policy", "sandbox")
	disp := "inline"
	if r.URL.Query().Get("download") != "" {
		disp = "attachment"
	}
	w.Header().Set("Content-Disposition", mime.FormatMediaType(disp, map[string]string{"filename": filepath.Base(p)}))
	http.ServeContent(w, r, "", st.ModTime(), f)
}

type projectUploadResult struct {
	Name string `json:"name"`
	Path string `json:"path"`
	Size int64  `json:"size"`
}

func handleProjectUpload(w http.ResponseWriter, r *http.Request, root string) {
	r.Body = http.MaxBytesReader(w, r.Body, maxProjUpload+(1<<20))
	mr, err := r.MultipartReader()
	if err != nil {
		writeJSON(w, nil, errors.New("需要 multipart 上传"))
		return
	}
	uploadDir := filepath.Join(root, ".frog-uploads")
	if err := os.MkdirAll(uploadDir, 0o755); err != nil {
		writeJSON(w, nil, fmt.Errorf("创建上传目录失败：%w", err))
		return
	}
	out := make([]projectUploadResult, 0, 4)
	committed := false
	defer func() {
		if !committed {
			for _, a := range out {
				_ = os.Remove(filepath.Join(root, filepath.FromSlash(a.Path)))
			}
		}
	}()
	for {
		part, err := mr.NextPart()
		if err == io.EOF {
			break
		}
		if err != nil {
			writeJSON(w, nil, errors.New("上传未完成或超过大小限制"))
			return
		}
		rawName := filepath.Base(strings.TrimSpace(part.FileName()))
		if rawName == "" || rawName == "." || rawName == "/" {
			_ = part.Close()
			continue
		}
		if len(out) >= 16 {
			_ = part.Close()
			writeJSON(w, nil, errors.New("一次最多上传 16 个文件"))
			return
		}
		safeName := strings.NewReplacer("/", "_", "\\", "_", "..", "_").Replace(rawName)
		destName := fmt.Sprintf("%s_%s", newShortID("att"), safeName)
		destPath := filepath.Join(uploadDir, destName)
		f, err := os.OpenFile(destPath, os.O_CREATE|os.O_WRONLY|os.O_EXCL, 0o644)
		if err != nil {
			_ = part.Close()
			writeJSON(w, nil, fmt.Errorf("保存附件失败：%w", err))
			return
		}
		n, copyErr := io.Copy(f, io.LimitReader(part, maxProjUpload+1))
		closeErr := f.Close()
		_ = part.Close()
		if copyErr != nil || closeErr != nil {
			_ = os.Remove(destPath)
			writeJSON(w, nil, errors.New("写入附件失败"))
			return
		}
		if n > maxProjUpload {
			_ = os.Remove(destPath)
			writeJSON(w, nil, errors.New("单个附件超过 20MB 限制"))
			return
		}
		out = append(out, projectUploadResult{
			Name: rawName,
			Path: ".frog-uploads/" + destName,
			Size: n,
		})
	}
	if len(out) == 0 {
		writeJSON(w, nil, errors.New("请选择要上传的文件"))
		return
	}
	committed = true
	writeJSON(w, out, nil)
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any, limit int64) bool {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	dec := json.NewDecoder(r.Body)
	if err := dec.Decode(dst); err != nil {
		writeJSON(w, nil, errors.New("请求格式无效"))
		return false
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		writeJSON(w, nil, errors.New("请求包含多余内容"))
		return false
	}
	return true
}

func writeJSON(w http.ResponseWriter, v any, err error) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	if err != nil {
		w.WriteHeader(http.StatusBadRequest)
		v = map[string]string{"error": err.Error()}
	}
	_ = json.NewEncoder(w).Encode(v)
}
