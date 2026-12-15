package bot

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"frogbot/internal/agy"
)

const cliBrainMaxTurns = 40

const cliBrainRoleDirective = `
【CLI 大脑工作模式铁律】
1. 你当前以「纯大脑（聊天与编排层）」运行：绝不亲自修改项目文件或执行终端命令（本地写执行能力已被物理禁用）。
2. 所有记忆管理、方向便利贴（FOCUS.md）、专属资料库按需查阅与写入（frog_kb_list / frog_kb_search / frog_kb_read / frog_kb_write / frog_kb_delete）、多 Agent 并行派单、diff 查看、分支合并、定时任务、卡片询问与跨服协作，都必须通过 frog-bot 提供的 frog_* MCP 工具完成。
3. 需要写代码、改前端、写后端、写文档或做审核时，使用 frog_dispatch_cli_task 派发给专职 CLI（claude/codex/agy/grok/pi），并行改同一仓库请传 worktree=true，完成后可用 frog_inspect_cli_diff / frog_merge_cli_task 或派 grok(mode=plan, target_task_id=...) 只读审核。
4. 保持即时聊天的简洁风格，结论先行。`

// cliBrainDriver abstracts a persistent pure-brain CLI session (agy ACP, claude stream-json, or test mock).
type cliBrainDriver interface {
	RunTurn(ctx context.Context, prompt string, onDelta func(kind, text string)) error
	Alive() bool
	Close()
}

type cliBrainConfig struct {
	CLI          string
	Model        string
	Effort       string
	BrainDir     string
	SystemPrompt string
	MCPURL       string
	MCPToken     string
}

type cliBrainFactory func(ctx context.Context, cfg cliBrainConfig) (cliBrainDriver, error)

// cliBrainManager maintains a Bot's persistent Mode-2 (CLI Brain) session, loopback MCP server,
// and automatic rollover when turn limits are reached or config changes.
type cliBrainManager struct {
	bot     *Bot
	factory cliBrainFactory

	mu      sync.Mutex
	mcp     *botMCPServer
	driver  cliBrainDriver
	cli     string
	model   string
	effort  string
	turns   int
	primed  bool
}

func newCLIBrainManager(b *Bot) *cliBrainManager {
	return &cliBrainManager{
		bot:     b,
		factory: defaultCLIBrainFactory,
	}
}

func defaultCLIBrainFactory(ctx context.Context, cfg cliBrainConfig) (cliBrainDriver, error) {
	selfBin, err := os.Executable()
	if err != nil {
		return nil, fmt.Errorf("定位 frogbot 可执行文件失败: %w", err)
	}
	mcpServers := []agy.BrainMCPServer{
		{
			Name:    "frog-bot",
			Command: selfBin,
			Args:    []string{"mcp-bridge", "--url", cfg.MCPURL, "--token", cfg.MCPToken},
			Env:     []agy.BrainMCPEnvItem{},
		},
	}
	switch strings.ToLower(strings.TrimSpace(cfg.CLI)) {
	case "", "agy", "antigravity":
		return agy.OpenBrainACP(ctx, agy.BrainACPOptions{
			AgentID:      "agy",
			BrainDir:     cfg.BrainDir,
			Model:        cfg.Model,
			Effort:       cfg.Effort,
			SystemPrompt: cfg.SystemPrompt,
			MCPServers:   mcpServers,
			AllowedMCP:   frogMCPToolPrefix,
		})
	case "claude":
		return agy.OpenBrainClaude(ctx, agy.BrainClaudeOptions{
			BrainDir:     cfg.BrainDir,
			Model:        cfg.Model,
			Effort:       cfg.Effort,
			SystemPrompt: cfg.SystemPrompt,
			MCPServers:   mcpServers,
		})
	case "codex":
		return agy.OpenBrainCodex(ctx, agy.BrainCodexOptions{
			BrainDir:     cfg.BrainDir,
			Model:        cfg.Model,
			Effort:       cfg.Effort,
			SystemPrompt: cfg.SystemPrompt,
			MCPServers:   mcpServers,
		})
	case "grok":
		return agy.OpenBrainACP(ctx, agy.BrainACPOptions{
			AgentID:      "grok",
			BrainDir:     cfg.BrainDir,
			Model:        cfg.Model,
			Effort:       cfg.Effort,
			SystemPrompt: cfg.SystemPrompt,
			MCPServers:   mcpServers,
			AllowedMCP:   frogMCPToolPrefix,
		})
	case "pi":
		return agy.OpenBrainPi(ctx, agy.BrainPiOptions{
			BrainDir:     cfg.BrainDir,
			Model:        cfg.Model,
			Effort:       cfg.Effort,
			SystemPrompt: cfg.SystemPrompt,
			MCPServers:   mcpServers,
		})
	default:
		return nil, fmt.Errorf("CLI 大脑模式暂不支持 %q（当前支持 claude / codex / agy / grok / pi）", cfg.CLI)
	}
}

func (m *cliBrainManager) ensureMCP() (*botMCPServer, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.mcp != nil {
		return m.mcp, nil
	}
	srv, err := startBotMCPServer(m.bot)
	if err != nil {
		return nil, fmt.Errorf("启动内置 frog-mcp 桥失败: %w", err)
	}
	m.mcp = srv
	return srv, nil
}

// Reset closes the current persistent CLI Brain session (next turn starts fresh with updated SOUL/MEMORY/CLI).
func (m *cliBrainManager) Reset() {
	if m == nil {
		return
	}
	m.mu.Lock()
	drv := m.driver
	m.driver = nil
	m.turns = 0
	m.primed = false
	m.mu.Unlock()
	if drv != nil {
		drv.Close()
	}
}

// Close shuts down both the CLI session and the loopback MCP server.
func (m *cliBrainManager) Close() {
	if m == nil {
		return
	}
	m.mu.Lock()
	drv := m.driver
	mcp := m.mcp
	m.driver = nil
	m.mcp = nil
	m.turns = 0
	m.primed = false
	m.mu.Unlock()
	if drv != nil {
		drv.Close()
	}
	if mcp != nil {
		mcp.Close()
	}
}

func (m *cliBrainManager) brainDir() string {
	if m.bot.v2 != nil && m.bot.v2.Layout.BrainDir != "" {
		return m.bot.v2.Layout.BrainDir
	}
	return filepath.Join(m.bot.cfg.DataDir, "brain")
}

// RunTurn runs one conversation turn through the persistent pure-brain CLI session.
func (m *cliBrainManager) RunTurn(
	ctx context.Context,
	cliID, model, effort, systemPrompt, historyDigest, brief, turnInput string,
	onDelta func(kind, text string),
	onTool func(name string, args json.RawMessage),
) error {
	cliID = strings.ToLower(strings.TrimSpace(cliID))
	if cliID == "" {
		cliID = "agy"
	}
	model = strings.TrimSpace(model)
	effort = strings.ToLower(strings.TrimSpace(effort))
	if effort == "default" {
		effort = ""
	}

	mcpSrv, err := m.ensureMCP()
	if err != nil {
		return err
	}
	mcpSrv.SetToolHook(onTool)
	defer mcpSrv.SetToolHook(nil)

	brainDir := m.brainDir()
	if err := os.MkdirAll(brainDir, 0o700); err != nil {
		return err
	}

	fullSysPrompt := strings.TrimSpace(systemPrompt) + "\n\n" + strings.TrimSpace(cliBrainRoleDirective)

	m.mu.Lock()
	needNew := m.driver == nil || !m.driver.Alive() || m.cli != cliID || m.model != model || m.effort != effort || m.turns >= cliBrainMaxTurns
	oldDrv := m.driver
	if needNew {
		m.driver = nil
		m.turns = 0
		m.primed = false
	}
	factory := m.factory
	if factory == nil {
		factory = defaultCLIBrainFactory
	}
	m.mu.Unlock()

	if needNew && oldDrv != nil {
		oldDrv.Close()
	}

	if needNew {
		drv, err := factory(ctx, cliBrainConfig{
			CLI:          cliID,
			Model:        model,
			Effort:       effort,
			BrainDir:     brainDir,
			SystemPrompt: fullSysPrompt,
			MCPURL:       mcpSrv.URL(),
			MCPToken:     mcpSrv.Token(),
		})
		if err != nil {
			return err
		}
		m.mu.Lock()
		m.driver = drv
		m.cli = cliID
		m.model = model
		m.effort = effort
		m.turns = 0
		m.primed = false
		m.mu.Unlock()
	}

	m.mu.Lock()
	drv := m.driver
	primed := m.primed
	m.mu.Unlock()
	if drv == nil {
		return errors.New("CLI 大脑驱动不可用")
	}

	// Build turn payload: on turn 1 of a fresh session, include concise soul/history grounding
	// (so even ACP agents ignoring _meta.systemPrompt stay 100% grounded in SOUL/MEMORY/recent context).
	var sb strings.Builder
	if !primed {
		if cliID != "claude" && cliID != "pi" {
			// Claude/Pi receive exact --system-prompt; ACP/Codex servers may append rather than replace,
			// so reinforce core identity & tools cleanly on the opening turn.
			sb.WriteString("[系统上下文初始化 — 请记住你的身份、记忆与工具铁律]\n")
			sb.WriteString(fullSysPrompt)
			sb.WriteString("\n\n")
		}
		if strings.TrimSpace(historyDigest) != "" {
			sb.WriteString("[最近对话摘要（用于衔接上下文）]\n")
			sb.WriteString(historyDigest)
			sb.WriteString("\n\n")
		}
	}
	if strings.TrimSpace(brief) != "" {
		sb.WriteString(brief)
		sb.WriteString("\n\n")
	}
	sb.WriteString("[本轮消息]\n")
	sb.WriteString(turnInput)

	err = drv.RunTurn(ctx, sb.String(), onDelta)
	if err != nil {
		if !drv.Alive() {
			m.Reset()
		}
		return err
	}

	m.mu.Lock()
	m.primed = true
	m.turns++
	m.mu.Unlock()
	return nil
}
