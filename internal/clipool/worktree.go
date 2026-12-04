package clipool

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"frogbot/internal/procutil"
)

const worktreesDirName = ".frog-worktrees"

// WorktreeInfo describes a per-task isolated Git worktree and branch.
type WorktreeInfo struct {
	RepoRoot   string `json:"repo_root"`
	Path       string `json:"path"`
	Branch     string `json:"branch"`
	BaseBranch string `json:"base_branch"`
}

// DiffReport summarizes and captures git changes produced by a worktree task.
type DiffReport struct {
	TaskID     string   `json:"task_id"`
	BaseBranch string   `json:"base_branch"`
	Branch     string   `json:"branch"`
	Files      []string `json:"files,omitempty"`
	Stat       string   `json:"stat,omitempty"`
	Patch      string   `json:"patch,omitempty"`
	Truncated  bool     `json:"truncated,omitempty"`
}

// MergeResult reports the outcome of merging a worktree task branch back into base.
type MergeResult struct {
	TaskID        string   `json:"task_id"`
	Branch        string   `json:"branch"`
	BaseBranch    string   `json:"base_branch"`
	Merged        bool     `json:"merged"`
	Conflicted    bool     `json:"conflicted,omitempty"`
	ConflictFiles []string `json:"conflict_files,omitempty"`
	CleanedUp     bool     `json:"cleaned_up,omitempty"`
	Summary       string   `json:"summary"`
}

var branchSanitizeRe = regexp.MustCompile(`[^a-zA-Z0-9._-]+`)

func sanitizeBranchSegment(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	s = branchSanitizeRe.ReplaceAllString(s, "-")
	s = strings.Trim(s, "-.")
	if len(s) > 32 {
		s = s[:32]
	}
	if s == "" {
		return "task"
	}
	return s
}

func runGit(ctx context.Context, dir string, args ...string) (string, error) {
	if _, ok := ctx.Deadline(); !ok {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 30*time.Second)
		defer cancel()
	}
	full := append([]string{"-C", dir}, args...)
	cmd := exec.CommandContext(ctx, "git", full...)
	procutil.HideWindow(cmd)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	out := strings.TrimRight(stdout.String(), "\r\n")
	if err != nil {
		errTxt := strings.TrimSpace(stderr.String())
		if errTxt == "" {
			errTxt = strings.TrimSpace(out)
		}
		if errTxt != "" {
			return out, fmt.Errorf("git %s: %s (%w)", strings.Join(args, " "), errTxt, err)
		}
		return out, fmt.Errorf("git %s: %w", strings.Join(args, " "), err)
	}
	return out, nil
}

// IsGitRepo reports whether dir lies inside a valid Git repository with at least one commit.
func IsGitRepo(dir string) bool {
	if strings.TrimSpace(dir) == "" {
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := runGit(ctx, dir, "rev-parse", "--is-inside-work-tree")
	if err != nil || strings.TrimSpace(out) != "true" {
		return false
	}
	if _, err := runGit(ctx, dir, "rev-parse", "--verify", "HEAD"); err != nil {
		return false
	}
	return true
}

func gitRepoRoot(ctx context.Context, dir string) (string, error) {
	out, err := runGit(ctx, dir, "rev-parse", "--show-toplevel")
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(out), nil
}

func currentGitRef(ctx context.Context, dir string) (string, error) {
	branch, err := runGit(ctx, dir, "rev-parse", "--abbrev-ref", "HEAD")
	if err != nil {
		return "", err
	}
	branch = strings.TrimSpace(branch)
	if branch == "" || branch == "HEAD" {
		sha, err := runGit(ctx, dir, "rev-parse", "--short", "HEAD")
		if err != nil {
			return "", err
		}
		return strings.TrimSpace(sha), nil
	}
	return branch, nil
}

// ensureWorktreeExclude keeps .frog-worktrees/ out of git status without touching tracked .gitignore.
func ensureWorktreeExclude(ctx context.Context, repoRoot string) {
	commonDir, err := runGit(ctx, repoRoot, "rev-parse", "--git-common-dir")
	if err != nil || commonDir == "" {
		return
	}
	if !filepath.IsAbs(commonDir) {
		commonDir = filepath.Join(repoRoot, commonDir)
	}
	excludePath := filepath.Join(commonDir, "info", "exclude")
	_ = os.MkdirAll(filepath.Dir(excludePath), 0o755)
	raw, _ := os.ReadFile(excludePath)
	entry := worktreesDirName + "/"
	for _, line := range strings.Split(string(raw), "\n") {
		if strings.TrimSpace(line) == entry || strings.TrimSpace(line) == worktreesDirName {
			return
		}
	}
	var sb strings.Builder
	sb.Write(raw)
	if len(raw) > 0 && raw[len(raw)-1] != '\n' {
		sb.WriteByte('\n')
	}
	sb.WriteString(entry + "\n")
	_ = os.WriteFile(excludePath, []byte(sb.String()), 0o644)
}

// CreateWorktree creates a dedicated Git worktree and branch for one parallel CLI worker.
func CreateWorktree(ctx context.Context, workspace, taskID, cli, role, branchHint, baseRef string) (WorktreeInfo, error) {
	repoRoot, err := gitRepoRoot(ctx, workspace)
	if err != nil {
		return WorktreeInfo{}, fmt.Errorf("工作区不是有效的 Git 仓库: %w", err)
	}
	ensureWorktreeExclude(ctx, repoRoot)

	base := strings.TrimSpace(baseRef)
	if base == "" {
		base, err = currentGitRef(ctx, repoRoot)
		if err != nil {
			return WorktreeInfo{}, err
		}
	}

	tag := branchHint
	if tag == "" {
		if role != "" {
			tag = role + "-" + cli
		} else {
			tag = cli
		}
	}
	branch := fmt.Sprintf("frog/%s/%s", sanitizeBranchSegment(tag), sanitizeBranchSegment(taskID))
	wtRoot := filepath.Join(repoRoot, worktreesDirName)
	if err := os.MkdirAll(wtRoot, 0o755); err != nil {
		return WorktreeInfo{}, err
	}
	wtPath := filepath.Join(wtRoot, sanitizeBranchSegment(taskID))

	if _, err := runGit(ctx, repoRoot, "worktree", "add", "-b", branch, wtPath, base); err != nil {
		return WorktreeInfo{}, err
	}
	return WorktreeInfo{
		RepoRoot:   repoRoot,
		Path:       wtPath,
		Branch:     branch,
		BaseBranch: base,
	}, nil
}

// CommitAndDiffWorktree auto-commits any uncommitted worker edits onto the task's isolated branch
// and computes changed files + git diff --stat relative to baseBranch.
func CommitAndDiffWorktree(ctx context.Context, wt WorktreeInfo, taskID, cli, role string) ([]string, string, error) {
	if wt.Path == "" {
		return nil, "", nil
	}
	st, err := runGit(ctx, wt.Path, "status", "--porcelain")
	if err == nil && strings.TrimSpace(st) != "" {
		if _, err := runGit(ctx, wt.Path, "add", "-A"); err == nil {
			label := cli
			if role != "" {
				label = role + "/" + cli
			}
			msg := fmt.Sprintf("frog(%s): %s", label, taskID)
			_, _ = runGit(ctx, wt.Path,
				"-c", "user.name=frog-agent",
				"-c", "user.email=agent@frog.local",
				"-c", "commit.gpgsign=false",
				"commit", "-m", msg)
		}
	}

	rangeSpec := wt.BaseBranch + "..." + wt.Branch
	namesOut, err := runGit(ctx, wt.RepoRoot, "diff", "--name-only", rangeSpec)
	if err != nil {
		return nil, "", err
	}
	var files []string
	for _, line := range strings.Split(namesOut, "\n") {
		line = strings.TrimSpace(line)
		if line != "" {
			files = append(files, line)
		}
	}
	sort.Strings(files)
	statOut, _ := runGit(ctx, wt.RepoRoot, "diff", "--stat", rangeSpec)
	return files, strings.TrimSpace(statOut), nil
}

// InspectWorktreeDiff returns the file list, diff stat, and bounded patch of a task branch vs base.
func InspectWorktreeDiff(ctx context.Context, repoRoot, taskID, baseBranch, branch string, maxBytes int) (DiffReport, error) {
	if repoRoot == "" || branch == "" || baseBranch == "" {
		return DiffReport{}, errors.New("该任务未使用 Git Worktree 分支，无法生成分支差异")
	}
	if maxBytes <= 0 {
		maxBytes = 24 << 10
	}
	rangeSpec := baseBranch + "..." + branch
	namesOut, err := runGit(ctx, repoRoot, "diff", "--name-only", rangeSpec)
	if err != nil {
		return DiffReport{}, err
	}
	var files []string
	for _, l := range strings.Split(namesOut, "\n") {
		if l = strings.TrimSpace(l); l != "" {
			files = append(files, l)
		}
	}
	statOut, _ := runGit(ctx, repoRoot, "diff", "--stat", rangeSpec)
	patchOut, _ := runGit(ctx, repoRoot, "diff", rangeSpec)
	truncated := false
	if len(patchOut) > maxBytes {
		patchOut = patchOut[:maxBytes] + "\n... (diff truncated)\n"
		truncated = true
	}
	return DiffReport{
		TaskID:     taskID,
		BaseBranch: baseBranch,
		Branch:     branch,
		Files:      files,
		Stat:       strings.TrimSpace(statOut),
		Patch:      patchOut,
		Truncated:  truncated,
	}, nil
}

// MergeWorktree merges a task's branch into the repository's current HEAD (safely aborting on conflicts).
func MergeWorktree(ctx context.Context, repoRoot, wtPath, baseBranch, branch, taskID string, cleanup bool) (MergeResult, error) {
	if repoRoot == "" || branch == "" {
		return MergeResult{}, errors.New("该任务没有可合并的 Git Worktree 分支")
	}
	cur, err := currentGitRef(ctx, repoRoot)
	if err != nil {
		return MergeResult{}, err
	}
	targetBase := cur
	if baseBranch != "" && cur != baseBranch {
		targetBase = cur
	}

	out, mergeErr := runGit(ctx, repoRoot,
		"-c", "user.name=frog-agent",
		"-c", "user.email=agent@frog.local",
		"-c", "commit.gpgsign=false",
		"merge", "--no-ff", "-m", fmt.Sprintf("merge %s (%s)", branch, taskID), branch)
	if mergeErr != nil {
		confOut, _ := runGit(ctx, repoRoot, "diff", "--name-only", "--diff-filter=U")
		var conflicts []string
		for _, l := range strings.Split(confOut, "\n") {
			if l = strings.TrimSpace(l); l != "" {
				conflicts = append(conflicts, l)
			}
		}
		// Always abort a conflicted merge so main repo working tree stays clean.
		_, _ = runGit(ctx, repoRoot, "merge", "--abort")
		if len(conflicts) > 0 {
			return MergeResult{
				TaskID:        taskID,
				Branch:        branch,
				BaseBranch:    targetBase,
				Merged:        false,
				Conflicted:    true,
				ConflictFiles: conflicts,
				Summary:       fmt.Sprintf("合并 %s 到 %s 出现冲突（已自动回滚保持主分支干净），冲突文件：%s", branch, targetBase, strings.Join(conflicts, ", ")),
			}, nil
		}
		return MergeResult{}, mergeErr
	}

	res := MergeResult{
		TaskID:     taskID,
		Branch:     branch,
		BaseBranch: targetBase,
		Merged:     true,
		Summary:    fmt.Sprintf("已将分支 %s 合并至 %s。\n%s", branch, targetBase, strings.TrimSpace(out)),
	}
	if cleanup {
		if err := CleanupWorktree(ctx, repoRoot, wtPath, branch); err == nil {
			res.CleanedUp = true
		}
	}
	return res, nil
}

// CleanupWorktree removes a task's worktree directory and deletes its temporary branch.
func CleanupWorktree(ctx context.Context, repoRoot, wtPath, branch string) error {
	if repoRoot == "" {
		return errors.New("缺少仓库根目录")
	}
	var errs []error
	if wtPath != "" {
		if _, err := runGit(ctx, repoRoot, "worktree", "remove", "--force", wtPath); err != nil {
			if _, statErr := os.Stat(wtPath); statErr == nil {
				if rmErr := os.RemoveAll(wtPath); rmErr != nil {
					errs = append(errs, err)
				}
			}
			_, _ = runGit(ctx, repoRoot, "worktree", "prune")
		}
	}
	if branch != "" {
		if _, err := runGit(ctx, repoRoot, "branch", "-D", branch); err != nil {
			if !strings.Contains(err.Error(), "not found") {
				errs = append(errs, err)
			}
		}
	}
	return errors.Join(errs...)
}
