package bot

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"strings"

	"frogbot/internal/clipool"
	"frogbot/internal/memory"
	"frogbot/internal/onefrog"
	"frogbot/internal/security"
)

// v2Tools exposes all Frog Bot V2 capabilities to the Bot chat layer:
//   - memory_manage (entry-ID atomic USER.md / MEMORY.md with taint review)
//   - session_search (SQLite FTS5 trigram native Chinese history search)
//   - read_file_lines (workspace-jailed pointer file reader)
//   - skill_save / skill_load (evolvable SKILL.md library)
//   - dispatch_cli_task / cancel_cli_task (isolated Coding CLI Auto/Plan pool)
//   - list_peers_status / send_peer_message (FrogLink Mesh RAM heartbeats & taint-carrying dispatch)
func (b *Bot) v2Tools() []onefrog.Tool {
	mk := func(name, desc, schema string, fn func(ctx context.Context, raw json.RawMessage) (string, error)) onefrog.Tool {
		return onefrog.PassSecrets{FuncTool: onefrog.FuncTool{
			ToolName:   name,
			Desc:       desc,
			JSONSchema: schema,
			RiskFn:     safe,
			Fn: func(ctx context.Context, _ onefrog.ToolEnv, a json.RawMessage) (string, error) {
				if ctx.Err() != nil {
					return "", ctx.Err()
				}
				out, err := fn(ctx, a)
				if err == nil && b.v2 != nil && b.v2.Hermes != nil && b.v2.Hermes.Pointer != nil &&
					name != "read_file_lines" && name != "skill_load" {
					out, _, _ = b.v2.Hermes.Pointer.Intercept(ctx, out)
				}
				return out, err
			},
		}}
	}

	enforceTaintedAction := func(ctx context.Context, action, summary string) error {
		if b.v2 == nil || b.v2.Taint == nil || !b.v2.Taint.IsTainted() {
			return nil
		}
		hr := b.hostRuntime()
		if hr == nil || hr.SecurityGW == nil {
			return nil
		}
		dec := hr.SecurityGW.Enforce(ctx, security.ReviewInput{
			BotID:         b.ID(),
			Action:        action,
			TriggerSource: "chat:" + b.ID(),
			Summary:       summary,
			Taint:         b.v2.Taint.Snapshot(),
		})
		if dec.Verdict != security.VerdictApprove {
			return fmt.Errorf("安全审查拦截（%s）：%s", dec.By, dec.Reason)
		}
		return nil
	}

	return []onefrog.Tool{
		mk("memory_manage",
			"条目级原子维护有界长期记忆块（USER.md ≤1400字 / MEMORY.md ≤2200字），支持 add|update|remove|list，不破坏当前会话 Prompt Cache。",
			`{"type":"object","properties":{"action":{"type":"string","enum":["add","update","remove","list"]},"target":{"type":"string","enum":["user","memory"]},"entry_id":{"type":"string"},"content":{"type":"string"}},"required":["action","target"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				if b.v2 == nil || b.v2.Hermes == nil {
					return "", errors.New("Hermes 记忆模块未初始化")
				}
				v, err := readArgs[struct {
					Action  string `json:"action"`
					Target  string `json:"target"`
					EntryID string `json:"entry_id"`
					Content string `json:"content"`
				}](raw)
				if err != nil {
					return "", err
				}
				if strings.ToLower(v.Action) == "list" {
					bs := b.v2.Hermes.MemoryBlock
					if strings.ToLower(v.Target) == "user" {
						bs = b.v2.Hermes.UserBlock
					}
					entries, usage, err := bs.List()
					if err != nil {
						return "", err
					}
					return encodePrettyJSON(map[string]any{"usage": usage, "entries": entries}), nil
				}
				if err := enforceTaintedAction(ctx, "memory_manage", fmt.Sprintf("%s %s %s: %s", v.Action, v.Target, v.EntryID, v.Content)); err != nil {
					return "", err
				}
				res, err := b.v2.Hermes.ManageMemory(v.Action, v.Target, v.EntryID, v.Content)
				if err != nil {
					return "", err
				}
				return encodePrettyJSON(res), nil
			}),

		mk("focus_manage",
			"维护本 Bot 的长期目标与规划清单（上限 600 字），支持 read|set|clear。Bot 与用户均可随时更新，下一轮对话立即生效。",
			`{"type":"object","properties":{"action":{"type":"string","enum":["read","set","clear"]},"content":{"type":"string"}},"required":["action"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				if b.v2 == nil || b.v2.Hermes == nil || b.v2.Hermes.FocusBlock == nil {
					return "", errors.New("目标与规划模块未初始化")
				}
				v, err := readArgs[struct {
					Action  string `json:"action"`
					Content string `json:"content"`
				}](raw)
				if err != nil {
					return "", err
				}
				act := strings.ToLower(strings.TrimSpace(v.Action))
				if act != "" && act != "read" && act != "get" {
					if err := enforceTaintedAction(ctx, "focus_manage", fmt.Sprintf("%s 目标与规划: %s", act, v.Content)); err != nil {
						return "", err
					}
				}
				res, err := b.v2.Hermes.FocusBlock.Manage(v.Action, v.Content)
				if err != nil {
					return "", err
				}
				return encodePrettyJSON(res), nil
			}),

		mk("session_search",
			"基于 SQLite FTS5 (trigram) 对归档的历史对话做中文子串全文检索。",
			`{"type":"object","properties":{"query":{"type":"string"},"limit":{"type":"integer"}},"required":["query"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				if b.v2 == nil || b.v2.Hermes == nil || b.v2.Hermes.History == nil {
					return b.searchHistory("", 5), nil
				}
				v, err := readArgs[struct {
					Query string `json:"query"`
					Limit int    `json:"limit"`
				}](raw)
				if err != nil {
					return "", err
				}
				results, err := b.v2.Hermes.History.Search(ctx, v.Query, v.Limit)
				if err != nil {
					return "", err
				}
				if len(results) == 0 {
					return "未在归档历史中检索到相关记录。", nil
				}
				return encodePrettyJSON(results), nil
			}),

		mk("read_file_lines",
			"按起止行号（1-indexed）局部查看工作区文件或指针化落盘的 tmp_*.txt 文件。",
			`{"type":"object","properties":{"path":{"type":"string"},"start":{"type":"integer"},"end":{"type":"integer"}},"required":["path"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					Path  string `json:"path"`
					Start int    `json:"start"`
					End   int    `json:"end"`
				}](raw)
				if err != nil {
					return "", err
				}
				out, err := memory.ReadFileLines(b.cfg.Workspace, v.Path, v.Start, v.End)
				if err != nil {
					return "", err
				}
				return b.vault.Scrub(out), nil
			}),

		mk("skill_save",
			"将跑通的工作流或打卡脚本固化沉淀为 skills/<name>/SKILL.md，上下文平时仅保留一行索引。",
			`{"type":"object","properties":{"name":{"type":"string"},"description":{"type":"string"},"steps_markdown":{"type":"string"}},"required":["name","description","steps_markdown"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				if b.v2 == nil || b.v2.Hermes == nil || b.v2.Hermes.Skills == nil {
					return "", errors.New("技能库未初始化")
				}
				v, err := readArgs[struct {
					Name          string `json:"name"`
					Description   string `json:"description"`
					StepsMarkdown string `json:"steps_markdown"`
				}](raw)
				if err != nil {
					return "", err
				}
				if err := enforceTaintedAction(ctx, "skill_save", fmt.Sprintf("保存技能 %s: %s", v.Name, v.Description)); err != nil {
					return "", err
				}
				sk, err := b.v2.Hermes.Skills.Save(v.Name, v.Description, v.StepsMarkdown)
				if err != nil {
					return "", err
				}
				return fmt.Sprintf("技能 %s 已保存至 skills/%s/SKILL.md（描述：%s）。", sk.Name, sk.Name, sk.Description), nil
			}),

		mk("skill_load",
			"按需展开指定技能 skills/<name>/SKILL.md 的完整执行步骤。",
			`{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				if b.v2 == nil || b.v2.Hermes == nil || b.v2.Hermes.Skills == nil {
					return "", errors.New("技能库未初始化")
				}
				v, err := readArgs[struct {
					Name string `json:"name"`
				}](raw)
				if err != nil {
					return "", err
				}
				sk, err := b.v2.Hermes.Skills.Load(v.Name)
				if err != nil {
					return "", err
				}
				return fmt.Sprintf("# 技能 %s\n简介：%s\n\n%s", sk.Name, sk.Description, sk.StepsMarkdown), nil
			}),

		mk("dispatch_cli_task",
			"异步派单给当前 Bot 已启用的本机外部 Agent（如 agy/claude/codex/grok/gemini/pi）执行开发、文档或审核任务。支持 worktree=true 在独立 Git 分支并行写入互不冲突；审核任务可设 mode=plan + target_task_id 自动附带目标分支 diff，并可选 json_schema 要求结构化结论。立即返回 task_id，完成后回调摘要。",
			`{"type":"object","properties":{"mode":{"type":"string","enum":["plan","auto"]},"cli_preference":{"type":"string","description":"指定执行器（必须在本 Bot 已启用的 Agent 列表中）"},"model":{"type":"string","description":"可选覆盖模型 ID，留空则沿用该 Agent 配置的模型"},"effort":{"type":"string","description":"可选覆盖思考力度（low|medium|high|xhigh|max），留空则沿用该 Agent 配置"},"role":{"type":"string","description":"协作角色标签，如 frontend|backend|docs|review"},"worktree":{"type":"boolean","description":"在 Git 仓库中启用独立 worktree 分支隔离，允许多个 Agent 同时写同一仓库（并行改代码时建议 true）"},"branch":{"type":"string","description":"可选自定义分支名后缀"},"target_task_id":{"type":"string","description":"审核类任务可填目标任务 ID，自动附带该任务分支的 git diff"},"json_schema":{"type":"string","description":"可选 JSON Schema 字符串，强制审核/结构化任务输出规范 JSON"},"task_prompt":{"type":"string"},"timeout":{"type":"integer"}},"required":["task_prompt"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, err := readArgs[struct {
					Mode          string `json:"mode"`
					CLIPreference string `json:"cli_preference"`
					Model         string `json:"model"`
					Effort        string `json:"effort"`
					Role          string `json:"role"`
					Worktree      bool   `json:"worktree"`
					Branch        string `json:"branch"`
					TargetTaskID  string `json:"target_task_id"`
					JSONSchema    string `json:"json_schema"`
					TaskPrompt    string `json:"task_prompt"`
					Timeout       int    `json:"timeout"`
				}](raw)
				if err != nil {
					return "", err
				}
				mode, model, effort, allowed, err := b.resolveCLIDispatchOptions(v.CLIPreference, v.Mode, v.Model, v.Effort)
				if err != nil {
					return "", err
				}
				prompt := strings.TrimSpace(v.TaskPrompt)
				if v.TargetTaskID != "" {
					if diffRep, derr := hr.CLIPool.InspectDiff(ctx, v.TargetTaskID, 20<<10); derr == nil {
						prompt = fmt.Sprintf("%s\n\n=== 目标任务 %s 代码差异（%s -> %s） ===\n变更文件：%s\n\n%s\n\n```diff\n%s\n```",
							prompt, diffRep.TaskID, diffRep.BaseBranch, diffRep.Branch, strings.Join(diffRep.Files, ", "), diffRep.Stat, diffRep.Patch)
					}
				}
				logsDir := filepath.Join(b.cfg.DataDir, "logs")
				if b.v2 != nil {
					logsDir = b.v2.Layout.LogsDir
				}
				sock := ""
				if hr.ExecBridge != nil {
					sock = hr.ExecBridge.SocketPath
				}
				tainted := b.v2 != nil && b.v2.Taint != nil && b.v2.Taint.IsTainted()
				st, err := hr.CLIPool.Dispatch(hr.ctx, clipool.CLITaskRequest{
					BotID:          b.ID(),
					Mode:           mode,
					Role:           v.Role,
					CLIPreference:  v.CLIPreference,
					Model:          model,
					Effort:         effort,
					FallbackChain:  allowed,
					AllowedCLIs:    allowed,
					TaskPrompt:     prompt,
					Workspace:      b.cfg.Workspace,
					LogsDir:        logsDir,
					TimeoutSec:     v.Timeout,
					Priority:       clipool.PriorityUser,
					ExecSocketPath: sock,
					Tainted:        tainted,
					UseWorktree:    v.Worktree,
					BranchHint:     v.Branch,
					JSONSchema:     v.JSONSchema,
					TargetTaskID:   v.TargetTaskID,
				})
				if err != nil {
					return "", err
				}
				extra := ""
				if v.Worktree {
					extra = "（已开启 Git Worktree 并行分支隔离）"
				}
				if v.Role != "" {
					extra += " [角色: " + v.Role + "]"
				}
				return fmt.Sprintf("已异步派单给 %s（%s 模式）%s，任务 ID：%s。完成后会自动回调摘要与分支信息。", st.CLI, st.Mode, extra, st.ID), nil
			}),

		mk("list_cli_tasks",
			"列出当前 Bot 在 CLI 池中的所有并行 Agent 任务状态（CLI、角色、分支、改动文件、是否已合并）。",
			`{"type":"object","properties":{"limit":{"type":"integer"}}}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, _ := readArgs[struct{ Limit int }](raw)
				list := hr.CLIPool.List(b.ID())
				if v.Limit > 0 && len(list) > v.Limit {
					list = list[:v.Limit]
				}
				if len(list) == 0 {
					return "当前没有 CLI 并行任务记录。", nil
				}
				return encodePrettyJSON(list), nil
			}),

		mk("inspect_cli_diff",
			"查看某个 Git Worktree CLI 任务分支相对主分支的文件列表、变更统计与代码 diff（用于自检或交给 Grok/审核者）。",
			`{"type":"object","properties":{"task_id":{"type":"string"},"max_bytes":{"type":"integer"}},"required":["task_id"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, err := readArgs[struct {
					TaskID   string `json:"task_id"`
					MaxBytes int    `json:"max_bytes"`
				}](raw)
				if err != nil {
					return "", err
				}
				rep, err := hr.CLIPool.InspectDiff(ctx, v.TaskID, v.MaxBytes)
				if err != nil {
					return "", err
				}
				return encodePrettyJSON(rep), nil
			}),

		mk("merge_cli_task",
			"将已完成且通过审核的 Git Worktree 任务分支安全合并回主分支（遇冲突会自动回滚并报告冲突文件，不会破坏主工作区）。",
			`{"type":"object","properties":{"task_id":{"type":"string"},"cleanup":{"type":"boolean","description":"合并成功后是否自动清理该 worktree 和临时分支，默认 true"}},"required":["task_id"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, err := readArgs[struct {
					TaskID  string `json:"task_id"`
					Cleanup *bool  `json:"cleanup"`
				}](raw)
				if err != nil {
					return "", err
				}
				if err := enforceTaintedAction(ctx, "merge_cli_task", "合并分支任务 "+v.TaskID); err != nil {
					return "", err
				}
				cleanup := true
				if v.Cleanup != nil {
					cleanup = *v.Cleanup
				}
				res, err := hr.CLIPool.MergeTask(ctx, v.TaskID, cleanup)
				if err != nil {
					return "", err
				}
				return encodePrettyJSON(res), nil
			}),

		mk("cleanup_cli_worktree",
			"清理某个任务创建的临时 Git Worktree 目录与分支（放弃改动或合并后清理时调用）。",
			`{"type":"object","properties":{"task_id":{"type":"string"}},"required":["task_id"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, err := readArgs[struct {
					TaskID string `json:"task_id"`
				}](raw)
				if err != nil {
					return "", err
				}
				if err := hr.CLIPool.CleanupWorktree(ctx, v.TaskID); err != nil {
					return "", err
				}
				return "已清理任务 " + v.TaskID + " 的 Git Worktree 与临时分支。", nil
			}),

		mk("cancel_cli_task",
			"立即强杀正在排队或运行中的 Coding CLI 子进程并释放工作区锁。",
			`{"type":"object","properties":{"task_id":{"type":"string"}},"required":["task_id"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.CLIPool == nil {
					return "", errors.New("Host LocalCLIPool 未初始化")
				}
				v, err := readArgs[struct {
					TaskID string `json:"task_id"`
				}](raw)
				if err != nil {
					return "", err
				}
				if err := hr.CLIPool.Cancel(v.TaskID); err != nil {
					return "", err
				}
				return "已中止 CLI 任务 " + v.TaskID, nil
			}),

		mk("list_peers_status",
			"按需查询 FrogLink Mesh 中各跨服节点的实时在线状态、隧道延迟与本机 CLI 额度水位（仅存于宿主内存，不破坏 Prompt Cache）。",
			`{"type":"object","properties":{}}`,
			func(_ context.Context, _ json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.Mesh == nil {
					return "当前未启用 FrogLink Mesh。", nil
				}
				return encodePrettyJSON(map[string]any{
					"self_node":   hr.Mesh.Identity.NodeID,
					"self_quotas": hr.Quota.Snapshot(),
					"peers":       hr.Mesh.ListPeersStatus(),
				}), nil
			}),

		mk("send_peer_message",
			"向跨服务器 FrogLink Mesh 上的指定 Bot（格式 bot@node）发送端到端加密派单消息，自动携带当前会话的污点标记跨服传递。",
			`{"type":"object","properties":{"target":{"type":"string"},"intent":{"type":"string"},"payload":{"type":"string"},"need_reply":{"type":"boolean"}},"required":["target","payload"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				hr := b.hostRuntime()
				if hr == nil || hr.Mesh == nil {
					return "", errors.New("FrogLink Mesh 未初始化")
				}
				v, err := readArgs[struct {
					Target    string `json:"target"`
					Intent    string `json:"intent"`
					Payload   string `json:"payload"`
					NeedReply bool   `json:"need_reply"`
				}](raw)
				if err != nil {
					return "", err
				}
				tainted := b.v2 != nil && b.v2.Taint != nil && b.v2.Taint.IsTainted()
				var taintSrcs []string
				if tainted {
					for _, s := range b.v2.Taint.Snapshot().Sources {
						taintSrcs = append(taintSrcs, s.Kind+":"+s.Origin)
					}
					if err := enforceTaintedAction(ctx, "send_peer_message", fmt.Sprintf("向 %s 派单: %s", v.Target, v.Intent)); err != nil {
						return "", err
					}
				}
				pm, err := hr.Mesh.SendPeerMessage(ctx, b.ID(), v.Target, v.Intent, v.Payload, v.NeedReply, tainted, taintSrcs)
				if err != nil {
					return "", err
				}
				return fmt.Sprintf("已通过 FrogLink 端到端加密通道派发至 %s（消息 ID：%s，污点传递：%t）。", pm.ToBot, pm.ID, pm.Tainted), nil
			}),
	}
}

// resolveCLIDispatchOptions enforces the Bot's enabled Agent whitelist (WorkspaceConfig.Agents)
// and automatically inherits each enabled Agent's configured Permission, Model, and Effort.
func (b *Bot) resolveCLIDispatchOptions(cliPref, mode, model, effort string) (string, string, string, []string, error) {
	wsCfg := b.WorkspaceConfig()
	mode = strings.ToLower(strings.TrimSpace(mode))
	model = strings.TrimSpace(model)
	if strings.EqualFold(model, "default") {
		model = ""
	}
	effort = strings.ToLower(strings.TrimSpace(effort))
	if effort == "default" {
		effort = ""
	}
	if len(wsCfg.Agents) == 0 {
		return mode, model, effort, nil, nil
	}

	enabledByID := make(map[string]BotAgentBinding, len(wsCfg.Agents))
	enabledList := make([]string, 0, len(wsCfg.Agents))
	for _, a := range wsCfg.Agents {
		if !a.Enabled {
			continue
		}
		id := strings.ToLower(strings.TrimSpace(a.ID))
		if id == "antigravity" {
			id = "agy"
		}
		if id == "" {
			continue
		}
		if _, exists := enabledByID[id]; !exists {
			enabledByID[id] = a
			enabledList = append(enabledList, id)
		}
	}
	if len(enabledList) == 0 {
		return "", "", "", nil, errors.New("当前 Bot 尚未启用任何外部 Agent，请先在设置中开启允许调用的 Agent")
	}

	pref := strings.ToLower(strings.TrimSpace(cliPref))
	if pref == "antigravity" {
		pref = "agy"
	}
	var binding BotAgentBinding
	if pref != "" {
		matched, ok := enabledByID[pref]
		if !ok {
			return "", "", "", nil, fmt.Errorf("当前 Bot 未启用 Agent「%s」，仅允许调用：%s", pref, strings.Join(enabledList, "、"))
		}
		binding = matched
	} else {
		binding = enabledByID[enabledList[0]]
	}

	perm := strings.ToLower(strings.TrimSpace(binding.Permission))
	if perm == "plan" {
		mode = "plan"
	} else if mode == "" {
		mode = "auto"
	}
	if model == "" && binding.Model != "" && !strings.EqualFold(binding.Model, "default") {
		model = binding.Model
	}
	if effort == "" && binding.Effort != "" && !strings.EqualFold(binding.Effort, "default") {
		effort = binding.Effort
	}
	return mode, model, effort, enabledList, nil
}
