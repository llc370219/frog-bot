package agy

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"frogbot/internal/procutil"
)

// GitWorktreeEntry 描述一个 Git 仓库下的单个工作区（主仓库或某个 worktree 分支目录）。
type GitWorktreeEntry struct {
	Path         string `json:"path"`
	Name         string `json:"name"`
	Branch       string `json:"branch"`
	IsMain       bool   `json:"is_main"`
	ChangedFiles int    `json:"changed_files,omitempty"`
	DiffSummary  string `json:"diff_summary,omitempty"`
}

type gitProjectMeta struct {
	Branch       string
	RepoRoot     string
	ChangedFiles int
	DiffSummary  string
	StatusByPath map[string]string
}

// gitWorktreeInfo 描述一个工作目录所属的主 Git 仓库、当前 worktree 目录与分支名。
// 同一 Git 仓库的多个 worktree（例如 Orca workspaces 或 .frog-worktrees）会解析到同一个 RepoRoot。
type gitWorktreeInfo struct {
	RepoRoot   string
	Worktree   string
	Branch     string
	IsWorktree bool
}

type cachedGitWorktree struct {
	info gitWorktreeInfo
	at   time.Time
}

var (
	gitWorktreeCacheMu sync.RWMutex
	gitWorktreeCache   = map[string]cachedGitWorktree{}
)

const gitWorktreeCacheTTL = 30 * time.Second

func cachedGitWorktreeInfo(dir string) (gitWorktreeInfo, bool) {
	key := pathMatchKey(dir)
	if key == "" {
		return gitWorktreeInfo{}, false
	}
	gitWorktreeCacheMu.RLock()
	entry, ok := gitWorktreeCache[key]
	gitWorktreeCacheMu.RUnlock()
	if !ok || time.Since(entry.at) > gitWorktreeCacheTTL {
		return gitWorktreeInfo{}, false
	}
	return entry.info, true
}

// inspectGitWorktreeInfo 快速探测目录所属的 Git 主仓库根目录与当前分支（带 30 秒内存缓存）。
func inspectGitWorktreeInfo(dir string) gitWorktreeInfo {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return gitWorktreeInfo{}
	}
	if cached, ok := cachedGitWorktreeInfo(dir); ok {
		return cached
	}

	info := probeGitWorktreeInfo(dir)
	key := pathMatchKey(dir)
	if key != "" {
		gitWorktreeCacheMu.Lock()
		gitWorktreeCache[key] = cachedGitWorktree{info: info, at: time.Now()}
		gitWorktreeCacheMu.Unlock()
	}
	return info
}

func probeGitWorktreeInfo(dir string) gitWorktreeInfo {
	if st, err := os.Stat(dir); err != nil || !st.IsDir() {
		// 若 worktree 目录已被清理，尝试从 .frog-worktrees/<name> 推断归属主仓
		clean := filepath.Clean(dir)
		parent := filepath.Dir(clean)
		if filepath.Base(parent) == ".frog-worktrees" {
			repoRoot := filepath.Dir(parent)
			if gst, gerr := os.Stat(filepath.Join(repoRoot, ".git")); gerr == nil && gst != nil {
				return gitWorktreeInfo{
					RepoRoot:   realOrClean(repoRoot),
					Worktree:   clean,
					Branch:     filepath.Base(clean),
					IsWorktree: true,
				}
			}
		}
		return gitWorktreeInfo{}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 600*time.Millisecond)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", dir, "rev-parse", "--git-common-dir", "--show-toplevel", "--abbrev-ref", "HEAD")
	procutil.HideWindow(cmd)
	out, err := cmd.Output()
	if err != nil {
		return gitWorktreeInfo{}
	}
	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	if len(lines) < 3 {
		return gitWorktreeInfo{}
	}
	commonDir := strings.TrimSpace(lines[0])
	topLevel := strings.TrimSpace(lines[1])
	branch := strings.TrimSpace(lines[2])
	if topLevel == "" || branch == "" {
		return gitWorktreeInfo{}
	}
	if !filepath.IsAbs(commonDir) {
		commonDir = filepath.Join(dir, commonDir)
	}
	commonDir = realOrClean(commonDir)
	topLevel = realOrClean(topLevel)

	repoRoot := topLevel
	if filepath.Base(commonDir) == ".git" {
		repoRoot = realOrClean(filepath.Dir(commonDir))
	}
	return gitWorktreeInfo{
		RepoRoot:   repoRoot,
		Worktree:   topLevel,
		Branch:     branch,
		IsWorktree: pathMatchKey(topLevel) != pathMatchKey(repoRoot),
	}
}

// warmGitWorktreeDirs 并发预热一组目录的 Git worktree 信息，避免串行 fork git 拖慢会话列表。
func warmGitWorktreeDirs(dirs []string) {
	seen := map[string]bool{}
	var todo []string
	for _, d := range dirs {
		d = strings.TrimSpace(d)
		if d == "" {
			continue
		}
		k := pathMatchKey(d)
		if k == "" || seen[k] {
			continue
		}
		seen[k] = true
		if _, ok := cachedGitWorktreeInfo(d); !ok {
			todo = append(todo, d)
		}
	}
	if len(todo) == 0 {
		return
	}
	sem := make(chan struct{}, 8)
	var wg sync.WaitGroup
	for _, d := range todo {
		wg.Add(1)
		sem <- struct{}{}
		go func(dir string) {
			defer wg.Done()
			defer func() { <-sem }()
			_ = inspectGitWorktreeInfo(dir)
		}(d)
	}
	wg.Wait()
}

// inspectProjectGit 快速读取目录的 Git 分支与未提交变更（超时 800ms，非 Git 目录静默返回空）。
func inspectProjectGit(dir string) gitProjectMeta {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return gitProjectMeta{}
	}
	wt := inspectGitWorktreeInfo(dir)
	if wt.Branch == "" {
		return gitProjectMeta{}
	}

	meta := gitProjectMeta{
		Branch:       wt.Branch,
		RepoRoot:     wt.RepoRoot,
		StatusByPath: map[string]string{},
	}

	ctx, cancel := context.WithTimeout(context.Background(), 800*time.Millisecond)
	defer cancel()
	statusCmd := exec.CommandContext(ctx, "git", "-C", dir, "status", "--porcelain=v1", "-uall")
	procutil.HideWindow(statusCmd)
	stOut, err := statusCmd.Output()
	if err != nil {
		return meta
	}
	lines := strings.Split(strings.TrimRight(string(stOut), "\r\n"), "\n")
	for _, line := range lines {
		if len(line) < 4 {
			continue
		}
		code := line[:2]
		rawPath := strings.TrimSpace(line[3:])
		if idx := strings.LastIndex(rawPath, " -> "); idx >= 0 {
			rawPath = strings.TrimSpace(rawPath[idx+4:])
		}
		rawPath = strings.Trim(rawPath, `"`)
		rel := filepath.ToSlash(filepath.Clean(rawPath))
		if rel == "" || rel == "." {
			continue
		}
		badge := "M"
		switch {
		case code == "??":
			badge = "A"
		case strings.Contains(code, "A"):
			badge = "A"
		case strings.Contains(code, "D"):
			badge = "D"
		}
		meta.StatusByPath[rel] = badge
		meta.ChangedFiles++
	}
	if meta.ChangedFiles > 0 {
		meta.DiffSummary = fmt.Sprintf("%d 个变更", meta.ChangedFiles)
	}
	return meta
}

// ListGitWorktrees 列出 dir 所属 Git 仓库下的所有工作区（主目录 + 全部 worktree 分区），并附带各分区未提交变更数。
func ListGitWorktrees(dir string) []GitWorktreeEntry {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return nil
	}
	info := inspectGitWorktreeInfo(dir)
	repoRoot := info.RepoRoot
	if repoRoot == "" {
		return nil
	}

	ctx, cancel := context.WithTimeout(context.Background(), 900*time.Millisecond)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "-C", repoRoot, "worktree", "list", "--porcelain")
	procutil.HideWindow(cmd)
	out, err := cmd.Output()
	if err != nil {
		return nil
	}

	var entries []GitWorktreeEntry
	var curPath, curBranch, curHead string
	flush := func() {
		if curPath == "" {
			return
		}
		clean := realOrClean(curPath)
		if st, serr := os.Stat(clean); serr != nil || !st.IsDir() {
			curPath, curBranch, curHead = "", "", ""
			return
		}
		branch := strings.TrimSpace(curBranch)
		if branch == "" && curHead != "" {
			if len(curHead) > 7 {
				branch = curHead[:7]
			} else {
				branch = curHead
			}
		}
		if branch == "" {
			branch = filepath.Base(clean)
		}
		isMain := pathMatchKey(clean) == pathMatchKey(repoRoot)
		entries = append(entries, GitWorktreeEntry{
			Path:   clean,
			Name:   filepath.Base(clean),
			Branch: branch,
			IsMain: isMain,
		})
		curPath, curBranch, curHead = "", "", ""
	}

	for _, raw := range strings.Split(string(out), "\n") {
		line := strings.TrimSpace(raw)
		if line == "" {
			flush()
			continue
		}
		switch {
		case strings.HasPrefix(line, "worktree "):
			if curPath != "" {
				flush()
			}
			curPath = strings.TrimSpace(strings.TrimPrefix(line, "worktree "))
		case strings.HasPrefix(line, "HEAD "):
			curHead = strings.TrimSpace(strings.TrimPrefix(line, "HEAD "))
		case strings.HasPrefix(line, "branch "):
			ref := strings.TrimSpace(strings.TrimPrefix(line, "branch "))
			curBranch = strings.TrimPrefix(ref, "refs/heads/")
		}
	}
	flush()

	if len(entries) == 0 {
		return nil
	}

	// 并发补充每个 worktree 的未提交变更数
	var wg sync.WaitGroup
	sem := make(chan struct{}, 6)
	for i := range entries {
		wg.Add(1)
		sem <- struct{}{}
		go func(idx int) {
			defer wg.Done()
			defer func() { <-sem }()
			m := inspectProjectGit(entries[idx].Path)
			entries[idx].ChangedFiles = m.ChangedFiles
			entries[idx].DiffSummary = m.DiffSummary
		}(i)
	}
	wg.Wait()

	sort.SliceStable(entries, func(i, j int) bool {
		if entries[i].IsMain != entries[j].IsMain {
			return entries[i].IsMain
		}
		return strings.ToLower(entries[i].Branch) < strings.ToLower(entries[j].Branch)
	})
	return entries
}
