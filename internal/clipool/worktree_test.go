package clipool

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"frogbot/internal/host"
)

func initTestGitRepo(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("git"); err != nil {
		t.Skip("git not available")
	}
	dir := t.TempDir()
	run := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v failed: %v\n%s", args, err, string(out))
		}
	}
	run("init", "-b", "main")
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# Frog Multi-Agent Repo\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	run("add", "README.md")
	run("-c", "user.name=test", "-c", "user.email=test@frog.local", "-c", "commit.gpgsign=false", "commit", "-m", "initial")
	return dir
}

func TestParallelWorktreeMultiAgentMergeAndConflict(t *testing.T) {
	repo := initTestGitRepo(t)
	logsDir := filepath.Join(t.TempDir(), "logs")

	qm := NewQuotaManager([]string{"claude", "codex", "agy", "grok"}, 4, 15.0)
	qm.AvailabilityCheck = func(string) bool { return true }
	leases := host.NewLeaseManager()
	pool := NewLocalCLIPool(qm, leases, nil, IsolationOptions{})

	var activeCount atomic.Int32
	var peakConcurrent atomic.Int32

	pool.BuildCommandEx = func(ctx context.Context, cli string, req CLITaskRequest, execDir, prompt string) (*exec.Cmd, error) {
		switch req.Role {
		case "frontend":
			// Simulate frontend agent (claude) writing UI file while overlapping in time with backend agent
			return exec.CommandContext(ctx, "/bin/sh", "-c",
				`echo "export const Page = () => 'hello';" > ui.tsx; sleep 0.25; echo "FRONTEND_OK"`), nil
		case "backend":
			return exec.CommandContext(ctx, "/bin/sh", "-c",
				`echo "package api" > api.go; sleep 0.25; echo "BACKEND_OK"`), nil
		case "conflict":
			return exec.CommandContext(ctx, "/bin/sh", "-c",
				`echo "# Conflicting README" > README.md; echo "CONFLICT_EDIT_OK"`), nil
		case "review":
			return exec.CommandContext(ctx, "/bin/sh", "-c",
				`echo '{"verdict":"pass","issues":[]}'`), nil
		default:
			return exec.CommandContext(ctx, "/bin/sh", "-c", `echo "OK"`), nil
		}
	}

	// Track true parallel concurrency via OnLogChunk / active tracking wrapper
	origBuilder := pool.BuildCommandEx
	pool.BuildCommandEx = func(ctx context.Context, cli string, req CLITaskRequest, execDir, prompt string) (*exec.Cmd, error) {
		if req.Role == "frontend" || req.Role == "backend" {
			cur := activeCount.Add(1)
			for {
				prev := peakConcurrent.Load()
				if cur <= prev || peakConcurrent.CompareAndSwap(prev, cur) {
					break
				}
			}
		}
		return origBuilder(ctx, cli, req, execDir, prompt)
	}

	cbCh := make(chan CLITaskCallback, 8)
	pool.OnComplete = func(cb CLITaskCallback) {
		if cb.Role == "frontend" || cb.Role == "backend" {
			activeCount.Add(-1)
		}
		cbCh <- cb
	}

	// 1. Dispatch Claude (frontend) and Codex (backend) simultaneously on the SAME git repo!
	feState, err := pool.Dispatch(context.Background(), CLITaskRequest{
		BotID:         "dev",
		Mode:          "auto",
		Role:          "frontend",
		CLIPreference: "claude",
		UseWorktree:   true,
		BranchHint:    "ui-home",
		TaskPrompt:    "设计首页",
		Workspace:     repo,
		LogsDir:       logsDir,
	})
	if err != nil {
		t.Fatalf("dispatch frontend: %v", err)
	}
	beState, err := pool.Dispatch(context.Background(), CLITaskRequest{
		BotID:         "dev",
		Mode:          "auto",
		Role:          "backend",
		CLIPreference: "codex",
		UseWorktree:   true,
		BranchHint:    "api-home",
		TaskPrompt:    "实现后端接口",
		Workspace:     repo,
		LogsDir:       logsDir,
	})
	if err != nil {
		t.Fatalf("dispatch backend: %v", err)
	}

	results := map[string]CLITaskCallback{}
	for len(results) < 2 {
		select {
		case cb := <-cbCh:
			results[cb.TaskID] = cb
		case <-time.After(10 * time.Second):
			t.Fatal("timed out waiting for parallel worktree agents")
		}
	}

	if peakConcurrent.Load() < 2 {
		t.Fatalf("expected frontend and backend agents to execute concurrently, peak=%d", peakConcurrent.Load())
	}
	for id, cb := range results {
		if cb.Status != "completed" {
			t.Fatalf("task %s failed: %+v", id, cb)
		}
		if cb.Branch == "" || cb.WorktreePath == "" {
			t.Fatalf("task %s missing worktree metadata: %+v", id, cb)
		}
	}
	if !slices.Contains(results[feState.ID].ChangedFiles, "ui.tsx") {
		t.Fatalf("frontend task missing ui.tsx in ChangedFiles: %+v", results[feState.ID].ChangedFiles)
	}
	if !slices.Contains(results[beState.ID].ChangedFiles, "api.go") {
		t.Fatalf("backend task missing api.go in ChangedFiles: %+v", results[beState.ID].ChangedFiles)
	}

	// 2. InspectDiff for frontend task
	diffRep, err := pool.InspectDiff(context.Background(), feState.ID, 8192)
	if err != nil {
		t.Fatalf("InspectDiff: %v", err)
	}
	if !strings.Contains(diffRep.Patch, "export const Page") {
		t.Fatalf("expected ui.tsx diff patch, got: %s", diffRep.Patch)
	}

	// 3. Structured review task (grok plan + json_schema)
	revState, err := pool.Dispatch(context.Background(), CLITaskRequest{
		BotID:         "dev",
		Mode:          "plan",
		Role:          "review",
		CLIPreference: "grok",
		TargetTaskID:  feState.ID,
		JSONSchema:    `{"type":"object","properties":{"verdict":{"type":"string"}}}`,
		TaskPrompt:    "审核前端改动",
		Workspace:     repo,
		LogsDir:       logsDir,
	})
	if err != nil {
		t.Fatalf("dispatch review: %v", err)
	}
	select {
	case cb := <-cbCh:
		if cb.TaskID != revState.ID || cb.Status != "completed" {
			t.Fatalf("unexpected review cb: %+v", cb)
		}
		if !strings.Contains(cb.StructuredOutput, `"verdict":"pass"`) {
			t.Fatalf("expected structured JSON verdict, got: %q", cb.StructuredOutput)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for review task")
	}

	// 4. Merge both parallel branches cleanly into main & auto-cleanup
	m1, err := pool.MergeTask(context.Background(), feState.ID, true)
	if err != nil || !m1.Merged || !m1.CleanedUp {
		t.Fatalf("merge frontend failed: res=%+v err=%v", m1, err)
	}
	m2, err := pool.MergeTask(context.Background(), beState.ID, true)
	if err != nil || !m2.Merged || !m2.CleanedUp {
		t.Fatalf("merge backend failed: res=%+v err=%v", m2, err)
	}
	if _, err := os.Stat(filepath.Join(repo, "ui.tsx")); err != nil {
		t.Fatalf("expected merged ui.tsx in main repo: %v", err)
	}
	if _, err := os.Stat(filepath.Join(repo, "api.go")); err != nil {
		t.Fatalf("expected merged api.go in main repo: %v", err)
	}

	// 5. Conflict detection & clean merge abort
	confState, err := pool.Dispatch(context.Background(), CLITaskRequest{
		BotID:         "dev",
		Mode:          "auto",
		Role:          "conflict",
		CLIPreference: "agy",
		UseWorktree:   true,
		TaskPrompt:    "修改 README",
		Workspace:     repo,
		LogsDir:       logsDir,
	})
	if err != nil {
		t.Fatalf("dispatch conflict task: %v", err)
	}
	select {
	case cb := <-cbCh:
		if cb.Status != "completed" {
			t.Fatalf("conflict worker failed: %+v", cb)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for conflict task")
	}
	// Make a competing commit on main's README.md
	if err := os.WriteFile(filepath.Join(repo, "README.md"), []byte("# Main Branch Edit\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, _ = runGit(context.Background(), repo, "add", "README.md")
	_, _ = runGit(context.Background(), repo, "-c", "user.name=test", "-c", "user.email=test@frog.local", "-c", "commit.gpgsign=false", "commit", "-m", "main edit")

	mConf, err := pool.MergeTask(context.Background(), confState.ID, true)
	if err != nil {
		t.Fatalf("expected structured conflict result, got error: %v", err)
	}
	if mConf.Merged || !mConf.Conflicted || !slices.Contains(mConf.ConflictFiles, "README.md") {
		t.Fatalf("expected README.md conflict, got: %+v", mConf)
	}
	// Verify main repo was cleanly aborted and has no dirty conflict state
	stOut, _ := runGit(context.Background(), repo, "status", "--porcelain")
	if strings.TrimSpace(stOut) != "" {
		t.Fatalf("main repo should remain clean after conflicted merge abort, got:\n%s", stOut)
	}
	if err := pool.CleanupWorktree(context.Background(), confState.ID); err != nil {
		t.Fatalf("CleanupWorktree: %v", err)
	}
}

func TestBuildCLICommandArgsForSpecialists(t *testing.T) {
	ctx := context.Background()
	schema := `{"type":"object"}`

	agyPlan := buildCLICommandArgs(ctx, "/usr/bin/agy", "agy", "plan", "gemini-4-neon-high", "high", schema, "hello")
	if !slices.Contains(agyPlan.Args, "--mode") || !slices.Contains(agyPlan.Args, "plan") || !slices.Contains(agyPlan.Args, "--model") || !slices.Contains(agyPlan.Args, "--effort") || !slices.Contains(agyPlan.Args, "--json-schema") {
		t.Fatalf("unexpected agy plan args: %v", agyPlan.Args)
	}
	agyAuto := buildCLICommandArgs(ctx, "/usr/bin/agy", "agy", "auto", "", "", "", "hello")
	if !slices.Contains(agyAuto.Args, "--dangerously-skip-permissions") {
		t.Fatalf("unexpected agy auto args: %v", agyAuto.Args)
	}

	grokPlan := buildCLICommandArgs(ctx, "/usr/bin/grok", "grok", "plan", "grok-4.6", "high", schema, "review diff")
	if !slices.Contains(grokPlan.Args, "--permission-mode") || !slices.Contains(grokPlan.Args, "plan") || !slices.Contains(grokPlan.Args, "--reasoning-effort") || !slices.Contains(grokPlan.Args, "--json-schema") {
		t.Fatalf("unexpected grok plan args: %v", grokPlan.Args)
	}

	claudeAuto := buildCLICommandArgs(ctx, "/usr/bin/claude", "claude", "auto", "opus", "high", schema, "build ui")
	if !slices.Contains(claudeAuto.Args, "--dangerously-skip-permissions") || !slices.Contains(claudeAuto.Args, "--model") || !slices.Contains(claudeAuto.Args, "--effort") || !slices.Contains(claudeAuto.Args, "--json-schema") {
		t.Fatalf("unexpected claude auto args: %v", claudeAuto.Args)
	}
}
