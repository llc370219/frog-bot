package bot

import (
	"fmt"
	"math"
	"net/url"
	"slices"
	"strings"
	"time"

	"frogbot/internal/clipool"
)

// UsageSummaryItem 表示一条可供客户端展示的订阅额度、CLI 配额或 API 预算条目。
type UsageSummaryItem struct {
	ID           string  `json:"id"`
	Name         string  `json:"name"`
	Kind         string  `json:"kind"` // cli | budget | channel
	Detail       string  `json:"detail"`
	UsedText     string  `json:"used_text"`
	RemainingPct float64 `json:"remaining_pct"` // 0..100，未知为 -1
	Healthy      bool    `json:"healthy"`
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
	seenCLI := map[string]bool{}

	if bs.v2 != nil && bs.v2.Quota != nil {
		for _, q := range bs.v2.Quota.Snapshot() {
			id := strings.ToLower(strings.TrimSpace(q.CLI))
			if id == "" || seenCLI[id] {
				continue
			}
			seenCLI[id] = true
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
			} else if q.Health == clipool.HealthUnavailable {
				usedText = "未安装"
				detail = "未检测到本地 CLI"
			}
			items = append(items, UsageSummaryItem{
				ID:           "cli:" + id,
				Name:         cliFriendlyName(id),
				Kind:         "cli",
				Detail:       detail,
				UsedText:     usedText,
				RemainingPct: rem,
				Healthy:      q.Health == clipool.HealthHealthy,
			})
		}
	}

	// 汇总本地各 Bot 今日 Token 预算消耗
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
	if totalLimit > 0 {
		remPct := math.Max(0, math.Min(100, (1.0-float64(totalUsed)/float64(totalLimit))*100.0))
		items = append(items, UsageSummaryItem{
			ID:           "budget:today",
			Name:         "今日 Token 预算",
			Kind:         "budget",
			Detail:       fmt.Sprintf("已用 %s / %s · %d 轮", formatCompactTokens(totalUsed), formatCompactTokens(totalLimit), totalTurns),
			UsedText:     fmt.Sprintf("剩余 %.0f%%", math.Round(remPct)),
			RemainingPct: math.Round(remPct),
			Healthy:      !anyPaused && remPct > 15,
		})
	}

	// 汇总已配置的 API 渠道
	if bs.main != nil && bs.main.pool != nil {
		for _, ch := range bs.main.pool.public() {
			name := strings.TrimSpace(ch.Name)
			if name == "" {
				name = ch.ID
			}
			hostLabel := ch.BaseURL
			if u, err := url.Parse(ch.BaseURL); err == nil && u.Host != "" {
				hostLabel = u.Host
			}
			status := "已配置"
			healthy := ch.Enabled && (ch.HasAPIKey || !ch.AuthRequired)
			if !ch.Enabled {
				status = "已停用"
			} else if ch.AuthRequired && !ch.HasAPIKey {
				status = "未填 Key"
			} else if len(ch.Models) > 0 {
				status = fmt.Sprintf("%d 个模型", len(ch.Models))
			}
			items = append(items, UsageSummaryItem{
				ID:           "channel:" + ch.ID,
				Name:         name,
				Kind:         "channel",
				Detail:       hostLabel,
				UsedText:     status,
				RemainingPct: -1,
				Healthy:      healthy,
			})
		}
	}

	return UsageSummaryResponse{
		Items:     items,
		UpdatedAt: time.Now().UTC(),
	}
}
