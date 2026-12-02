package bot

import (
	"context"
	"fmt"
	"strings"
	"time"

	"frogbot/internal/agy"
	"frogbot/internal/clipool"
)

// UsageQuotaWindow 描述单项额度下的单个周期窗口（如 5h / 周 / 今日），便于客户端以圆环+百分比并列展示。
type UsageQuotaWindow struct {
	ID           string  `json:"id"`
	Label        string  `json:"label"`
	RemainingPct float64 `json:"remaining_pct"` // 0..100
	ResetAt      string  `json:"reset_at,omitempty"`
}

// UsageSummaryItem 表示一条可供客户端展示的订阅额度、CLI 配额或 API 预算条目。
type UsageSummaryItem struct {
	ID           string             `json:"id"`
	Name         string             `json:"name"`
	Kind         string             `json:"kind"` // cli | budget | channel
	Detail       string             `json:"detail"`
	UsedText     string             `json:"used_text"`
	RemainingPct float64            `json:"remaining_pct"` // 0..100，未知为 -1
	Healthy      bool               `json:"healthy"`
	Windows      []UsageQuotaWindow `json:"windows,omitempty"`
}

// UsageSummaryResponse 汇总宿主机当前可见的 CLI 额度、Bot 预算与 API 渠道状态。
type UsageSummaryResponse struct {
	Items     []UsageSummaryItem `json:"items"`
	UpdatedAt time.Time          `json:"updated_at"`
}

func cliFriendlyName(id string) string {
	switch strings.ToLower(strings.TrimSpace(id)) {
	case "claude":
		return "Claude Code"
	case "codex":
		return "Codex"
	case "agy", "antigravity":
		return "Antigravity"
	case "gemini":
		return "Gemini CLI"
	case "opencode":
		return "OpenCode"
	case "grok":
		return "Grok CLI"
	case "pi":
		return "Pi"
	default:
		return id
	}
}

func (bs *Bots) UsageSummary() UsageSummaryResponse {
	items := make([]UsageSummaryItem, 0, 8)

	// 1. 仅展示本机实际已安装的 Coding CLI（有什么显示什么，不再展示“未安装”占位项）
	installedCLIs := agy.DiscoverAgents()
	quotaByCLI := map[string]clipool.QuotaStatus{}
	if bs.v2 != nil && bs.v2.Quota != nil {
		for _, q := range bs.v2.Quota.Snapshot() {
			id := strings.ToLower(strings.TrimSpace(q.CLI))
			if id != "" {
				quotaByCLI[id] = q
			}
		}
	}

	seenCLI := map[string]bool{}
	probeCtx, probeCancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer probeCancel()

	for _, agent := range installedCLIs {
		if !agent.Installed {
			continue
		}
		id := strings.ToLower(strings.TrimSpace(agent.ID))
		if id == "" || seenCLI[id] {
			continue
		}
		seenCLI[id] = true

		// Antigravity (agy) 官方支持 `agy usage --json`，按模型池（Gemini / Claude/GPT 等）输出真实 5h + 周多窗口剩余量
		if id == "agy" && agent.Path != "" {
			if groups := agy.ProbeAgyUsage(probeCtx, agent.Path); len(groups) > 0 {
				for idx, g := range groups {
					wins := make([]UsageQuotaWindow, 0, len(g.Buckets))
					minPct := 100.0
					parts := make([]string, 0, len(g.Buckets))
					for _, b := range g.Buckets {
						wins = append(wins, UsageQuotaWindow{
							ID:           b.ID,
							Label:        b.Label,
							RemainingPct: b.RemainingPct,
							ResetAt:      b.ResetTime,
						})
						if b.RemainingPct < minPct {
							minPct = b.RemainingPct
						}
						if b.Label != "" {
							parts = append(parts, fmt.Sprintf("%s %.0f%%", b.Label, b.RemainingPct))
						} else {
							parts = append(parts, fmt.Sprintf("%.0f%%", b.RemainingPct))
						}
					}
					itemName := cliFriendlyName(id)
					if len(groups) > 1 && g.Short != "" {
						itemName = g.Short
					}
					itemID := "cli:agy"
					if len(groups) > 1 {
						itemID = fmt.Sprintf("cli:agy:%d", idx)
					}
					items = append(items, UsageSummaryItem{
						ID:           itemID,
						Name:         itemName,
						Kind:         "cli",
						Detail:       g.Name,
						UsedText:     strings.Join(parts, " · "),
						RemainingPct: minPct,
						Healthy:      minPct > 15,
						Windows:      wins,
					})
				}
				continue
			}
		}

		// Codex：优先被动读取本地 rollout 日志中的真实 5h / 周窗口剩余量
		if id == "codex" {
			if rl := agy.ProbeCodexRateLimits(""); len(rl) > 0 {
				wins := make([]UsageQuotaWindow, 0, len(rl))
				minPct := 100.0
				parts := make([]string, 0, len(rl))
				for _, b := range rl {
					wins = append(wins, UsageQuotaWindow{
						ID:           b.ID,
						Label:        b.Label,
						RemainingPct: b.RemainingPct,
						ResetAt:      b.ResetTime,
					})
					if b.RemainingPct < minPct {
						minPct = b.RemainingPct
					}
					parts = append(parts, fmt.Sprintf("%s %.0f%%", b.Label, b.RemainingPct))
				}
				items = append(items, UsageSummaryItem{
					ID:           "cli:codex",
					Name:         cliFriendlyName(id),
					Kind:         "cli",
					Detail:       "Codex 订阅额度",
					UsedText:     strings.Join(parts, " · "),
					RemainingPct: minPct,
					Healthy:      minPct > 15,
					Windows:      wins,
				})
				continue
			}
		}

		// 其他 CLI（Claude Code / Gemini CLI / Grok CLI / Pi 等）官方不提供非交互式额度查询接口：
		// 不再用本地拍脑袋估算百分比误导用户，仅在运行中真实触发官方限流冷却时展示冷却提示。
		if q, ok := quotaByCLI[id]; ok && q.Health == clipool.HealthCooldown && !q.CooldownUntil.IsZero() {
			items = append(items, UsageSummaryItem{
				ID:           "cli:" + id,
				Name:         cliFriendlyName(id),
				Kind:         "cli",
				Detail:       "限流冷却至 " + q.CooldownUntil.Local().Format("15:04"),
				UsedText:     "冷却中",
				RemainingPct: 0,
				Healthy:      false,
			})
		}
	}

	return UsageSummaryResponse{
		Items:     items,
		UpdatedAt: time.Now().UTC(),
	}
}
