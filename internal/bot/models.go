package bot

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"frogbot/internal/onefrog"
	"frogbot/internal/vault"
)

// APISettings describes the connection shared by chat and background tasks.
// APIKey is write-only: omitted keeps the key for the same URL; empty clears it.
type APISettings struct {
	BaseURL           string       `json:"base_url"`
	Model             string       `json:"model"`
	APIKey            *string      `json:"api_key,omitempty"`
	HasAPIKey         bool         `json:"has_api_key"`
	Providers         []APIChannel `json:"providers,omitempty"`
	DefaultProviderID string       `json:"default_provider_id,omitempty"`
	AgentProviderID   string       `json:"agent_provider_id,omitempty"`
	AgentModel        string       `json:"agent_model,omitempty"`
	ProviderID        string       `json:"provider_id,omitempty"`
	// 第二种工作模式：CLI 大脑模式（chat_engine="cli"），复用本机已登录的 agy / claude CLI
	// 开一个纯大脑对话，经内置 frog-mcp 管理记忆与派单，不消耗 API Key。
	ChatEngine         string `json:"chat_engine,omitempty"` // ""|"api"（默认 API 模式） | "cli"（CLI 大脑模式）
	ChatCLI            string `json:"chat_cli,omitempty"`    // "claude" | "codex" | "agy" | "grok" | "pi"
	ChatCLIModel       string `json:"chat_cli_model,omitempty"`
	ChatCLIEffort      string `json:"chat_cli_effort,omitempty"`
	ChatCLIFallbackAPI bool   `json:"chat_cli_fallback_api,omitempty"`
	// EnvOverride 表示模型连接由环境变量（BASE_URL / API_KEY / CHAT_MODEL / AGENT_MODEL）提供，
	// 优先于客户端里保存的渠道；客户端上的修改要等去掉环境变量后才生效。
	EnvOverride   bool   `json:"env_override,omitempty"`
	EnvModel      string `json:"env_model,omitempty"`
	EnvAgentModel string `json:"env_agent_model,omitempty"`
}

type modelConnection struct {
	baseURL, model, key string
	provider            onefrog.Provider
}

// API 渠道存在设备共用的 data/api-channels.json（API Key 用默认 Bot 的主密钥加密），每个 Bot 的选择存在
// 自己的 channels.json。环境变量可以临时覆盖，但不写盘。旧版本的配置在第一次启动时迁移，原文件改名为 *.migrated：
//   - v0.1.1-beta：data/config/model.json + data/config/secrets.json（MODEL_API_KEY）
//   - 开发分支上短暂存在过的 data/settings.json（base_url / model / sealed_api_key）
func (b *Bot) loadSettings() error {
	if b.cfg.InitialBaseURL != "" {
		model := b.cfg.ChatModel
		if model == "" {
			model = b.cfg.AgentModel
		}
		if model != "" {
			agent := b.cfg.AgentModel
			if agent == "" {
				agent = model
			}
			b.envModel = newConnection(b.cfg.InitialBaseURL, model, b.cfg.InitialKey)
			b.envAgent = newConnection(b.cfg.InitialBaseURL, agent, b.cfg.InitialKey)
		}
	}
	if _, err := os.Stat(b.channelPath()); err == nil {
		return b.loadChannels()
	} else if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if b.modelOwner != nil {
		return nil // 只有默认 Bot 需要迁移 v0.1.1 之前的单一配置
	}
	return b.migrateSettings()
}

type oldSettingsFile struct {
	BaseURL string `json:"base_url"`
	Model   string `json:"model"`
	Sealed  string `json:"sealed_api_key,omitempty"`
}

type betaModelFile struct {
	BaseURL    string `json:"base_url"`
	ChatModel  string `json:"chat_model"`
	AgentModel string `json:"agent_model"`
}

func (b *Bot) migrateSettings() error {
	var baseURL, key string
	var models []string
	var old []string // 迁移成功后改名的文件
	settings := filepath.Join(b.cfg.DataDir, "settings.json")
	betaDir := filepath.Join(b.cfg.DataDir, "config")
	if raw, err := os.ReadFile(settings); err == nil {
		var f oldSettingsFile
		if err := json.Unmarshal(raw, &f); err != nil {
			return fmt.Errorf("%s 格式不对: %w", settings, err)
		}
		if f.Sealed != "" {
			if key, err = b.vault.OpenAPIKey(f.Sealed); err != nil {
				return err
			}
		}
		baseURL, models, old = f.BaseURL, []string{f.Model}, []string{settings}
	} else if raw, err := os.ReadFile(filepath.Join(betaDir, "model.json")); err == nil {
		var f betaModelFile
		if err := json.Unmarshal(raw, &f); err != nil {
			return fmt.Errorf("data/config/model.json 格式不对: %w", err)
		}
		mk, _, err := vault.LoadKey(b.cfg.MasterKey, b.cfg.DataDir)
		if err != nil {
			return err
		}
		v, err := vault.Open(betaDir, mk)
		if err != nil {
			return fmt.Errorf("读取 v0.1.1-beta 的模型密钥失败: %w", err)
		}
		if v.Has("MODEL_API_KEY") {
			vals, err := v.Values([]string{"MODEL_API_KEY"})
			if err != nil {
				return err
			}
			key = vals["MODEL_API_KEY"]
		}
		chatModel, agentModel := strings.TrimSpace(f.ChatModel), strings.TrimSpace(f.AgentModel)
		if chatModel == "" {
			chatModel = agentModel
		}
		if agentModel == "" {
			agentModel = chatModel
		}
		baseURL, models = f.BaseURL, []string{chatModel, agentModel}
		old = []string{filepath.Join(betaDir, "model.json"), filepath.Join(betaDir, "secrets.json")}
	} else {
		return nil // 全新安装
	}
	models = slices.DeleteFunc(models, func(m string) bool { return strings.TrimSpace(m) == "" })
	models = slices.Compact(models)
	if strings.TrimSpace(baseURL) == "" || len(models) == 0 {
		return nil
	}
	chatModel, agentModel := models[0], models[0]
	if len(models) > 1 {
		agentModel = models[1]
	}
	if _, err := b.saveChannels(APISettings{DefaultProviderID: "primary", Model: chatModel, AgentProviderID: "primary", AgentModel: agentModel, Providers: []APIChannel{{
		ID: "primary", Name: "主力 API", BaseURL: baseURL, Enabled: true, AuthRequired: key != "", APIKey: &key, Models: models,
	}}}); err != nil {
		return fmt.Errorf("迁移旧的模型设置失败: %w", err)
	}
	for _, p := range old {
		if err := os.Rename(p, p+".migrated"); err != nil && !errors.Is(err, os.ErrNotExist) {
			log.Printf("旧设置已迁移到 channels.json，但没能改名 %s：%v", p, err)
		}
	}
	log.Printf("已把旧的模型设置迁移到 %s", b.channelPath())
	return nil
}

func newConnection(baseURL, model, key string) modelConnection {
	if normalized, err := normalizeBaseURL(baseURL); err == nil {
		baseURL = normalized
	}
	return modelConnection{baseURL: baseURL, model: model, key: key, provider: newProvider(baseURL, key)}
}

func newProvider(baseURL, key string) onefrog.Provider {
	p := onefrog.NewOpenAI(baseURL, key)
	p.Client.CheckRedirect = noRedirect
	return p
}

func noRedirect(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }

func normalizeBaseURL(raw string) (string, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Hostname() == "" ||
		u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
		return "", errors.New("请输入有效的 HTTP 或 HTTPS 接口地址，地址中不要包含密钥、查询参数或片段")
	}
	u.Path = strings.TrimRight(u.Path, "/")
	for _, endpoint := range []string{"/chat/completions", "/models"} {
		if strings.HasSuffix(u.Path, endpoint) {
			u.Path = strings.TrimSuffix(u.Path, endpoint)
			break
		}
	}
	u.RawPath = ""
	return strings.TrimRight(u.String(), "/"), nil
}

// resolveModel 返回聊天层（chat=true）或后台 Agent 当前要用的模型：环境变量 > 本 Bot 在共用渠道里的选择 >
// 启动配置。选择的渠道被停用或删除时返回 nil（界面上会提示重新选择）。
func (b *Bot) resolveModel(chat bool) (onefrog.Provider, string) {
	b.modelMu.RLock()
	if b.envModel.provider != nil {
		defer b.modelMu.RUnlock()
		if chat {
			return b.envModel.provider, b.envModel.model
		}
		return b.envAgent.provider, b.envAgent.model
	}
	has, id, model := b.hasRoutes, b.agentChannel, b.agentModelName
	if chat {
		id, model = b.defaultChannel, b.chatModel
	}
	b.modelMu.RUnlock()
	if !has {
		if chat {
			return b.cfg.ChatProvider, b.cfg.ChatModel
		}
		return b.cfg.AgentProvider, b.cfg.AgentModel
	}
	c, ok := b.pool.find(id)
	if !ok || !c.Enabled || model == "" {
		return nil, ""
	}
	return c.provider, model
}

type settingsReviewer struct {
	bot   *Bot
	model string
}

func (r settingsReviewer) Review(ctx context.Context, req onefrog.ReviewRequest) (onefrog.Verdict, error) {
	provider, _ := r.bot.resolveModel(false)
	if provider == nil {
		return onefrog.Verdict{}, errors.New("尚未配置模型 API")
	}
	reviewer := onefrog.LLMReviewer{Provider: provider, Model: r.model}
	return reviewer.Review(ctx, req)
}

// resolveChatEngine 返回本 Bot 的聊天层工作模式：
// engine="api"（原有大模型 API）或 engine="cli"（纯大脑 CLI 模式 + 内置 frog-mcp）。
func (b *Bot) resolveChatEngine() (engine, cliID, cliModel, cliEffort string, fallbackAPI bool) {
	b.modelMu.RLock()
	defer b.modelMu.RUnlock()
	engine = strings.ToLower(strings.TrimSpace(b.chatEngine))
	if engine != "cli" {
		return "api", "", "", "", false
	}
	cliID = strings.ToLower(strings.TrimSpace(b.chatCLI))
	if cliID == "" {
		cliID = "agy"
	}
	return "cli", cliID, strings.TrimSpace(b.chatCLIModel), strings.ToLower(strings.TrimSpace(b.chatCLIEffort)), b.chatCLIFallbackAPI
}

// GetSettings 返回本 Bot 的模型选择，以及设备上全部 API 渠道（供选择，密钥不回显）。
func (b *Bot) GetSettings() APISettings {
	b.modelMu.RLock()
	engine := strings.ToLower(strings.TrimSpace(b.chatEngine))
	if engine == "" {
		engine = "api"
	}
	s := APISettings{
		DefaultProviderID:  b.defaultChannel,
		Model:              b.chatModel,
		AgentProviderID:    b.agentChannel,
		AgentModel:         b.agentModelName,
		ChatEngine:         engine,
		ChatCLI:            b.chatCLI,
		ChatCLIModel:       b.chatCLIModel,
		ChatCLIEffort:      b.chatCLIEffort,
		ChatCLIFallbackAPI: b.chatCLIFallbackAPI,
	}
	if s.EnvOverride = b.envModel.provider != nil; s.EnvOverride {
		s.EnvModel, s.EnvAgentModel = b.envModel.model, b.envAgent.model
	}
	b.modelMu.RUnlock()
	s.Providers = b.pool.public()
	if c, ok := b.pool.find(s.DefaultProviderID); ok {
		s.BaseURL, s.HasAPIKey = c.BaseURL, c.key != ""
	}
	return s
}

// SaveSettings 是旧的一体化接口：带 providers 时同时保存设备的渠道池和本 Bot 的选择；只带
// base_url / model / api_key 时更新本 Bot 正在用的渠道（没有时新建「主力 API」）。新版客户端分开调用
// /api/channels（渠道）和 /api/settings/routes（本 Bot 的选择）。
func (b *Bot) SaveSettings(draft APISettings) (APISettings, error) {
	if draft.Providers != nil {
		return b.saveChannels(draft)
	}
	baseURL, err := normalizeBaseURL(draft.BaseURL)
	if err != nil {
		return APISettings{}, err
	}
	model := strings.TrimSpace(draft.Model)
	if model == "" {
		return APISettings{}, errors.New("请输入模型 ID")
	}
	key := b.catalogKey(draft, baseURL)
	providers := b.pool.public()
	b.modelMu.RLock()
	id, agentID, agentModel := b.defaultChannel, b.agentChannel, b.agentModelName
	b.modelMu.RUnlock()
	idx := slices.IndexFunc(providers, func(p APIChannel) bool { return p.ID == id })
	if idx < 0 {
		id = "primary"
		if idx = slices.IndexFunc(providers, func(p APIChannel) bool { return p.ID == id }); idx < 0 {
			providers = append(providers, APIChannel{ID: id, Name: "主力 API"})
			idx = len(providers) - 1
		}
	}
	p := &providers[idx]
	p.BaseURL, p.Enabled, p.AuthRequired, p.APIKey = baseURL, true, key != "", &key
	if !slices.Contains(p.Models, model) {
		p.Models = append(slices.Clone(p.Models), model)
	}
	p.HiddenModels = slices.DeleteFunc(slices.Clone(p.HiddenModels), func(m string) bool { return m == model })
	if !validRoute(providers, agentID, agentModel) {
		agentID, agentModel = id, model
	}
	return b.saveChannels(APISettings{Providers: providers, DefaultProviderID: id, Model: model, AgentProviderID: agentID, AgentModel: agentModel})
}

var modelCatalogClient = &http.Client{Timeout: 15 * time.Second, CheckRedirect: noRedirect}

func (b *Bot) FetchRemoteModels(ctx context.Context, draft APISettings) ([]string, error) {
	baseURL, err := normalizeBaseURL(draft.BaseURL)
	if err != nil {
		return nil, err
	}
	key := b.catalogKey(draft, baseURL)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, baseURL+"/models", nil)
	if err != nil {
		return nil, errors.New("无法创建模型列表请求")
	}
	if key != "" {
		req.Header.Set("Authorization", "Bearer "+key)
	}
	req.Header.Set("Accept", "application/json")
	resp, err := modelCatalogClient.Do(req)
	if err != nil {
		return nil, errors.New("无法连接模型服务，请检查接口地址和网络")
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusUnauthorized, http.StatusForbidden:
		return nil, fmt.Errorf("模型服务拒绝访问（HTTP %d），请检查 API Key", resp.StatusCode)
	case http.StatusNotFound, http.StatusMethodNotAllowed:
		return nil, errors.New("此地址未提供模型列表，请检查接口地址或手动填写模型 ID")
	default:
		return nil, fmt.Errorf("读取模型列表失败（HTTP %d）", resp.StatusCode)
	}
	var data struct {
		Data []struct {
			ID string `json:"id"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&data); err != nil || data.Data == nil {
		return nil, errors.New("模型列表格式不兼容，请手动填写模型 ID")
	}
	ids := []string{}
	seen := map[string]bool{}
	for _, m := range data.Data {
		if id := strings.TrimSpace(m.ID); id != "" && !seen[id] {
			ids = append(ids, id)
			seen[id] = true
		}
	}
	slices.Sort(ids)
	return ids, nil
}
