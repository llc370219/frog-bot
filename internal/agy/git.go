package agy

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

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
