package bot

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"time"

	"frogbot/internal/atomicfile"
)

// BotAgentBinding 保存单个 Bot 对某个 Coding CLI Agent 的启用、权限、默认模型与思考力度设置。
type BotAgentBinding struct {
	ID         string `json:"id"`
	Enabled    bool   `json:"enabled"`
	Permission string `json:"permission,omitempty"`
	Model      string `json:"model,omitempty"`
	Effort     string `json:"effort,omitempty"`
}

// BotProjectLink 保存 Bot 关联的项目文件夹及其可写权限。
type BotProjectLink struct {
	ProjectID string `json:"project_id"`
	Writable  bool   `json:"writable"`
}

// BotWorkspaceConfig 保存 Bot 右侧侧边栏配置（深度思考、控制 Agent、关联项目、Bot 互联）。
type BotWorkspaceConfig struct {
	ThinkingEnabled bool              `json:"thinking_enabled"`
	PrimaryAgent    string            `json:"primary_agent,omitempty"`
	Agents          []BotAgentBinding `json:"agents"`
	LinkedProjects  []BotProjectLink  `json:"linked_projects"`
	LinkedBots      []string          `json:"linked_bots"`
	UpdatedAt       time.Time         `json:"updated_at,omitempty"`
}

func defaultWorkspaceConfig() BotWorkspaceConfig {
	return BotWorkspaceConfig{
		ThinkingEnabled: true,
		Agents:          []BotAgentBinding{},
		LinkedProjects:  []BotProjectLink{},
		LinkedBots:      []string{},
	}
}

func normalizeWorkspaceConfig(cfg BotWorkspaceConfig) BotWorkspaceConfig {
	if cfg.Agents == nil {
		cfg.Agents = []BotAgentBinding{}
	}
	seenAgent := map[string]bool{}
	cleanAgents := make([]BotAgentBinding, 0, len(cfg.Agents))
	for _, a := range cfg.Agents {
		id := strings.ToLower(strings.TrimSpace(a.ID))
		if id == "" || seenAgent[id] {
			continue
		}
		seenAgent[id] = true
		cleanAgents = append(cleanAgents, BotAgentBinding{
			ID:         id,
			Enabled:    a.Enabled,
			Permission: strings.TrimSpace(a.Permission),
			Model:      strings.TrimSpace(a.Model),
			Effort:     strings.ToLower(strings.TrimSpace(a.Effort)),
		})
	}
	cfg.Agents = cleanAgents
	cfg.PrimaryAgent = strings.ToLower(strings.TrimSpace(cfg.PrimaryAgent))

	if cfg.LinkedProjects == nil {
		cfg.LinkedProjects = []BotProjectLink{}
	}
	seenProj := map[string]bool{}
	cleanProjs := make([]BotProjectLink, 0, len(cfg.LinkedProjects))
	for _, p := range cfg.LinkedProjects {
		pid := strings.TrimSpace(p.ProjectID)
		if pid == "" || seenProj[pid] {
			continue
		}
		seenProj[pid] = true
		cleanProjs = append(cleanProjs, BotProjectLink{
			ProjectID: pid,
			Writable:  p.Writable,
		})
	}
	cfg.LinkedProjects = cleanProjs

	if cfg.LinkedBots == nil {
		cfg.LinkedBots = []string{}
	}
	seenBot := map[string]bool{}
	cleanBots := make([]string, 0, len(cfg.LinkedBots))
	for _, id := range cfg.LinkedBots {
		id = strings.TrimSpace(id)
		if id == "" || seenBot[id] {
			continue
		}
		seenBot[id] = true
		cleanBots = append(cleanBots, id)
	}
	cfg.LinkedBots = cleanBots
	return cfg
}

func (b *Bot) workspaceConfigPath() string {
	return filepath.Join(b.cfg.DataDir, "workspace-config.json")
}

// WorkspaceConfig 读取本 Bot 的工作区侧边栏配置（不存在时返回默认值）。
func (b *Bot) WorkspaceConfig() BotWorkspaceConfig {
	b.workspaceCfgMu.RLock()
	defer b.workspaceCfgMu.RUnlock()
	raw, err := os.ReadFile(b.workspaceConfigPath())
	if err != nil {
		return defaultWorkspaceConfig()
	}
	var cfg BotWorkspaceConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return defaultWorkspaceConfig()
	}
	return normalizeWorkspaceConfig(cfg)
}

// SaveWorkspaceConfig 校验并原子保存本 Bot 的工作区侧边栏配置。
func (b *Bot) SaveWorkspaceConfig(cfg BotWorkspaceConfig) (BotWorkspaceConfig, error) {
	cfg = normalizeWorkspaceConfig(cfg)
	cfg.UpdatedAt = time.Now().UTC()
	raw, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return BotWorkspaceConfig{}, err
	}
	b.workspaceCfgMu.Lock()
	defer b.workspaceCfgMu.Unlock()
	if err := os.MkdirAll(b.cfg.DataDir, 0o700); err != nil {
		return BotWorkspaceConfig{}, err
	}
	if err := atomicfile.Write(b.workspaceConfigPath(), raw, 0o600); err != nil {
		return BotWorkspaceConfig{}, errors.New("保存工作区配置失败")
	}
	return cfg, nil
}
