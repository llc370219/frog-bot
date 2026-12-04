package clipool

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"frogbot/internal/agy"
	"frogbot/internal/host"
	"frogbot/internal/procutil"
	"frogbot/internal/vault"
)

const MaxCallbackSummaryChars = 800

// CLITaskRequest requests an async heavy coding/repair/review job on the LocalCLIPool.
type CLITaskRequest struct {
	BotID          string   `json:"bot_id"`
	Mode           string   `json:"mode"` // "plan" | "auto"
	Role           string   `json:"role,omitempty"`
	CLIPreference  string   `json:"cli_preference,omitempty"`
	Model          string   `json:"model,omitempty"`
	Effort         string   `json:"effort,omitempty"`
	FallbackChain  []string `json:"fallback_chain,omitempty"`
	AllowedCLIs    []string `json:"allowed_clis,omitempty"`
	TaskPrompt     string   `json:"task_prompt"`
	Workspace      string   `json:"workspace"`
	LogsDir        string   `json:"logs_dir"`
	TimeoutSec     int      `json:"timeout_sec,omitempty"`
	Priority       Priority `json:"priority,omitempty"`
	ExecSocketPath string   `json:"exec_socket_path,omitempty"`
	Tainted        bool     `json:"tainted,omitempty"`
	UseWorktree    bool     `json:"worktree,omitempty"`
	BranchHint     string   `json:"branch,omitempty"`
	BaseRef        string   `json:"base_ref,omitempty"`
	JSONSchema     string   `json:"json_schema,omitempty"`
	TargetTaskID   string   `json:"target_task_id,omitempty"`
}

// CLITaskState tracks the lifecycle of one dispatched Coding CLI task.
type CLITaskState struct {
	ID               string    `json:"id"`
	BotID            string    `json:"bot_id"`
	CLI              string    `json:"cli"`
	Mode             string    `json:"mode"`
	Model            string    `json:"model,omitempty"`
	Effort           string    `json:"effort,omitempty"`
	Role             string    `json:"role,omitempty"`
	Status           string    `json:"status"` // queued | running | completed | failed | cancelled
	LogPath          string    `json:"log_path"`
	PromptBrief      string    `json:"prompt_brief"`
	Workspace        string    `json:"workspace,omitempty"`
	RepoRoot         string    `json:"repo_root,omitempty"`
	WorktreePath     string    `json:"worktree_path,omitempty"`
	Branch           string    `json:"branch,omitempty"`
	BaseBranch       string    `json:"base_branch,omitempty"`
	TargetTaskID     string    `json:"target_task_id,omitempty"`
	StartedAt        time.Time `json:"started_at"`
	FinishedAt       time.Time `json:"finished_at,omitempty"`
	ExitCode         int       `json:"exit_code"`
	Summary          string    `json:"summary,omitempty"`
	DiffStat         string    `json:"diff_stat,omitempty"`
	StructuredOutput string    `json:"structured_output,omitempty"`
	ChangedFiles     []string  `json:"changed_files,omitempty"`
	Merged           bool      `json:"merged,omitempty"`
	CleanedUp        bool      `json:"cleaned_up,omitempty"`
	Error            string    `json:"error,omitempty"`
}

// CLITaskCallback is the condensed <=800-char payload delivered back to the Bot Actor Inbox.
type CLITaskCallback struct {
	TaskID           string        `json:"task_id"`
	BotID            string        `json:"bot_id"`
	CLI              string        `json:"cli"`
	Mode             string        `json:"mode"`
	Role             string        `json:"role,omitempty"`
	Status           string        `json:"status"`
	Summary          string        `json:"summary"`
	Branch           string        `json:"branch,omitempty"`
	BaseBranch       string        `json:"base_branch,omitempty"`
	WorktreePath     string        `json:"worktree_path,omitempty"`
	DiffStat         string        `json:"diff_stat,omitempty"`
	StructuredOutput string        `json:"structured_output,omitempty"`
	ChangedFiles     []string      `json:"changed_files,omitempty"`
	LogPath          string        `json:"log_path"`
	Duration         time.Duration `json:"duration"`
	Error            string        `json:"error,omitempty"`
}

// CommandFactory builds the exec.Cmd for a selected CLI + mode + prompt.
// Overridable in tests to plug in deterministic mock CLIs.
type CommandFactory func(ctx context.Context, cli, mode, prompt, workspace string) (*exec.Cmd, error)

// CommandFactoryEx is an extended command builder receiving full request options (e.g. JSONSchema).
type CommandFactoryEx func(ctx context.Context, cli string, req CLITaskRequest, execDir, prompt string) (*exec.Cmd, error)

type activeTask struct {
	state  CLITaskState
	cancel context.CancelFunc
	cmdMu  sync.Mutex
	cmd    *exec.Cmd
}

// LocalCLIPool manages Host-global official Coding CLI execution with OS isolation,
// Git worktree parallel isolation, silent log streaming, and <=800-char Actor callbacks.
type LocalCLIPool struct {
	Quota          *QuotaManager
	Leases         *host.LeaseManager
	Vault          *vault.Vault
	Isolation      IsolationOptions
	BuildCommand   CommandFactory
	BuildCommandEx CommandFactoryEx
	ExtraEnv       func() map[string]string
	OnLogChunk     func(taskID, botID, chunk string)
	OnComplete     func(cb CLITaskCallback)

	mu    sync.RWMutex
	tasks map[string]*activeTask
	wg    sync.WaitGroup
}

func NewLocalCLIPool(quota *QuotaManager, leases *host.LeaseManager, vlt *vault.Vault, iso IsolationOptions) *LocalCLIPool {
	if quota == nil {
		quota = NewQuotaManager(nil, 4, 15.0)
	}
	if leases == nil {
		leases = host.NewLeaseManager()
	}
	p := &LocalCLIPool{
		Quota:     quota,
		Leases:    leases,
		Vault:     vlt,
		Isolation: iso,
		tasks:     make(map[string]*activeTask),
	}
	if quota.AvailabilityCheck == nil {
		quota.AvailabilityCheck = func(cli string) bool {
			_, err := agy.ResolveAgentBinary(cli)
			return err == nil
		}
	}
	return p
}

// Dispatch validates, creates, and asynchronously launches a black-box CLI task.
// Returns the task ID immediately (non-blocking for Bot chat turns).
func (p *LocalCLIPool) Dispatch(parentCtx context.Context, req CLITaskRequest) (CLITaskState, error) {
	req.TaskPrompt = strings.TrimSpace(req.TaskPrompt)
	if req.TaskPrompt == "" {
		return CLITaskState{}, errors.New("task_prompt 不能为空")
	}
	mode := strings.ToLower(strings.TrimSpace(req.Mode))
	if mode == "" {
		mode = "auto"
	}
	if mode != "plan" && mode != "auto" {
		return CLITaskState{}, fmt.Errorf("mode 必须是 plan 或 auto，收到: %s", mode)
	}
	req.Mode = mode
	if req.BotID == "" {
		req.BotID = "main"
	}
	if req.Priority == 0 {
		req.Priority = PriorityUser
	}
	if req.TimeoutSec <= 0 {
		req.TimeoutSec = 600
	}
	if req.LogsDir == "" {
		req.LogsDir = filepath.Join(req.Workspace, ".logs")
	}
	if err := os.MkdirAll(req.Workspace, 0o755); err != nil {
		return CLITaskState{}, err
	}
	if err := os.MkdirAll(req.LogsDir, 0o700); err != nil {
		return CLITaskState{}, err
	}

	selectedCLI, err := p.Quota.SelectCLIAllowed(req.CLIPreference, req.FallbackChain, req.AllowedCLIs)
	if err != nil {
		return CLITaskState{}, err
	}

	var rb [6]byte
	_, _ = rand.Read(rb[:])
	taskID := "cli_" + hex.EncodeToString(rb[:])
	logPath := filepath.Join(req.LogsDir, taskID+".log")

	ctx, cancel := context.WithTimeout(parentCtx, time.Duration(req.TimeoutSec)*time.Second)
	st := CLITaskState{
		ID:           taskID,
		BotID:        req.BotID,
		CLI:          selectedCLI,
		Mode:         req.Mode,
		Model:        strings.TrimSpace(req.Model),
		Effort:       strings.TrimSpace(req.Effort),
		Role:         strings.TrimSpace(req.Role),
		Status:       "queued",
		LogPath:      logPath,
		PromptBrief:  truncateText(req.TaskPrompt, 120),
		Workspace:    req.Workspace,
		TargetTaskID: strings.TrimSpace(req.TargetTaskID),
		StartedAt:    time.Now(),
	}
	at := &activeTask{state: st, cancel: cancel}

	p.mu.Lock()
	p.tasks[taskID] = at
	p.mu.Unlock()

	p.wg.Add(1)
	go p.runTask(ctx, at, req)
	return st, nil
}

// Cancel forcefully terminates a queued or running CLI task and its entire process tree.
func (p *LocalCLIPool) Cancel(taskID string) error {
	p.mu.RLock()
	at, ok := p.tasks[taskID]
	p.mu.RUnlock()
	if !ok {
		return fmt.Errorf("未找到 CLI 任务: %s", taskID)
	}
	at.cancel()
	at.cmdMu.Lock()
	cmd := at.cmd
	at.cmdMu.Unlock()
	killProcessTree(cmd)
	return nil
}

// Close cancels all running CLI tasks and waits for clean teardown.
func (p *LocalCLIPool) Close() {
	p.mu.RLock()
	for _, at := range p.tasks {
		at.cancel()
		at.cmdMu.Lock()
		killProcessTree(at.cmd)
		at.cmdMu.Unlock()
	}
	p.mu.RUnlock()
	p.wg.Wait()
}

// Get returns a snapshot of a task's state.
func (p *LocalCLIPool) Get(taskID string) (CLITaskState, bool) {
	p.mu.RLock()
	defer p.mu.RUnlock()
	at, ok := p.tasks[taskID]
	if !ok {
		return CLITaskState{}, false
	}
	return at.state, true
}

// List returns recent CLI tasks (optionally filtered by botID).
func (p *LocalCLIPool) List(botID string) []CLITaskState {
	p.mu.RLock()
	defer p.mu.RUnlock()
	var out []CLITaskState
	for _, at := range p.tasks {
		if botID != "" && at.state.BotID != botID {
			continue
		}
		out = append(out, at.state)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].StartedAt.After(out[j].StartedAt) })
	return out
}

// ReadLog returns log content starting at byte offset for client Log Drawer pagination.
func (p *LocalCLIPool) ReadLog(taskID string, offset int64) (string, int64, error) {
	st, ok := p.Get(taskID)
	if !ok {
		return "", 0, fmt.Errorf("未找到 CLI 任务: %s", taskID)
	}
	f, err := os.Open(st.LogPath)
	if err != nil {
		return "", 0, err
	}
	defer f.Close()
	if offset > 0 {
		if _, err := f.Seek(offset, io.SeekStart); err != nil {
			return "", offset, err
		}
	}
	data, err := io.ReadAll(io.LimitReader(f, 256<<10))
	if err != nil {
		return "", offset, err
	}
	return string(data), offset + int64(len(data)), nil
}

func (p *LocalCLIPool) runTask(ctx context.Context, at *activeTask, req CLITaskRequest) {
	defer p.wg.Done()
	defer at.cancel()

	start := time.Now()
	finish := func(status string, exitCode int, summary, diffStat, structuredOut string, changed []string, runErr error) {
		summary = strings.TrimSpace(summary)
		if p.Vault != nil {
			summary = p.Vault.Scrub(summary)
			structuredOut = p.Vault.Scrub(structuredOut)
		}
		summary = tailRunes(summary, MaxCallbackSummaryChars)
		errMsg := ""
		if runErr != nil {
			errMsg = runErr.Error()
			if p.Vault != nil {
				errMsg = p.Vault.Scrub(errMsg)
			}
		}
		p.mu.Lock()
		at.state.Status = status
		at.state.ExitCode = exitCode
		at.state.Summary = summary
		at.state.DiffStat = diffStat
		at.state.StructuredOutput = structuredOut
		at.state.ChangedFiles = changed
		at.state.Error = errMsg
		at.state.FinishedAt = time.Now()
		cb := CLITaskCallback{
			TaskID:           at.state.ID,
			BotID:            at.state.BotID,
			CLI:              at.state.CLI,
			Mode:             at.state.Mode,
			Role:             at.state.Role,
			Status:           status,
			Summary:          summary,
			Branch:           at.state.Branch,
			BaseBranch:       at.state.BaseBranch,
			WorktreePath:     at.state.WorktreePath,
			DiffStat:         diffStat,
			StructuredOutput: structuredOut,
			ChangedFiles:     changed,
			LogPath:          at.state.LogPath,
			Duration:         time.Since(start),
			Error:            errMsg,
		}
		p.mu.Unlock()
		if p.OnComplete != nil {
			p.OnComplete(cb)
		}
	}

	// 1. Optional Git Worktree isolation for true parallel multi-agent editing on the same repo.
	execDir := req.Workspace
	var wt WorktreeInfo
	usingWorktree := false
	if req.Mode == "auto" && req.UseWorktree && IsGitRepo(req.Workspace) {
		metaLease, err := p.Leases.Acquire(ctx, host.GitWorktreeMetaResource(req.Workspace), at.state.ID, 60*time.Second)
		if err != nil {
			finish("cancelled", -1, "", "", "", nil, fmt.Errorf("等待 Git Worktree 创建锁失败: %w", err))
			return
		}
		wt, err = CreateWorktree(ctx, req.Workspace, at.state.ID, at.state.CLI, req.Role, req.BranchHint, req.BaseRef)
		metaLease.Release()
		if err != nil {
			finish("failed", 1, "", "", "", nil, fmt.Errorf("创建 Git Worktree 失败: %w", err))
			return
		}
		usingWorktree = true
		execDir = wt.Path
		p.mu.Lock()
		at.state.RepoRoot = wt.RepoRoot
		at.state.WorktreePath = wt.Path
		at.state.Branch = wt.Branch
		at.state.BaseBranch = wt.BaseBranch
		p.mu.Unlock()
	}

	// 2. Acquire fine-grained write lease: per-worktree when isolated (allows parallel agents!),
	// or per-bot workspace_write:<bot> when editing directly in the shared workspace.
	var lease *host.Lease
	if req.Mode == "auto" {
		var err error
		leaseTTL := time.Duration(req.TimeoutSec+60) * time.Second
		resource := host.WorkspaceWriteResource(req.BotID)
		if usingWorktree {
			resource = host.WorktreeWriteResource(wt.Path)
		}
		lease, err = p.Leases.Acquire(ctx, resource, at.state.ID, leaseTTL)
		if err != nil {
			finish("cancelled", -1, "", "", "", nil, fmt.Errorf("等待工作区写入锁失败: %w", err))
			return
		}
		defer lease.Release()
	}

	// 3. Acquire priority slot on selected CLI (with one automatic failover retry on mid-run rate limit)
	tried := map[string]bool{}
	var lastErr error
	var lastSummary string
	var lastDiffStat string
	var lastStructured string
	var changed []string

	for attempt := 0; attempt < 2; attempt++ {
		cli := at.state.CLI
		if attempt > 0 {
			nextCLI, err := p.Quota.SelectCLIAllowed("", req.FallbackChain, req.AllowedCLIs)
			if err != nil || tried[nextCLI] {
				break
			}
			cli = nextCLI
			p.mu.Lock()
			at.state.CLI = cli
			p.mu.Unlock()
		}
		tried[cli] = true

		releaseSlot, err := p.Quota.AcquireSlot(ctx, cli, req.Priority)
		if err != nil {
			finish("cancelled", -1, "", "", "", nil, err)
			return
		}
		p.Quota.RecordDispatch(cli)
		p.mu.Lock()
		at.state.Status = "running"
		p.mu.Unlock()

		beforeSnap := snapshotWorkspace(execDir)
		exitCode, tailText, fullOut, rateLimited, runErr := p.executeOnce(ctx, at, cli, req, execDir)
		releaseSlot()
		changed = diffWorkspace(beforeSnap, snapshotWorkspace(execDir))
		lastSummary = tailText
		lastErr = runErr

		if req.JSONSchema != "" {
			lastStructured = extractJSONPayload(fullOut)
		}
		if usingWorktree && ctx.Err() == nil && runErr == nil && exitCode == 0 {
			if wtFiles, wtStat, commitErr := CommitAndDiffWorktree(context.Background(), wt, at.state.ID, cli, req.Role); commitErr == nil {
				if len(wtFiles) > 0 {
					changed = wtFiles
				}
				lastDiffStat = wtStat
			}
		}

		if ctx.Err() != nil {
			finish("cancelled", exitCode, tailText, lastDiffStat, lastStructured, changed, ctx.Err())
			return
		}
		if runErr == nil && exitCode == 0 {
			finish("completed", 0, tailText, lastDiffStat, lastStructured, changed, nil)
			return
		}
		if rateLimited {
			// Mid-run 429 / rate limit: QuotaManager already placed cli in COOLDOWN; retry on fallback CLI
			continue
		}
		finish("failed", exitCode, tailText, lastDiffStat, lastStructured, changed, runErr)
		return
	}

	finish("failed", 1, lastSummary, lastDiffStat, lastStructured, changed, lastErr)
}

// InspectDiff returns the git diff stat and bounded patch of a worktree CLI task.
func (p *LocalCLIPool) InspectDiff(ctx context.Context, taskID string, maxBytes int) (DiffReport, error) {
	st, ok := p.Get(taskID)
	if !ok {
		return DiffReport{}, fmt.Errorf("未找到 CLI 任务: %s", taskID)
	}
	return InspectWorktreeDiff(ctx, st.RepoRoot, st.ID, st.BaseBranch, st.Branch, maxBytes)
}

// MergeTask safely merges a completed worktree CLI task branch back into the repository's main working tree.
func (p *LocalCLIPool) MergeTask(ctx context.Context, taskID string, cleanup bool) (MergeResult, error) {
	st, ok := p.Get(taskID)
	if !ok {
		return MergeResult{}, fmt.Errorf("未找到 CLI 任务: %s", taskID)
	}
	if st.Status == "running" || st.Status == "queued" {
		return MergeResult{}, fmt.Errorf("任务 %s 仍在运行中，请等待完成后再合并", taskID)
	}
	if st.Branch == "" || st.RepoRoot == "" {
		return MergeResult{}, fmt.Errorf("任务 %s 未使用 Git Worktree 分支，无需合并", taskID)
	}
	lease, err := p.Leases.Acquire(ctx, host.WorkspaceMergeResource(st.BotID), "merge_"+taskID, 60*time.Second)
	if err != nil {
		return MergeResult{}, fmt.Errorf("等待分支合并锁失败: %w", err)
	}
	defer lease.Release()

	res, err := MergeWorktree(ctx, st.RepoRoot, st.WorktreePath, st.BaseBranch, st.Branch, st.ID, cleanup)
	if err != nil {
		return res, err
	}
	if res.Merged {
		p.mu.Lock()
		if at, exists := p.tasks[taskID]; exists {
			at.state.Merged = true
			if res.CleanedUp {
				at.state.CleanedUp = true
			}
		}
		p.mu.Unlock()
	}
	return res, nil
}

// CleanupWorktree removes a task's temporary Git worktree directory and branch.
func (p *LocalCLIPool) CleanupWorktree(ctx context.Context, taskID string) error {
	st, ok := p.Get(taskID)
	if !ok {
		return fmt.Errorf("未找到 CLI 任务: %s", taskID)
	}
	if st.Status == "running" || st.Status == "queued" {
		return fmt.Errorf("任务 %s 仍在运行中，请先中止再清理", taskID)
	}
	if st.RepoRoot == "" {
		return errors.New("该任务未使用 Git Worktree")
	}
	lease, err := p.Leases.Acquire(ctx, host.GitWorktreeMetaResource(st.RepoRoot), "clean_"+taskID, 60*time.Second)
	if err != nil {
		return err
	}
	defer lease.Release()

	if err := CleanupWorktree(ctx, st.RepoRoot, st.WorktreePath, st.Branch); err != nil {
		return err
	}
	p.mu.Lock()
	if at, exists := p.tasks[taskID]; exists {
		at.state.CleanedUp = true
	}
	p.mu.Unlock()
	return nil
}

func (p *LocalCLIPool) executeOnce(ctx context.Context, at *activeTask, cli string, req CLITaskRequest, execDir string) (int, string, string, bool, error) {
	augmentedPrompt := buildAugmentedPrompt(req)
	var (
		cmd *exec.Cmd
		err error
	)
	switch {
	case p.BuildCommandEx != nil:
		cmd, err = p.BuildCommandEx(ctx, cli, req, execDir, augmentedPrompt)
	case p.BuildCommand != nil:
		cmd, err = p.BuildCommand(ctx, cli, req.Mode, augmentedPrompt, execDir)
	default:
		cmd, err = defaultCLICommandEx(ctx, cli, req, execDir, augmentedPrompt)
	}
	if err != nil {
		return 1, "", "", false, err
	}
	cmd.Dir = execDir
	cmd.Env = p.buildWorkerEnv(at.state.ID, req)
	procutil.HideWindow(cmd)

	iso := p.Isolation
	iso.WorkspaceDir = req.Workspace
	if err := applyIsolation(cmd, iso); err != nil {
		return 126, "", "", false, err
	}

	logFile, err := os.OpenFile(at.state.LogPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return 1, "", "", false, err
	}
	defer logFile.Close()
	_, _ = fmt.Fprintf(logFile, "=== Frog Bot V2 CLI Task %s | cli=%s | mode=%s | role=%s | dir=%s | started=%s ===\n",
		at.state.ID, cli, req.Mode, req.Role, execDir, time.Now().Format(time.RFC3339))

	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		return 1, "", "", false, err
	}
	stderrPipe, err := cmd.StderrPipe()
	if err != nil {
		return 1, "", "", false, err
	}

	at.cmdMu.Lock()
	if ctx.Err() != nil {
		at.cmdMu.Unlock()
		return 1, "", "", false, ctx.Err()
	}
	if err := cmd.Start(); err != nil {
		at.cmdMu.Unlock()
		return 1, "", "", false, fmt.Errorf("启动 %s 失败: %w", cli, err)
	}
	at.cmd = cmd
	at.cmdMu.Unlock()

	var (
		outMu       sync.Mutex
		tailLines   []string
		stdoutBuf   strings.Builder
		rateLimited bool
	)
	const maxStructuredCapture = 64 << 10
	consume := func(r io.Reader, isStdout bool) {
		sc := bufio.NewScanner(r)
		sc.Buffer(make([]byte, 32*1024), 1024*1024)
		for sc.Scan() {
			line := sc.Text()
			if p.Quota.SniffLine(cli, line) {
				outMu.Lock()
				rateLimited = true
				outMu.Unlock()
			}
			cleanLine := line
			if p.Vault != nil {
				cleanLine = p.Vault.Scrub(cleanLine)
			}
			outMu.Lock()
			_, _ = logFile.WriteString(cleanLine + "\n")
			if isStdout && req.JSONSchema != "" && stdoutBuf.Len() < maxStructuredCapture {
				stdoutBuf.WriteString(cleanLine)
				stdoutBuf.WriteByte('\n')
			}
			tailLines = append(tailLines, cleanLine)
			if len(tailLines) > 40 {
				tailLines = tailLines[len(tailLines)-40:]
			}
			outMu.Unlock()
			if p.OnLogChunk != nil {
				p.OnLogChunk(at.state.ID, req.BotID, cleanLine+"\n")
			}
		}
	}

	var pipeWG sync.WaitGroup
	pipeWG.Add(2)
	go func() { defer pipeWG.Done(); consume(stdoutPipe, true) }()
	go func() { defer pipeWG.Done(); consume(stderrPipe, false) }()
	pipeWG.Wait()

	waitErr := cmd.Wait()
	at.cmdMu.Lock()
	at.cmd = nil
	at.cmdMu.Unlock()

	exitCode := 0
	if waitErr != nil {
		var ee *exec.ExitError
		if errors.As(waitErr, &ee) {
			exitCode = ee.ExitCode()
		} else {
			exitCode = 1
		}
	}
	outMu.Lock()
	summary := strings.Join(tailLines, "\n")
	fullOut := stdoutBuf.String()
	rl := rateLimited
	outMu.Unlock()
	return exitCode, summary, fullOut, rl, waitErr
}

func buildAugmentedPrompt(req CLITaskRequest) string {
	var sb strings.Builder
	sb.WriteString("[Frog Bot 环境提示] 你的工作区被隔离在当前目录。若脚本需要测试包含密钥句柄 {{secret://name}} 的命令，请通过 `frog-exec <命令> [参数]` 调用宿主受控执行桥完成自测，切勿尝试读取宿主目录或打印密钥明文。")
	if req.JSONSchema == "" {
		sb.WriteString("完成后请用 ≤500 字总结变更与验证结果。")
	}
	sb.WriteString("\n\n")
	if req.Role != "" {
		fmt.Fprintf(&sb, "[协作角色: %s]\n\n", req.Role)
	}
	if req.Mode == "plan" {
		sb.WriteString("[模式: PLAN 只读规划/审核] 仅分析代码或审查差异，不要直接修改文件。\n\n")
	}
	sb.WriteString(req.TaskPrompt)
	return sb.String()
}

func (p *LocalCLIPool) buildWorkerEnv(taskID string, req CLITaskRequest) []string {
	drop := map[string]bool{
		"FROGBOT_MASTER_KEY": true,
		"FROGBOT_API_KEY":    true,
		"FROGBOT_PASSWORD":   true,
	}
	out := make([]string, 0, 34)
	for _, kv := range os.Environ() {
		k, _, ok := strings.Cut(kv, "=")
		if !ok || drop[k] {
			continue
		}
		out = append(out, kv)
	}
	if req.ExecSocketPath != "" {
		out = append(out, "FROG_EXEC_SOCK="+req.ExecSocketPath)
	}
	out = append(out, "FROG_BOT_ID="+req.BotID)
	out = append(out, "FROG_TASK_ID="+taskID)
	out = append(out, "FROG_WORKER_DEPTH=1")
	if req.Tainted {
		out = append(out, "FROG_TAINTED=1")
	}
	if p.ExtraEnv != nil {
		existing := map[string]bool{}
		for _, kv := range out {
			if k, _, ok := strings.Cut(kv, "="); ok {
				existing[k] = true
			}
		}
		for k, v := range p.ExtraEnv() {
			if k != "" && v != "" && !existing[k] {
				out = append(out, k+"="+v)
			}
		}
	}
	return out
}

func defaultCLICommandEx(ctx context.Context, cli string, req CLITaskRequest, workspace, prompt string) (*exec.Cmd, error) {
	exe, err := agy.ResolveAgentBinary(cli)
	if err != nil {
		return nil, err
	}
	return buildCLICommandArgs(ctx, exe, cli, req.Mode, req.Model, req.Effort, req.JSONSchema, prompt), nil
}

// buildCLICommandArgs constructs the exact headless argv for each supported specialist Agent CLI.
func buildCLICommandArgs(ctx context.Context, exe, cli, mode, model, effort, jsonSchema, prompt string) *exec.Cmd {
	schema := strings.TrimSpace(jsonSchema)
	model = strings.TrimSpace(model)
	if strings.EqualFold(model, "default") {
		model = ""
	}
	effort = strings.ToLower(strings.TrimSpace(effort))
	if effort == "default" {
		effort = ""
	}
	switch strings.ToLower(strings.TrimSpace(cli)) {
	case "claude":
		args := []string{"-p", "--output-format", "text"}
		if mode == "plan" {
			args = append(args, "--permission-mode", "plan")
		} else {
			args = append(args, "--dangerously-skip-permissions")
		}
		if model != "" {
			args = append(args, "--model", model)
		}
		if effort != "" {
			args = append(args, "--effort", effort)
		}
		if schema != "" {
			args = append(args, "--json-schema", schema)
		}
		args = append(args, prompt)
		return exec.CommandContext(ctx, exe, args...)
	case "codex":
		args := []string{"exec"}
		if mode == "plan" {
			args = append(args, "--sandbox", "read-only")
		} else {
			args = append(args, "--full-auto")
		}
		if model != "" {
			args = append(args, "-m", model)
		}
		if effort != "" {
			args = append(args, "-c", "model_reasoning_effort="+effort)
		}
		args = append(args, prompt)
		return exec.CommandContext(ctx, exe, args...)
	case "agy", "antigravity":
		args := []string{"-p", prompt, "--output-format", "text"}
		if mode == "plan" {
			args = append(args, "--mode", "plan")
		} else {
			args = append(args, "--mode", "auto", "--dangerously-skip-permissions")
		}
		if model != "" {
			args = append(args, "--model", model)
		}
		if effort != "" {
			args = append(args, "--effort", effort)
		}
		if schema != "" {
			args = append(args, "--json-schema", schema)
		}
		return exec.CommandContext(ctx, exe, args...)
	case "grok":
		args := []string{"-p", prompt}
		if mode == "plan" {
			args = append(args, "--permission-mode", "plan")
		} else {
			args = append(args, "--permission-mode", "bypassPermissions")
		}
		if model != "" {
			args = append(args, "--model", model)
		}
		if effort != "" {
			args = append(args, "--reasoning-effort", effort)
		}
		if schema != "" {
			args = append(args, "--json-schema", schema)
		} else {
			args = append(args, "--output-format", "plain")
		}
		return exec.CommandContext(ctx, exe, args...)
	case "gemini":
		args := []string{"-p", prompt}
		if mode == "auto" {
			args = append(args, "--yolo")
		}
		if model != "" {
			args = append(args, "--model", model)
		}
		return exec.CommandContext(ctx, exe, args...)
	case "pi":
		args := []string{"-p"}
		if mode == "plan" {
			args = append(args, "--tools", "read,grep,find,ls")
		}
		if model != "" {
			args = append(args, "--model", model)
		}
		if effort != "" {
			args = append(args, "--thinking", effort)
		}
		args = append(args, prompt)
		return exec.CommandContext(ctx, exe, args...)
	default:
		return exec.CommandContext(ctx, exe, "-p", prompt)
	}
}

func extractJSONPayload(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if json.Valid([]byte(raw)) {
		return raw
	}
	// Try extracting the last valid JSON object/array from mixed CLI output.
	for i := len(raw) - 1; i >= 0; i-- {
		if raw[i] != '}' && raw[i] != ']' {
			continue
		}
		openChar := byte('{')
		if raw[i] == ']' {
			openChar = '['
		}
		for j := 0; j < i; j++ {
			if raw[j] == openChar {
				cand := strings.TrimSpace(raw[j : i+1])
				if json.Valid([]byte(cand)) {
					return cand
				}
			}
		}
		break
	}
	return ""
}

func snapshotWorkspace(root string) map[string]time.Time {
	snap := map[string]time.Time{}
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() {
			name := d.Name()
			if name == ".git" || name == "node_modules" || name == ".logs" || name == worktreesDirName {
				return filepath.SkipDir
			}
			return nil
		}
		if info, err := d.Info(); err == nil {
			if rel, err := filepath.Rel(root, path); err == nil {
				snap[rel] = info.ModTime()
			}
		}
		return nil
	})
	return snap
}

func diffWorkspace(before, after map[string]time.Time) []string {
	var changed []string
	for rel, mt := range after {
		if prev, ok := before[rel]; !ok || !prev.Equal(mt) {
			changed = append(changed, rel)
		}
	}
	sort.Strings(changed)
	if len(changed) > 30 {
		changed = changed[:30]
	}
	return changed
}

func tailRunes(s string, maxRunes int) string {
	if utf8.RuneCountInString(s) <= maxRunes {
		return s
	}
	r := []rune(s)
	return "…" + string(r[len(r)-maxRunes+1:])
}
