package clipool

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"time"

	"frogbot/internal/agy"
	"frogbot/internal/procutil"
	"frogbot/internal/vault"
)

// CLIAuthSpec describes an official CLI's capabilities (install, terminal login, credential detection).
type CLIAuthSpec struct {
	ID                  string   `json:"id"`
	Name                string   `json:"name"`
	BinNames            []string `json:"-"`
	SupportsDeviceAuth  bool     `json:"supports_device_auth"`
	SupportsOAuthBridge bool     `json:"supports_oauth_bridge"`
	SupportsOAuthToken  bool     `json:"supports_oauth_token"`
	OAuthTokenEnv       string   `json:"oauth_token_env,omitempty"`
	APIKeyEnv           string   `json:"api_key_env"`
	LoginHint           string   `json:"login_hint"`
	InstallHint         string   `json:"install_hint"`
	InstallCmd          string   `json:"install_cmd,omitempty"`
	VaultTokenKey       string   `json:"-"`
	VaultAPIKeyKey      string   `json:"-"`
}

// CLIAuthStatus is returned to iOS / macOS / Windows clients for each of the 5 supported official CLIs.
type CLIAuthStatus struct {
	ID                  string              `json:"id"`
	Name                string              `json:"name"`
	Installed           bool                `json:"installed"`
	Path                string              `json:"path,omitempty"`
	LoggedIn            bool                `json:"logged_in"`
	AuthMethod          string              `json:"auth_method,omitempty"` // "oauth" | "oauth_token" | "api_key"
	AccountHint         string              `json:"account_hint,omitempty"`
	SupportsDeviceAuth  bool                `json:"supports_device_auth"`
	SupportsOAuthBridge bool                `json:"supports_oauth_bridge"`
	SupportsOAuthToken  bool                `json:"supports_oauth_token"`
	OAuthTokenEnv       string              `json:"oauth_token_env,omitempty"`
	APIKeyEnv           string              `json:"api_key_env"`
	LoginHint           string              `json:"login_hint"`
	InstallHint         string              `json:"install_hint"`
	InstallCmd          string              `json:"install_cmd,omitempty"`
	CanInstall          bool                `json:"can_install"`
	ActiveSession       *CLIAuthSessionView `json:"active_session,omitempty"`
}

// CLIAuthSessionView describes an active or recently finished interactive headless CLI login session.
type CLIAuthSessionView struct {
	ID                 string    `json:"id"`
	CLI                string    `json:"cli"`
	Mode               string    `json:"mode"`   // "device" | "oauth"
	Status             string    `json:"status"` // "running" | "waiting_user" | "succeeded" | "failed" | "cancelled"
	AuthURL            string    `json:"auth_url,omitempty"`
	UserCode           string    `json:"user_code,omitempty"`
	NeedsInput         bool      `json:"needs_input"`
	InputPrompt        string    `json:"input_prompt,omitempty"`
	CanOpenHostBrowser bool      `json:"can_open_host_browser,omitempty"`
	Output             string    `json:"output,omitempty"`
	Error              string    `json:"error,omitempty"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

type cliAuthSession struct {
	mu          sync.Mutex
	view        CLIAuthSessionView
	cancel      context.CancelFunc
	stdin       io.WriteCloser
	browserFile string
	scriptFile  string
	done        chan struct{}
}

// CLIAuthManager orchestrates official headless CLI logins on a remote VPS/host
// (Device Code, OAuth URL + localhost callback replay / code paste, and encrypted Token/API Key).
// This is strictly for official CLI authentication — completely separate from any reverse proxy!
type CLIAuthManager struct {
	vault              *vault.Vault
	HomeDir            string
	ResolveBinaryFn    func(id string) (string, error)
	ExecCommandFn      func(ctx context.Context, name string, args ...string) *exec.Cmd
	CallbackHTTPClient *http.Client

	mu       sync.Mutex
	sessions map[string]*cliAuthSession

	termMu    sync.Mutex
	terminals map[string]*cliTerminalSession
}

var officialCLISpecs = []CLIAuthSpec{
	{
		ID:                  "claude",
		Name:                "Claude Code",
		BinNames:            []string{"claude"},
		SupportsDeviceAuth:  false,
		SupportsOAuthBridge: true,
		SupportsOAuthToken:  true,
		OAuthTokenEnv:       "CLAUDE_CODE_OAUTH_TOKEN",
		APIKeyEnv:           "ANTHROPIC_API_KEY",
		VaultTokenKey:       "CLI_AUTH_CLAUDE_OAUTH_TOKEN",
		VaultAPIKeyKey:      "CLI_AUTH_CLAUDE_API_KEY",
		LoginHint:           "打开主机交互终端执行 `claude auth login` 完成官方登录，或直接保存 `claude setup-token` / ANTHROPIC_API_KEY。",
		InstallHint:         "npm install -g @anthropic-ai/claude-code",
		InstallCmd:          "npm install -g @anthropic-ai/claude-code",
	},
	{
		ID:                  "codex",
		Name:                "OpenAI Codex",
		BinNames:            []string{"codex"},
		SupportsDeviceAuth:  true,
		SupportsOAuthBridge: true,
		SupportsOAuthToken:  false,
		APIKeyEnv:           "OPENAI_API_KEY",
		VaultAPIKeyKey:      "CLI_AUTH_CODEX_API_KEY",
		LoginHint:           "打开主机交互终端执行 `codex login --device-auth` 或 `codex login` 完成官方登录，也可直接填 OPENAI_API_KEY。",
		InstallHint:         "npm install -g @openai/codex",
		InstallCmd:          "npm install -g @openai/codex",
	},
	{
		ID:                  "agy",
		Name:                "Antigravity (agy)",
		BinNames:            []string{"agy", "antigravity"},
		SupportsDeviceAuth:  false,
		SupportsOAuthBridge: true,
		SupportsOAuthToken:  false,
		APIKeyEnv:           "",
		LoginHint:           "打开主机交互终端执行 `agy login --no-browser` 完成 Google 官方授权登录。",
		InstallHint:         "请按官方指引安装 Antigravity CLI 到系统 PATH（或打开终端自行安装）",
		InstallCmd:          "",
	},
	{
		ID:                  "grok",
		Name:                "Grok CLI",
		BinNames:            []string{"grok"},
		SupportsDeviceAuth:  true,
		SupportsOAuthBridge: true,
		SupportsOAuthToken:  false,
		APIKeyEnv:           "XAI_API_KEY",
		VaultAPIKeyKey:      "CLI_AUTH_GROK_API_KEY",
		LoginHint:           "打开主机交互终端执行 `grok login --device-auth` 或 `grok login --oauth` 完成官方登录，也可直接填 XAI_API_KEY。",
		InstallHint:         "curl -fsSL https://x.ai/cli/install.sh | bash",
		InstallCmd:          "curl -fsSL https://x.ai/cli/install.sh | bash",
	},
	{
		ID:                  "pi",
		Name:                "Pi",
		BinNames:            []string{"pi"},
		SupportsDeviceAuth:  false,
		SupportsOAuthBridge: true,
		SupportsOAuthToken:  false,
		APIKeyEnv:           "",
		LoginHint:           "打开主机交互终端执行 `pi auth login <provider>`（或运行 `pi` 交互配置模型与账号凭证）。",
		InstallHint:         "npm install -g @earendil-works/pi-coding-agent",
		InstallCmd:          "npm install -g @earendil-works/pi-coding-agent",
	},
}

func NewCLIAuthManager(v *vault.Vault) *CLIAuthManager {
	home, _ := os.UserHomeDir()
	return &CLIAuthManager{
		vault:              v,
		HomeDir:            home,
		CallbackHTTPClient: &http.Client{Timeout: 12 * time.Second},
		sessions:           make(map[string]*cliAuthSession),
		terminals:          make(map[string]*cliTerminalSession),
	}
}

func findCLIAuthSpec(id string) (CLIAuthSpec, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	for _, s := range officialCLISpecs {
		if s.ID == id {
			return s, true
		}
	}
	return CLIAuthSpec{}, false
}

func (m *CLIAuthManager) resolveBinary(spec CLIAuthSpec) (string, error) {
	if m.ResolveBinaryFn != nil {
		return m.ResolveBinaryFn(spec.ID)
	}
	if p, err := agy.ResolveAgentBinary(spec.ID); err == nil && p != "" {
		return p, nil
	}
	if p := agy.FindHostBinary(spec.BinNames); p != "" {
		return p, nil
	}
	return "", fmt.Errorf("VPS / 本机未检测到 %s（可执行 %s 安装）", spec.Name, spec.InstallHint)
}

// EnvOverrides returns decrypted official CLI tokens/API keys saved in the host vault,
// ready to be injected into official CLI child processes (never exposed to LLM prompts).
func (m *CLIAuthManager) EnvOverrides() map[string]string {
	out := map[string]string{}
	if m == nil || m.vault == nil {
		return out
	}
	var keys []string
	keyToEnv := map[string]string{}
	for _, spec := range officialCLISpecs {
		if spec.VaultTokenKey != "" && spec.OAuthTokenEnv != "" && m.vault.Has(spec.VaultTokenKey) {
			keys = append(keys, spec.VaultTokenKey)
			keyToEnv[spec.VaultTokenKey] = spec.OAuthTokenEnv
		}
		if spec.VaultAPIKeyKey != "" && spec.APIKeyEnv != "" && m.vault.Has(spec.VaultAPIKeyKey) {
			keys = append(keys, spec.VaultAPIKeyKey)
			keyToEnv[spec.VaultAPIKeyKey] = spec.APIKeyEnv
		}
	}
	if len(keys) == 0 {
		return out
	}
	vals, err := m.vault.Values(keys)
	if err != nil {
		return out
	}
	for k, v := range vals {
		if envName := keyToEnv[k]; envName != "" && strings.TrimSpace(v) != "" {
			out[envName] = strings.TrimSpace(v)
		}
	}
	return out
}

// ListStatuses inspects all supported official CLIs and returns installation & auth state.
func (m *CLIAuthManager) ListStatuses() []CLIAuthStatus {
	out := make([]CLIAuthStatus, 0, len(officialCLISpecs))
	for _, spec := range officialCLISpecs {
		out = append(out, m.statusFor(spec))
	}
	return out
}

func (m *CLIAuthManager) statusFor(spec CLIAuthSpec) CLIAuthStatus {
	binPath, err := m.resolveBinary(spec)
	st := CLIAuthStatus{
		ID:                  spec.ID,
		Name:                spec.Name,
		Installed:           err == nil && binPath != "",
		Path:                binPath,
		SupportsDeviceAuth:  spec.SupportsDeviceAuth,
		SupportsOAuthBridge: spec.SupportsOAuthBridge,
		SupportsOAuthToken:  spec.SupportsOAuthToken,
		OAuthTokenEnv:       spec.OAuthTokenEnv,
		APIKeyEnv:           spec.APIKeyEnv,
		LoginHint:           spec.LoginHint,
		InstallHint:         spec.InstallHint,
		InstallCmd:          spec.InstallCmd,
		CanInstall:          strings.TrimSpace(spec.InstallCmd) != "",
	}

	loggedIn, method, hint := m.detectNativeAuth(spec)
	st.LoggedIn = loggedIn
	st.AuthMethod = method
	st.AccountHint = hint

	m.mu.Lock()
	var latest *CLIAuthSessionView
	for _, s := range m.sessions {
		s.mu.Lock()
		v := s.view
		s.mu.Unlock()
		if v.CLI != spec.ID {
			continue
		}
		if latest == nil || v.UpdatedAt.After(latest.UpdatedAt) {
			cp := v
			latest = &cp
		}
	}
	m.mu.Unlock()
	if latest != nil && (latest.Status == "running" || latest.Status == "waiting_user" || time.Since(latest.UpdatedAt) < 5*time.Minute) {
		st.ActiveSession = latest
	}
	return st
}

func (m *CLIAuthManager) detectNativeAuth(spec CLIAuthSpec) (bool, string, string) {
	home := m.HomeDir
	if home == "" {
		home, _ = os.UserHomeDir()
	}

	// 1. Check native official CLI auth files first
	switch spec.ID {
	case "agy":
		for _, rel := range []string{
			filepath.Join(".gemini", "antigravity-cli", "oauth_creds.json"),
			filepath.Join(".gemini", "antigravity-cli", "google_accounts.json"),
			filepath.Join(".gemini", "antigravity-cli", "credentials.json"),
			filepath.Join(".gemini", "antigravity-cli", "auth.json"),
			filepath.Join(".gemini", "antigravity", "oauth_creds.json"),
			filepath.Join(".gemini", "antigravity", "credentials.json"),
		} {
			p := filepath.Join(home, rel)
			if ok, hint := inspectJSONAuthFile(p, []string{"access_token", "refresh_token", "active", "token", "oauth_token", "email", "account"}); ok {
				return true, "oauth", firstNonEmpty(hint, "~/"+filepath.ToSlash(rel))
			}
		}
		for _, rel := range []string{
			filepath.Join(".gemini", "antigravity-cli", "antigravity-oauth-token"),
			filepath.Join(".gemini", "antigravity-cli", "jetski_state.pbtxt"),
			filepath.Join(".gemini", "antigravity-cli", "oauth_token"),
			filepath.Join(".gemini", "antigravity-cli", "user_settings.pb"),
		} {
			p := filepath.Join(home, rel)
			if fi, err := os.Stat(p); err == nil && !fi.IsDir() && fi.Size() > 0 {
				return true, "oauth", "~/" + filepath.ToSlash(rel)
			}
		}
	case "codex":
		p := filepath.Join(home, ".codex", "auth.json")
		if ok, hint := inspectJSONAuthFile(p, []string{"tokens", "access_token", "OPENAI_API_KEY", "auth_mode"}); ok {
			return true, "oauth", firstNonEmpty(hint, "~/.codex/auth.json")
		}
	case "claude":
		for _, rel := range []string{
			filepath.Join(".claude", ".credentials.json"),
			filepath.Join(".claude", "credentials.json"),
		} {
			p := filepath.Join(home, rel)
			if ok, hint := inspectJSONAuthFile(p, []string{"claudeAiOauth", "oauthAccount", "accessToken", "access_token"}); ok {
				return true, "oauth", firstNonEmpty(hint, "~/"+filepath.ToSlash(rel))
			}
		}
		if ok, hint := inspectJSONAuthFile(filepath.Join(home, ".claude.json"), []string{"oauthAccount", "primaryApiKey"}); ok {
			return true, "oauth", firstNonEmpty(hint, "~/.claude.json")
		}
	case "grok":
		for _, rel := range []string{
			filepath.Join(".grok", "auth.json"),
			filepath.Join(".grok", "user-settings.json"),
		} {
			p := filepath.Join(home, rel)
			if ok, hint := inspectGrokAuthFile(p); ok {
				return true, "oauth", firstNonEmpty(hint, "~/"+filepath.ToSlash(rel))
			}
		}
	case "pi":
		if ok, hint := inspectPiAuthFile(filepath.Join(home, ".pi", "agent", "auth.json")); ok {
			return true, "oauth", firstNonEmpty(hint, "~/.pi/agent/auth.json")
		}
		if ok, hint := inspectPiAuthFile(filepath.Join(home, ".pi", "agent", "models.json")); ok {
			return true, "api_key", firstNonEmpty(hint, "~/.pi/agent/models.json")
		}
	}

	// 2. Check saved encrypted OAuth token / API key in Host Vault
	if m.vault != nil {
		if spec.VaultTokenKey != "" && m.vault.Has(spec.VaultTokenKey) {
			return true, "oauth_token", spec.OAuthTokenEnv + "（已加密托管）"
		}
		if spec.VaultAPIKeyKey != "" && m.vault.Has(spec.VaultAPIKeyKey) {
			return true, "api_key", spec.APIKeyEnv + "（已加密托管）"
		}
	}

	// 3. Check process environment variables
	if spec.OAuthTokenEnv != "" && strings.TrimSpace(os.Getenv(spec.OAuthTokenEnv)) != "" {
		return true, "oauth_token", "环境变量 " + spec.OAuthTokenEnv
	}
	if spec.APIKeyEnv != "" && strings.TrimSpace(os.Getenv(spec.APIKeyEnv)) != "" {
		return true, "api_key", "环境变量 " + spec.APIKeyEnv
	}
	return false, "", ""
}

func inspectJSONAuthFile(path string, keys []string) (bool, string) {
	raw, err := os.ReadFile(path)
	if err != nil || len(bytes.TrimSpace(raw)) < 2 {
		return false, ""
	}
	var obj map[string]any
	if json.Unmarshal(raw, &obj) != nil || len(obj) == 0 {
		return false, ""
	}
	matched := false
	for _, k := range keys {
		v, ok := obj[k]
		if !ok || v == nil {
			continue
		}
		switch t := v.(type) {
		case string:
			if strings.TrimSpace(t) != "" {
				matched = true
			}
		case map[string]any:
			if len(t) > 0 {
				matched = true
			}
		default:
			matched = true
		}
	}
	if !matched {
		return false, ""
	}
	// Extract non-sensitive display hint (email/account) if present
	if s, ok := obj["email"].(string); ok && s != "" {
		return true, s
	}
	if s, ok := obj["active"].(string); ok && s != "" {
		return true, s
	}
	if acct, ok := obj["oauthAccount"].(map[string]any); ok {
		if s, ok := acct["emailAddress"].(string); ok && s != "" {
			return true, s
		}
	}
	return true, ""
}

// inspectGrokAuthFile detects both standard top-level token fields and official Grok CLI's
// issuer-keyed ~/.grok/auth.json format (e.g. {"https://accounts.x.ai/sign-in": {"key": "..."}}).
func inspectGrokAuthFile(path string) (bool, string) {
	if ok, hint := inspectJSONAuthFile(path, []string{"access_token", "token", "key", "apiKey", "api_key", "refresh_token"}); ok {
		return true, hint
	}
	raw, err := os.ReadFile(path)
	if err != nil || len(bytes.TrimSpace(raw)) < 2 {
		return false, ""
	}
	var obj map[string]any
	if json.Unmarshal(raw, &obj) != nil || len(obj) == 0 {
		return false, ""
	}
	for k, v := range obj {
		m, ok := v.(map[string]any)
		if !ok || len(m) == 0 {
			continue
		}
		for _, field := range []string{"key", "access_token", "token", "refresh_token", "apiKey", "api_key"} {
			if s, ok := m[field].(string); ok && strings.TrimSpace(s) != "" {
				if email, ok := m["email"].(string); ok && strings.TrimSpace(email) != "" {
					return true, strings.TrimSpace(email)
				}
				if strings.HasPrefix(k, "https://") {
					return true, "xAI OAuth"
				}
				return true, ""
			}
		}
	}
	return false, ""
}

// inspectPiAuthFile detects credentials configured in ~/.pi/agent/auth.json or models.json.
func inspectPiAuthFile(path string) (bool, string) {
	raw, err := os.ReadFile(path)
	if err != nil || len(bytes.TrimSpace(raw)) < 2 {
		return false, ""
	}
	var obj map[string]any
	if json.Unmarshal(raw, &obj) != nil || len(obj) == 0 {
		return false, ""
	}
	// models.json uses {"providers": {...}}
	target := obj
	if provs, ok := obj["providers"].(map[string]any); ok && len(provs) > 0 {
		target = provs
	}
	var names []string
	for k, v := range target {
		if v == nil || strings.HasPrefix(k, "$") {
			continue
		}
		switch t := v.(type) {
		case map[string]any:
			if len(t) > 0 {
				names = append(names, k)
			}
		case string:
			if strings.TrimSpace(t) != "" {
				names = append(names, k)
			}
		}
	}
	if len(names) == 0 {
		return false, ""
	}
	if len(names) > 3 {
		return true, fmt.Sprintf("%s 等 %d 个渠道", strings.Join(names[:3], ", "), len(names))
	}
	return true, strings.Join(names, ", ")
}

// StartLogin launches an official CLI headless login session (device-auth or OAuth URL bridge).
func (m *CLIAuthManager) StartLogin(ctx context.Context, cliID, mode string) (*CLIAuthSessionView, error) {
	spec, ok := findCLIAuthSpec(cliID)
	if !ok {
		return nil, fmt.Errorf("不支持的官方 CLI：%s（支持 claude / codex / agy / grok / pi）", cliID)
	}
	exe, err := m.resolveBinary(spec)
	if err != nil {
		return nil, err
	}

	mode = strings.ToLower(strings.TrimSpace(mode))
	if mode == "" || mode == "auto" {
		if spec.SupportsDeviceAuth {
			mode = "device"
		} else {
			mode = "oauth"
		}
	}
	if mode == "device" && !spec.SupportsDeviceAuth {
		mode = "oauth"
	}

	// Cancel any previous running session for this CLI
	m.cancelCLI(spec.ID)

	sid := "cliauth_" + randomHexID(6)
	sctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	if ctx != nil && ctx.Err() != nil {
		cancel()
		return nil, ctx.Err()
	}

	// Create BROWSER interceptor script so headless CLIs capture the exact OAuth URL instead of failing xdg-open
	browserFile := filepath.Join(os.TempDir(), fmt.Sprintf("frog-cli-url-%s.txt", sid))
	scriptFile := filepath.Join(os.TempDir(), fmt.Sprintf("frog-browser-%s.sh", sid))
	if runtime.GOOS != "windows" {
		scriptBody := fmt.Sprintf("#!/bin/sh\nprintf '%%s\\n' \"$1\" >> %q\nexit 0\n", browserFile)
		_ = os.WriteFile(scriptFile, []byte(scriptBody), 0o700)
	}

	cmdArgs, inputPrompt := buildLoginCommand(spec.ID, mode)
	cmd := m.buildExecCommand(sctx, exe, cmdArgs, mode == "oauth")
	cmd.Env = buildAuthChildEnv(exe, m.HomeDir, scriptFile)

	stdinPipe, err := cmd.StdinPipe()
	if err != nil {
		cancel()
		cleanupTempFiles(browserFile, scriptFile)
		return nil, err
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		cancel()
		cleanupTempFiles(browserFile, scriptFile)
		return nil, err
	}
	stderrPipe, err := cmd.StderrPipe()
	if err != nil {
		cancel()
		cleanupTempFiles(browserFile, scriptFile)
		return nil, err
	}

	if err := cmd.Start(); err != nil {
		cancel()
		cleanupTempFiles(browserFile, scriptFile)
		return nil, fmt.Errorf("启动 %s 登录失败：%w", spec.Name, err)
	}

	now := time.Now()
	sess := &cliAuthSession{
		view: CLIAuthSessionView{
			ID:                 sid,
			CLI:                spec.ID,
			Mode:               mode,
			Status:             "running",
			NeedsInput:         mode == "oauth",
			InputPrompt:        inputPrompt,
			CanOpenHostBrowser: hostSupportsDesktopBrowser(),
			CreatedAt:          now,
			UpdatedAt:          now,
		},
		cancel:      cancel,
		stdin:       stdinPipe,
		browserFile: browserFile,
		scriptFile:  scriptFile,
		done:        make(chan struct{}),
	}

	m.mu.Lock()
	m.sessions[sid] = sess
	m.mu.Unlock()

	go m.watchBrowserFile(sctx, sess, browserFile)
	go m.pumpOutput(sess, stdoutPipe)
	go m.pumpOutput(sess, stderrPipe)
	go func() {
		defer close(sess.done)
		defer cleanupTempFiles(browserFile, scriptFile)
		err := cmd.Wait()
		sess.mu.Lock()
		defer sess.mu.Unlock()
		if sess.view.Status == "cancelled" {
			return
		}
		sess.view.UpdatedAt = time.Now()
		if err == nil {
			sess.view.Status = "succeeded"
			sess.view.NeedsInput = false
			sess.view.Error = ""
		} else {
			// Check whether native auth actually succeeded despite non-zero exit (e.g. interactive exit)
			if ok, _, _ := m.detectNativeAuth(spec); ok && sess.view.AuthURL != "" {
				sess.view.Status = "succeeded"
				sess.view.NeedsInput = false
				sess.view.Error = ""
			} else {
				sess.view.Status = "failed"
				sess.view.NeedsInput = false
				sess.view.Error = err.Error()
			}
		}
	}()

	// Wait briefly so both device code & auth URL are captured in the initial response whenever possible.
	deadline := time.Now().Add(2200 * time.Millisecond)
	var partialSince time.Time
	for time.Now().Before(deadline) {
		sess.mu.Lock()
		hasURL := sess.view.AuthURL != ""
		hasCode := sess.view.UserCode != ""
		finished := sess.view.Status != "running" && sess.view.Status != "waiting_user"
		snap := sess.view
		sess.mu.Unlock()
		if finished {
			return &snap, nil
		}
		if mode == "device" {
			if hasURL && hasCode {
				return &snap, nil
			}
			if hasURL || hasCode {
				if partialSince.IsZero() {
					partialSince = time.Now()
				} else if time.Since(partialSince) >= 400*time.Millisecond {
					return &snap, nil
				}
			}
		} else if hasURL {
			return &snap, nil
		}
		time.Sleep(100 * time.Millisecond)
	}

	sess.mu.Lock()
	snap := sess.view
	sess.mu.Unlock()
	return &snap, nil
}

func buildLoginCommand(cliID, mode string) ([]string, string) {
	switch cliID {
	case "agy":
		return []string{"login", "--no-browser"}, "在手机浏览器完成 Antigravity (Google) 登录后，复制页面给出的授权码或完整回调 URL 粘贴到下方即可完成登录。"
	case "codex":
		if mode == "device" {
			return []string{"login", "--device-auth"}, ""
		}
		return []string{"login"}, "在手机浏览器完成 OpenAI 登录后，如果页面跳转到无法打开的 http://localhost:1455/auth/callback?...，请复制地址栏完整 URL 粘贴到下方由主机自动完成回调。"
	case "claude":
		return []string{"auth", "login"}, "在手机浏览器完成 Anthropic 登录后，复制页面给出的授权码（或打不开的 http://localhost:xxxx/... 回调 URL）粘贴到下方。"
	case "grok":
		if mode == "device" {
			return []string{"login", "--device-auth"}, ""
		}
		return []string{"login", "--oauth"}, "在手机浏览器完成 xAI 登录后，会跳转到打不开的 http://127.0.0.1:xxxx/callback?... 页面，复制地址栏完整 URL 粘贴到下方即可完成登录。"
	case "pi":
		return []string{"auth", "login"}, "请在主机终端中选择 Provider 并完成登录。"
	default:
		return []string{"login"}, "请粘贴授权码或 localhost 回调地址。"
	}
}

func (m *CLIAuthManager) buildExecCommand(ctx context.Context, exe string, args []string, preferPTY bool) *exec.Cmd {
	if m.ExecCommandFn != nil {
		return m.ExecCommandFn(ctx, exe, args...)
	}
	// On Unix headless hosts, wrapping OAuth login commands in `script` allocates a PTY so
	// interactive CLIs (claude/agy) print their OAuth URL and accept pasted codes cleanly.
	if preferPTY && runtime.GOOS != "windows" {
		if scriptBin, err := exec.LookPath("script"); err == nil {
			if runtime.GOOS == "linux" {
				quoted := shellJoin(append([]string{exe}, args...))
				return exec.CommandContext(ctx, scriptBin, "-qefc", quoted, "/dev/null")
			}
			if runtime.GOOS == "darwin" {
				all := append([]string{"-q", "/dev/null", exe}, args...)
				return exec.CommandContext(ctx, scriptBin, all...)
			}
		}
	}
	cmd := exec.CommandContext(ctx, exe, args...)
	procutil.HideWindow(cmd)
	return cmd
}

func buildAuthChildEnv(exePath, homeDir, browserScript string) []string {
	drop := map[string]bool{
		"FROGBOT_MASTER_KEY": true,
		"FROGBOT_API_KEY":    true,
		"FROGBOT_PASSWORD":   true,
	}
	var out []string
	hasHome := false
	for _, kv := range os.Environ() {
		k, _, ok := strings.Cut(kv, "=")
		if !ok || drop[k] {
			continue
		}
		if k == "BROWSER" || k == "NO_BROWSER" {
			continue
		}
		if k == "HOME" {
			hasHome = true
		}
		out = append(out, kv)
	}
	if !hasHome && homeDir != "" {
		out = append(out, "HOME="+homeDir)
	}
	if browserScript != "" && runtime.GOOS != "windows" {
		out = append(out, "BROWSER="+browserScript)
	}
	out = append(out, "TERM=xterm-256color")
	if exePath != "" {
		dir := filepath.Dir(exePath)
		out = append(out, "PATH="+dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	}
	return out
}

func (m *CLIAuthManager) watchBrowserFile(ctx context.Context, sess *cliAuthSession, path string) {
	tk := time.NewTicker(200 * time.Millisecond)
	defer tk.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-sess.done:
			return
		case <-tk.C:
			raw, err := os.ReadFile(path)
			if err != nil || len(raw) == 0 {
				continue
			}
			for _, line := range strings.Split(string(raw), "\n") {
				u := strings.TrimSpace(line)
				if strings.HasPrefix(u, "https://") || strings.HasPrefix(u, "http://") {
					sess.mu.Lock()
					if sess.view.AuthURL == "" {
						sess.view.AuthURL = u
						if sess.view.Status == "running" {
							sess.view.Status = "waiting_user"
						}
						sess.view.UpdatedAt = time.Now()
					}
					sess.mu.Unlock()
					return
				}
			}
		}
	}
}

var (
	ansiRe       = regexp.MustCompile(`\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)`)
	urlRe        = regexp.MustCompile(`https?://[^\s"'<>()]+`)
	deviceCodeRe = regexp.MustCompile(`\b([A-Z0-9]{4,5}-[A-Z0-9]{4,5})\b`)
)

func stripANSI(s string) string {
	return ansiRe.ReplaceAllString(s, "")
}

func parseAuthOutputLine(clean string) (authURL, userCode string) {
	if m := urlRe.FindString(clean); m != "" {
		u := strings.TrimRight(m, ".,;:!?])")
		// Ignore generic docs/status URLs when looking for login/auth URLs
		lower := strings.ToLower(u)
		if strings.Contains(lower, "auth") || strings.Contains(lower, "oauth") ||
			strings.Contains(lower, "login") || strings.Contains(lower, "device") ||
			strings.Contains(lower, "accounts.google.com") || strings.Contains(lower, "claude.ai") ||
			strings.Contains(lower, "claude.com") || strings.Contains(lower, "antigravity.google") ||
			strings.Contains(lower, "anthropic.com") || strings.Contains(lower, "openai.com") ||
			strings.Contains(lower, "x.ai") || strings.Contains(lower, "grok.com") {
			authURL = u
		}
	}
	if m := deviceCodeRe.FindStringSubmatch(clean); len(m) == 2 {
		// Filter out ISO years like 2026-1127 if purely numeric
		cand := m[1]
		hasLetter := false
		for _, r := range cand {
			if r >= 'A' && r <= 'Z' {
				hasLetter = true
				break
			}
		}
		if hasLetter {
			userCode = cand
		}
	}
	if userCode == "" && authURL != "" {
		if parsed, err := url.Parse(authURL); err == nil {
			if qc := strings.TrimSpace(parsed.Query().Get("user_code")); qc != "" {
				userCode = qc
			}
		}
	}
	return authURL, userCode
}

func lineRequestsTerminalInput(clean string) bool {
	lower := strings.ToLower(clean)
	return strings.Contains(lower, "paste the url") ||
		strings.Contains(lower, "paste code") ||
		strings.Contains(lower, "paste the authorization code") ||
		strings.Contains(lower, "enter authorization code") ||
		strings.Contains(lower, "enter verification code") ||
		strings.Contains(lower, "enter the code")
}

func (m *CLIAuthManager) pumpOutput(sess *cliAuthSession, r io.Reader) {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 4096), 256*1024)
	for sc.Scan() {
		clean := strings.TrimSpace(stripANSI(sc.Text()))
		if clean == "" {
			continue
		}
		u, code := parseAuthOutputLine(clean)
		wantsInput := lineRequestsTerminalInput(clean)
		sess.mu.Lock()
		if sess.view.Output != "" {
			sess.view.Output += "\n"
		}
		sess.view.Output += clean
		if len(sess.view.Output) > 4000 {
			sess.view.Output = sess.view.Output[len(sess.view.Output)-4000:]
		}
		if u != "" && sess.view.AuthURL == "" {
			sess.view.AuthURL = u
			if sess.view.Status == "running" {
				sess.view.Status = "waiting_user"
			}
		}
		if code != "" && sess.view.UserCode == "" {
			sess.view.UserCode = code
			if sess.view.Status == "running" {
				sess.view.Status = "waiting_user"
			}
		}
		if wantsInput {
			sess.view.NeedsInput = true
			if sess.view.InputPrompt == "" {
				sess.view.InputPrompt = "请粘贴浏览器显示的授权码或回调链接并提交。"
			}
		}
		sess.view.UpdatedAt = time.Now()
		sess.mu.Unlock()
	}
}

// GetSession returns the latest snapshot of an interactive login session.
func (m *CLIAuthManager) GetSession(sessionID string) (*CLIAuthSessionView, bool) {
	m.mu.Lock()
	sess := m.sessions[sessionID]
	m.mu.Unlock()
	if sess == nil {
		return nil, false
	}
	sess.mu.Lock()
	snap := sess.view
	sess.mu.Unlock()
	return &snap, true
}

// SubmitInput accepts EITHER:
//  1. A pasted `http://localhost:<port>/...` or `http://127.0.0.1:<port>/...` OAuth callback URL
//     copied from iOS Safari -> strictly validated as loopback and replayed directly on the VPS!
//  2. A raw authorization code (e.g. Claude Code code-paste flow) -> fed directly into CLI stdin.
func (m *CLIAuthManager) SubmitInput(ctx context.Context, sessionID, rawInput string) (*CLIAuthSessionView, error) {
	rawInput = strings.TrimSpace(rawInput)
	if rawInput == "" {
		return nil, errors.New("请输入授权码或浏览器回调链接")
	}

	m.mu.Lock()
	sess := m.sessions[sessionID]
	m.mu.Unlock()
	if sess == nil {
		return nil, errors.New("登录会话不存在或已过期，请重新发起登录")
	}

	if loopbackURL, isCallback, err := normalizeLoopbackCallbackURL(rawInput); isCallback {
		if err == nil {
			client := m.CallbackHTTPClient
			if client == nil {
				client = &http.Client{Timeout: 12 * time.Second}
			}
			req, reqErr := http.NewRequestWithContext(ctx, http.MethodGet, loopbackURL, nil)
			if reqErr != nil {
				return nil, fmt.Errorf("构造本机回调请求失败：%w", reqErr)
			}
			resp, doErr := client.Do(req)
			if doErr == nil {
				_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
				_ = resp.Body.Close()

				sess.mu.Lock()
				sess.view.Output += fmt.Sprintf("\n[Frog] 已在本机回放 OAuth 回调（HTTP %d），等待官方 CLI 完成凭证落盘…", resp.StatusCode)
				sess.view.UpdatedAt = time.Now()
				sess.mu.Unlock()

				select {
				case <-sess.done:
				case <-time.After(1200 * time.Millisecond):
				}
				sess.mu.Lock()
				snap := sess.view
				sess.mu.Unlock()
				return &snap, nil
			}
			// If loopback listener didn't accept or CLI expects the callback URL on stdin (e.g. grok --oauth),
			// fall back to feeding the raw URL into stdin if the session is still alive.
			sess.mu.Lock()
			hasStdin := sess.stdin != nil && (sess.view.Status == "running" || sess.view.Status == "waiting_user")
			sess.mu.Unlock()
			if !hasStdin {
				return nil, fmt.Errorf("本机回放 OAuth 回调失败（请确认登录会话仍在进行中）：%w", doErr)
			}
		} else if !isOfficialStdinCallbackURL(rawInput) {
			return nil, err
		}
	}

	// Otherwise write pasted authorization code directly into the running official CLI stdin
	sess.mu.Lock()
	stdin := sess.stdin
	status := sess.view.Status
	sess.mu.Unlock()
	if status != "running" && status != "waiting_user" {
		return nil, errors.New("该登录会话已结束，请重新发起")
	}
	if stdin == nil {
		return nil, errors.New("当前登录会话不支持交互输入")
	}
	if _, err := io.WriteString(stdin, rawInput+"\n"); err != nil {
		return nil, fmt.Errorf("向官方 CLI 写入授权码失败：%w", err)
	}
	sess.mu.Lock()
	sess.view.Output += "\n[Frog] 已将授权码提交给官方 CLI，正在校验…"
	sess.view.UpdatedAt = time.Now()
	sess.mu.Unlock()

	select {
	case <-sess.done:
	case <-time.After(1000 * time.Millisecond):
	}
	sess.mu.Lock()
	snap := sess.view
	sess.mu.Unlock()
	return &snap, nil
}

// normalizeLoopbackCallbackURL strictly verifies that a pasted callback URL targets ONLY
// http://localhost:<port>/... or http://127.0.0.1:<port>/... (preventing any SSRF!).
func normalizeLoopbackCallbackURL(raw string) (normalized string, isURL bool, err error) {
	lower := strings.ToLower(strings.TrimSpace(raw))
	if !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://") {
		return "", false, nil
	}
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return "", true, fmt.Errorf("回调链接格式无效：%w", err)
	}
	if strings.ToLower(u.Scheme) != "http" {
		return "", true, errors.New("仅允许回放本机 http://localhost 或 http://127.0.0.1 回调链接")
	}
	host, port, err := net.SplitHostPort(u.Host)
	if err != nil || port == "" {
		return "", true, errors.New("本机回调链接缺少端口号")
	}
	h := strings.ToLower(strings.TrimSpace(host))
	if h != "localhost" && h != "127.0.0.1" && h != "::1" {
		return "", true, errors.New("安全拦截：回调链接只能指向 localhost / 127.0.0.1")
	}
	u.Host = net.JoinHostPort("127.0.0.1", port)
	return u.String(), true, nil
}

// isOfficialStdinCallbackURL allows pasting known official HTTPS callback URLs (such as
// `agy login --no-browser` -> https://antigravity.google/oauth-callback?code=...) directly into
// the CLI's stdin WITHOUT making any outbound HTTP request from the host.
func isOfficialStdinCallbackURL(raw string) bool {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || strings.ToLower(u.Scheme) != "https" {
		return false
	}
	host := strings.ToLower(u.Hostname())
	allowed := []string{
		"antigravity.google",
		"platform.claude.com",
		"claude.ai",
		"claude.com",
		"console.anthropic.com",
		"accounts.google.com",
		"auth.x.ai",
		"accounts.x.ai",
		"auth.openai.com",
		"chatgpt.com",
	}
	for _, h := range allowed {
		if host == h || strings.HasSuffix(host, "."+h) {
			return true
		}
	}
	return false
}

// OpenHostBrowser opens the session's captured official authorization URL in the host's own
// desktop browser (e.g. macOS/Windows local host), useful when the mobile device cannot directly
// reach the OAuth provider or the user is already signed in on the host computer.
func (m *CLIAuthManager) OpenHostBrowser(sessionID string) error {
	if !hostSupportsDesktopBrowser() {
		return errors.New("当前主机没有桌面浏览器环境，请在手机或电脑浏览器中打开授权链接")
	}
	m.mu.Lock()
	sess := m.sessions[sessionID]
	m.mu.Unlock()
	if sess == nil {
		return errors.New("登录会话不存在或已过期，请重新发起登录")
	}
	sess.mu.Lock()
	rawURL := strings.TrimSpace(sess.view.AuthURL)
	status := sess.view.Status
	sess.mu.Unlock()
	if status != "running" && status != "waiting_user" {
		return errors.New("该登录会话已结束，请重新发起")
	}
	if rawURL == "" {
		return errors.New("尚未获取到官方授权链接，请稍后再试")
	}
	u, err := url.Parse(rawURL)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") {
		return errors.New("授权链接格式无效")
	}
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", rawURL)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", rawURL)
		procutil.HideWindow(cmd)
	default:
		cmd = exec.Command("xdg-open", rawURL)
	}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("在主机浏览器打开失败：%w", err)
	}
	go func() { _ = cmd.Wait() }()
	sess.mu.Lock()
	sess.view.Output += "\n[Frog] 已在主机浏览器打开官方授权页"
	sess.view.UpdatedAt = time.Now()
	sess.mu.Unlock()
	return nil
}

func hostSupportsDesktopBrowser() bool {
	switch runtime.GOOS {
	case "darwin", "windows":
		return true
	default:
		if strings.TrimSpace(os.Getenv("DISPLAY")) == "" && strings.TrimSpace(os.Getenv("WAYLAND_DISPLAY")) == "" {
			return false
		}
		_, err := exec.LookPath("xdg-open")
		return err == nil
	}
}

// CancelSession terminates an active CLI login session.
func (m *CLIAuthManager) CancelSession(sessionID string) error {
	m.mu.Lock()
	sess := m.sessions[sessionID]
	m.mu.Unlock()
	if sess == nil {
		return nil
	}
	sess.mu.Lock()
	sess.view.Status = "cancelled"
	sess.view.NeedsInput = false
	sess.view.UpdatedAt = time.Now()
	cancel := sess.cancel
	sess.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	return nil
}

func (m *CLIAuthManager) cancelCLI(cliID string) {
	m.mu.Lock()
	var toCancel []*cliAuthSession
	for _, s := range m.sessions {
		s.mu.Lock()
		if s.view.CLI == cliID && (s.view.Status == "running" || s.view.Status == "waiting_user") {
			toCancel = append(toCancel, s)
		}
		s.mu.Unlock()
	}
	m.mu.Unlock()
	for _, s := range toCancel {
		s.mu.Lock()
		s.view.Status = "cancelled"
		cancel := s.cancel
		s.mu.Unlock()
		if cancel != nil {
			cancel()
		}
	}
}

// SaveCredential stores an official CLI OAuth token (e.g. `claude setup-token`) or official API Key
// into the host's encrypted blind vault, automatically injected when Frog Bot runs that official CLI.
func (m *CLIAuthManager) SaveCredential(cliID, kind, value string) (*CLIAuthStatus, error) {
	spec, ok := findCLIAuthSpec(cliID)
	if !ok {
		return nil, fmt.Errorf("不支持的官方 CLI：%s", cliID)
	}
	value = strings.TrimSpace(value)
	if value == "" {
		return nil, errors.New("凭证内容不能为空")
	}
	if m.vault == nil {
		return nil, errors.New("宿主加密密钥库未初始化")
	}
	kind = strings.ToLower(strings.TrimSpace(kind))
	if kind == "" {
		if spec.SupportsOAuthToken && strings.HasPrefix(value, "sk-ant-oat") {
			kind = "oauth_token"
		} else {
			kind = "api_key"
		}
	}

	var vaultKey, desc string
	switch kind {
	case "oauth_token":
		if !spec.SupportsOAuthToken || spec.VaultTokenKey == "" {
			return nil, fmt.Errorf("%s 不支持直接导入 OAuth Token，请改用设备码/OAuth 登录或 API Key", spec.Name)
		}
		vaultKey = spec.VaultTokenKey
		desc = fmt.Sprintf("%s 官方长效 OAuth Token（%s）", spec.Name, spec.OAuthTokenEnv)
	case "api_key":
		if spec.VaultAPIKeyKey == "" || spec.APIKeyEnv == "" {
			return nil, fmt.Errorf("%s 不支持 API Key 登录，请使用官方 OAuth 链接登录或在本机终端自行完成登录", spec.Name)
		}
		vaultKey = spec.VaultAPIKeyKey
		desc = fmt.Sprintf("%s 官方 API Key（%s）", spec.Name, spec.APIKeyEnv)
	default:
		return nil, fmt.Errorf("不支持的凭证类型：%s", kind)
	}

	if err := m.vault.Set(vaultKey, value, desc, nil); err != nil {
		return nil, err
	}

	// Best-effort: for Codex API Key, also write native `~/.codex/auth.json` via `codex login --with-api-key` if installed
	if spec.ID == "codex" && kind == "api_key" {
		if exe, err := m.resolveBinary(spec); err == nil && exe != "" && m.ExecCommandFn == nil {
			ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
			cmd := exec.CommandContext(ctx, exe, "login", "--with-api-key")
			procutil.HideWindow(cmd)
			cmd.Stdin = strings.NewReader(value + "\n")
			cmd.Env = buildAuthChildEnv(exe, m.HomeDir, "")
			_ = cmd.Run()
			cancel()
		}
	}

	st := m.statusFor(spec)
	return &st, nil
}

// Logout clears saved vault credentials for the official CLI and optionally invokes official logout / clears native files.
func (m *CLIAuthManager) Logout(cliID string, clearNative bool) (*CLIAuthStatus, error) {
	spec, ok := findCLIAuthSpec(cliID)
	if !ok {
		return nil, fmt.Errorf("不支持的官方 CLI：%s", cliID)
	}
	m.cancelCLI(spec.ID)
	if m.vault != nil {
		if spec.VaultTokenKey != "" {
			_ = m.vault.Delete(spec.VaultTokenKey)
		}
		if spec.VaultAPIKeyKey != "" {
			_ = m.vault.Delete(spec.VaultAPIKeyKey)
		}
	}
	if clearNative {
		home := m.HomeDir
		if home == "" {
			home, _ = os.UserHomeDir()
		}
		switch spec.ID {
		case "agy":
			_ = os.Remove(filepath.Join(home, ".gemini", "antigravity-cli", "antigravity-oauth-token"))
			_ = os.Remove(filepath.Join(home, ".gemini", "antigravity-cli", "oauth_creds.json"))
			_ = os.Remove(filepath.Join(home, ".gemini", "antigravity-cli", "google_accounts.json"))
			_ = os.Remove(filepath.Join(home, ".gemini", "antigravity-cli", "credentials.json"))
			_ = os.Remove(filepath.Join(home, ".gemini", "antigravity-cli", "auth.json"))
		case "codex":
			_ = os.Remove(filepath.Join(home, ".codex", "auth.json"))
		case "claude":
			_ = os.Remove(filepath.Join(home, ".claude", ".credentials.json"))
			_ = os.Remove(filepath.Join(home, ".claude", "credentials.json"))
		case "grok":
			_ = os.Remove(filepath.Join(home, ".grok", "auth.json"))
		case "pi":
			_ = os.Remove(filepath.Join(home, ".pi", "agent", "auth.json"))
		}
	}
	st := m.statusFor(spec)
	return &st, nil
}

func cleanupTempFiles(paths ...string) {
	for _, p := range paths {
		if p != "" {
			_ = os.Remove(p)
		}
	}
}

func randomHexID(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func shellJoin(args []string) string {
	out := make([]string, len(args))
	for i, a := range args {
		out[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
	}
	return strings.Join(out, " ")
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return v
		}
	}
	return ""
}
