package bot

import (
	"context"
	"fmt"
	"math"
	"net/url"
	"slices"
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

func formatCompactTokens(n int64) string {
	switch {
	case n >= 1_000_000:
		return fmt.Sprintf("%.1fM", float64(n)/1_000_000)
	case n >= 1_000:
		return fmt.Sprintf("%.1fk", float64(n)/1_000)
	default:
		return fmt.Sprintf("%d", n)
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

		if q, ok := quotaByCLI[id]; ok && q.Health != clipool.HealthUnavailable {
			rem := math.Round(q.EstimatedRemainingPct)
			if rem < 0 {
				rem = 0
			}
			if rem > 100 {
				rem = 100
			}
			usedText := fmt.Sprintf("剩余 %.0f%%", rem)
			detail := fmt.Sprintf("5h 调用 %d 次 · 今日 %d 次", q.WindowCalls5h, q.DailyCalls)
			if q.Health == clipool.HealthCooldown && !q.CooldownUntil.IsZero() {
				usedText = "冷却中"
				detail = "限流冷却至 " + q.CooldownUntil.Local().Format("15:04")
			}
			items = append(items, UsageSummaryItem{
				ID:           "cli:" + id,
				Name:         cliFriendlyName(id),
				Kind:         "cli",
				Detail:       detail,
				UsedText:     usedText,
				RemainingPct: rem,
				Healthy:      q.Health == clipool.HealthHealthy,
				Windows: []UsageQuotaWindow{
					{ID: id + "-5h", Label: "5h", RemainingPct: rem},
				},
			})
		} else {
			items = append(items, UsageSummaryItem{
				ID:           "cli:" + id,
				Name:         cliFriendlyName(id),
				Kind:         "cli",
				Detail:       "本地 CLI 已就绪",
				UsedText:     "已就绪",
				RemainingPct: -1,
				Healthy:      true,
			})
		}
	}

	// 2. 仅汇总已启用且配置完整的 API 渠道
	hasReadyChannel := false
	if bs.main != nil && bs.main.pool != nil {
		for _, ch := range bs.main.pool.public() {
			if !ch.Enabled || (ch.AuthRequired && !ch.HasAPIKey) {
				continue
			}
			hasReadyChannel = true
			name := strings.TrimSpace(ch.Name)
			if name == "" {
				name = ch.ID
			}
			hostLabel := ch.BaseURL
			if u, err := url.Parse(ch.BaseURL); err == nil && u.Host != "" {
				hostLabel = u.Host
			}
			status := "已配置"
			if len(ch.Models) > 0 {
				status = fmt.Sprintf("%d 个模型", len(ch.Models))
			}
			items = append(items, UsageSummaryItem{
				ID:           "channel:" + ch.ID,
				Name:         name,
				Kind:         "channel",
				Detail:       hostLabel,
				UsedText:     status,
				RemainingPct: -1,
				Healthy:      true,
			})
		}
	}

	// 3. 仅在有真实 API 渠道或已产生 Token 消耗时展示今日 Token 预算
	bs.mu.RLock()
	profiles := slices.Clone(bs.profiles)
	bots := make([]*Bot, len(profiles))
	for i, p := range profiles {
		bots[i] = bs.runtimes[p.ID]
	}
	bs.mu.RUnlock()

	var totalUsed, totalLimit int64
	var totalTurns int
	anyPaused := false
	for _, b := range bots {
		if b == nil || b.v2 == nil || b.v2.Budget == nil {
			continue
		}
		st := b.v2.Budget.Status()
		totalUsed += st.TokensUsedToday
		totalLimit += st.DailyTokenLimit
		totalTurns += st.TurnsToday
		if st.BackgroundPaused {
			anyPaused = true
		}
	}
	if totalLimit > 0 && (totalUsed > 0 || hasReadyChannel) {
		remPct := math.Max(0, math.Min(100, (1.0-float64(totalUsed)/float64(totalLimit))*100.0))
		rounded := math.Round(remPct)
		items = append(items, UsageSummaryItem{
			ID:           "budget:today",
			Name:         "今日 Token 预算",
			Kind:         "budget",
			Detail:       fmt.Sprintf("已用 %s / %s · %d 轮", formatCompactTokens(totalUsed), formatCompactTokens(totalLimit), totalTurns),
			UsedText:     fmt.Sprintf("剩余 %.0f%%", rounded),
			RemainingPct: rounded,
			Healthy:      !anyPaused && remPct > 15,
			Windows: []UsageQuotaWindow{
				{ID: "budget-today", Label: "今日", RemainingPct: rounded},
			},
		})
	}

	return UsageSummaryResponse{
		Items:     items,
		UpdatedAt: time.Now().UTC(),
	}
}
