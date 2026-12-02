package agy

import (
	"context"
	"fmt"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

type gitProjectMeta struct {
	Branch       string
	ChangedFiles int
	DiffSummary  string
	StatusByPath map[string]string
}

// inspectProjectGit 快速读取目录的 Git 分支与未提交变更（超时 800ms，非 Git 目录静默返回空）。
func inspectProjectGit(dir string) gitProjectMeta {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return gitProjectMeta{}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 800*time.Millisecond)
	defer cancel()

	branchCmd := exec.CommandContext(ctx, "git", "-C", dir, "rev-parse", "--abbrev-ref", "HEAD")
	out, err := branchCmd.Output()
	if err != nil {
		return gitProjectMeta{}
	}
	branch := strings.TrimSpace(string(out))
	if branch == "" {
		return gitProjectMeta{}
	}

	meta := gitProjectMeta{
		Branch:       branch,
		StatusByPath: map[string]string{},
	}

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
