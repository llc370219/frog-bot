package agy

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"frogbot/internal/procutil"
)

// AgentCLIView 描述本机/宿主环境上探测到的一个 Agent CLI。
type AgentCLIView struct {
	ID           string        `json:"id"`
	Name         string        `json:"name"`
	Installed    bool          `json:"installed"`
	Path         string        `json:"path,omitempty"`
	Version      string        `json:"version,omitempty"`
	Modes        []ModeOption  `json:"modes,omitempty"`
	Models       []ModelOption `json:"models,omitempty"`
	Efforts      []string      `json:"efforts,omitempty"`
	DefaultMode  string        `json:"default_mode,omitempty"`
	DefaultModel string        `json:"default_model,omitempty"`
}

type agentSpec struct {
	ID           string
	Name         string
	BinNames     []string
	EnvOverride  string
	Protocol     string // "acp" | "claude" | "codex" | "pi"
	ACPArgs      []string
	DefaultMode  string
	DefaultModel string
	Modes        []ModeOption
	Models       []ModelOption
	Efforts      []string
}

var agentCatalog = []agentSpec{
	{
		ID:          "agy",
		Name:        "Antigravity",
		BinNames:    []string{"agy", "antigravity"},
		EnvOverride: "FROGBOT_AGY_BIN",
		Protocol:    "acp",
		ACPArgs:     []string{"acp"},
		DefaultMode: "auto",
		Modes:       defaultModes,
		Efforts:     []string{"low", "medium", "high", "xhigh", "max"},
	},
	{
		ID:          "claude",
		Name:        "Claude Code",
		BinNames:    []string{"claude"},
		EnvOverride: "FROGBOT_CLAUDE_BIN",
		Protocol:    "claude",
		DefaultMode: "bypassPermissions",
		Modes: []ModeOption{
			{ID: "bypassPermissions", Name: "Auto（自动执行）"},
			{ID: "acceptEdits", Name: "Accept Edits（自动改文件）"},
			{ID: "plan", Name: "Plan（先规划）"},
			{ID: "default", Name: "Default（按需确认）"},
		},
		Models: []ModelOption{
			{ID: "default", Name: "默认模型"},
			{ID: "sonnet", Name: "Claude Sonnet"},
			{ID: "opus", Name: "Claude Opus"},
			{ID: "haiku", Name: "Claude Haiku"},
		},
		Efforts:      []string{"low", "medium", "high", "xhigh", "max"},
		DefaultModel: "default",
	},
	{
		ID:          "codex",
		Name:        "Codex",
		BinNames:    []string{"codex"},
		EnvOverride: "FROGBOT_CODEX_BIN",
		Protocol:    "codex",
		DefaultMode: "auto",
		Modes: []ModeOption{
			{ID: "auto", Name: "Auto（工作区自动）"},
			{ID: "full-access", Name: "Full Access（全权限）"},
			{ID: "on-request", Name: "On Request（按需确认）"},
		},
		Models: []ModelOption{
			{ID: "default", Name: "默认模型"},
			{ID: "gpt-5.3-codex", Name: "GPT-5.3 Codex"},
			{ID: "gpt-5.4", Name: "GPT-5.4"},
			{ID: "o4-mini", Name: "o4-mini"},
		},
		Efforts:      []string{"low", "medium", "high"},
		DefaultModel: "default",
	},
	{
		ID:          "pi",
		Name:        "Pi",
		BinNames:    []string{"pi"},
		EnvOverride: "FROGBOT_PI_BIN",
		Protocol:    "pi",
		DefaultMode: "auto",
		Modes: []ModeOption{
			{ID: "auto", Name: "Auto（自动执行）"},
		},
		Models: []ModelOption{
			{ID: "default", Name: "默认模型"},
		},
		Efforts:      []string{"low", "medium", "high", "xhigh", "max"},
		DefaultModel: "default",
	},
	{
		ID:          "gemini",
		Name:        "Gemini CLI",
		BinNames:    []string{"gemini"},
		EnvOverride: "FROGBOT_GEMINI_BIN",
		Protocol:    "acp",
		ACPArgs:     []string{"--experimental-acp"},
		DefaultMode: "auto",
		Modes:       defaultModes,
		Models: []ModelOption{
			{ID: "default", Name: "默认模型"},
			{ID: "gemini-2.5-pro", Name: "Gemini 2.5 Pro"},
			{ID: "gemini-2.5-flash", Name: "Gemini 2.5 Flash"},
		},
		DefaultModel: "default",
	},
	{
		ID:          "opencode",
		Name:        "OpenCode",
		BinNames:    []string{"opencode"},
		EnvOverride: "FROGBOT_OPENCODE_BIN",
		Protocol:    "acp",
		ACPArgs:     []string{"acp"},
		DefaultMode: "auto",
		Modes:       defaultModes,
	},
	{
		ID:          "grok",
		Name:        "Grok CLI",
		BinNames:    []string{"grok"},
		EnvOverride: "FROGBOT_GROK_BIN",
		Protocol:    "acp",
		ACPArgs:     []string{"acp"},
		DefaultMode: "auto",
		Modes:       defaultModes,
		Models: []ModelOption{
			{ID: "default", Name: "默认模型"},
			{ID: "grok-4.6", Name: "Grok 4.6"},
			{ID: "grok-4.5", Name: "Grok 4.5"},
		},
		Efforts:      []string{"low", "medium", "high"},
		DefaultModel: "default",
	},
}

var (
	extraEnvMu sync.RWMutex
	extraEnvFn func() map[string]string
)

// SetExtraEnvProvider registers a host callback supplying additional CLI auth env vars
// (e.g. saved official CLI tokens / API keys from the host encrypted vault).
func SetExtraEnvProvider(fn func() map[string]string) {
	extraEnvMu.Lock()
	extraEnvFn = fn
	extraEnvMu.Unlock()
}

// FindHostBinary locates any of binNames on PATH or common user/system installation directories.
func FindHostBinary(binNames []string) string {
	exts := []string{""}
	if runtime.GOOS == "windows" {
		exts = []string{".exe", ".cmd", ".bat", ""}
	}
	for _, bin := range binNames {
		if p, err := exec.LookPath(bin); err == nil && isExecFile(p) {
			return p
		}
	}
	dirs := hostSearchDirs()
	for _, bin := range binNames {
		for _, dir := range dirs {
			for _, ext := range exts {
				cand := filepath.Join(dir, bin+ext)
				if isExecFile(cand) {
					return cand
				}
			}
		}
	}
	return ""
}

func findAgentSpec(id string) (agentSpec, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	for _, s := range agentCatalog {
		if s.ID == id {
			return s, true
		}
	}
	return agentSpec{}, false
}

var (
	loginPathOnce sync.Once
	cachedShellP  []string
)

func probeLoginShellPath() []string {
	loginPathOnce.Do(func() {
		if runtime.GOOS == "windows" {
			return
		}
		sh := strings.TrimSpace(os.Getenv("SHELL"))
		if sh == "" || strings.Contains(sh, "nologin") || strings.Contains(sh, "false") {
			for _, cand := range []string{"/bin/zsh", "/bin/bash", "/bin/sh"} {
				if isExecFile(cand) {
					sh = cand
					break
				}
			}
		}
		if sh == "" {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, sh, "-lc", `printf %s "$PATH"`).Output()
		if err != nil || len(out) == 0 {
			return
		}
		for _, p := range filepath.SplitList(strings.TrimSpace(string(out))) {
			if p != "" {
				cachedShellP = append(cachedShellP, p)
			}
		}
	})
	return cachedShellP
}

// hostSearchDirs 汇总本机所有常见的用户级与系统级 CLI 安装目录（nvm / fnm / volta / bun / pnpm / cargo / homebrew / ~/.local/bin 等）。
func hostSearchDirs() []string {
	seen := map[string]bool{}
	var dirs []string
	add := func(p string) {
		p = strings.TrimSpace(p)
		if p == "" || seen[p] {
			return
		}
		seen[p] = true
		dirs = append(dirs, p)
	}

	for _, p := range filepath.SplitList(os.Getenv("PATH")) {
		add(p)
	}
	for _, p := range probeLoginShellPath() {
		add(p)
	}

	var homes []string
	if h, err := os.UserHomeDir(); err == nil && h != "" {
		homes = append(homes, h)
	}
	if runtime.GOOS == "linux" {
		if !slices.Contains(homes, "/root") {
			homes = append(homes, "/root")
		}
		if entries, err := os.ReadDir("/home"); err == nil {
			for _, e := range entries {
				if e.IsDir() && e.Name() != "frogbot" {
					p := filepath.Join("/home", e.Name())
					if !slices.Contains(homes, p) {
						homes = append(homes, p)
					}
				}
			}
		}
	}

	for _, home := range homes {
		for _, rel := range []string{
			filepath.Join(".local", "bin"),
			"bin",
			filepath.Join(".gemini", "antigravity-cli", "bin"),
			filepath.Join(".antigravity", "bin"),
			filepath.Join(".npm-global", "bin"),
			filepath.Join(".yarn", "bin"),
			filepath.Join(".bun", "bin"),
			filepath.Join(".cargo", "bin"),
			filepath.Join(".volta", "bin"),
			filepath.Join(".asdf", "shims"),
			filepath.Join(".mise", "shims"),
			filepath.Join(".local", "share", "mise", "shims"),
			filepath.Join(".local", "share", "pnpm"),
			filepath.Join("Library", "pnpm"),
			filepath.Join(".opencode", "bin"),
		} {
			add(filepath.Join(home, rel))
		}
		// NVM 与 FNM 多版本目录（按版本号倒序优先取新版 Node）
		for _, pattern := range []string{
			filepath.Join(home, ".nvm", "versions", "node", "*", "bin"),
			filepath.Join(home, ".local", "share", "fnm", "node-versions", "*", "installation", "bin"),
			filepath.Join(home, "Library", "Application Support", "fnm", "node-versions", "*", "installation", "bin"),
		} {
			if matches, err := filepath.Glob(pattern); err == nil && len(matches) > 0 {
				sort.Sort(sort.Reverse(sort.StringSlice(matches)))
				for _, m := range matches {
					add(m)
				}
			}
		}
	}

	if runtime.GOOS == "windows" {
		if appData := os.Getenv("APPDATA"); appData != "" {
			add(filepath.Join(appData, "npm"))
		}
		if localApp := os.Getenv("LOCALAPPDATA"); localApp != "" {
			add(filepath.Join(localApp, "Programs", "Antigravity", "bin"))
			add(filepath.Join(localApp, "pnpm"))
		}
		if up := os.Getenv("USERPROFILE"); up != "" {
			add(filepath.Join(up, "scoop", "shims"))
		}
	} else {
		for _, sysDir := range []string{
			"/opt/homebrew/bin",
			"/usr/local/bin",
			"/usr/bin",
			"/bin",
			"/snap/bin",
		} {
			add(sysDir)
		}
	}
	return dirs
}

// ResolveAgentBinary 在宿主环境中查找指定 Agent CLI 的可执行文件路径。
func ResolveAgentBinary(agentID string) (string, error) {
	spec, ok := findAgentSpec(agentID)
	if !ok {
		return "", fmt.Errorf("不支持的 Agent CLI：%s", agentID)
	}
	if spec.EnvOverride != "" {
		if custom := strings.TrimSpace(os.Getenv(spec.EnvOverride)); custom != "" {
			if isExecFile(custom) {
				return custom, nil
			}
			return "", fmt.Errorf("%s 不可执行：%s", spec.EnvOverride, custom)
		}
	}

	exts := []string{""}
	if runtime.GOOS == "windows" {
		exts = []string{".exe", ".cmd", ".bat", ""}
	}

	for _, bin := range spec.BinNames {
		if p, err := exec.LookPath(bin); err == nil && isExecFile(p) {
			return p, nil
		}
	}
	dirs := hostSearchDirs()
	for _, bin := range spec.BinNames {
		for _, dir := range dirs {
			for _, ext := range exts {
				cand := filepath.Join(dir, bin+ext)
				if isExecFile(cand) {
					return cand, nil
				}
			}
		}
	}
	return "", fmt.Errorf("本机未检测到 %s（%s）", spec.Name, spec.BinNames[0])
}

// DiscoverAgents 检测宿主机器上所有已安装的受支持 Agent CLI。
func DiscoverAgents() []AgentCLIView {
	out := make([]AgentCLIView, 0, len(agentCatalog))
	for _, spec := range agentCatalog {
		p, err := ResolveAgentBinary(spec.ID)
		v := AgentCLIView{
			ID:           spec.ID,
			Name:         spec.Name,
			Installed:    err == nil,
			Path:         p,
			Modes:        slices.Clone(spec.Modes),
			Models:       slices.Clone(spec.Models),
			Efforts:      slices.Clone(spec.Efforts),
			DefaultMode:  spec.DefaultMode,
			DefaultModel: spec.DefaultModel,
		}
		out = append(out, v)
	}
	return out
}

// buildChildEnv 为外部 CLI 子进程构建完整宿主环境（保留宿主 HOME / 登录凭证，自动把 CLI 所在目录与 node 工具链加入 PATH，同时剔除 frog 自身敏感私钥）。
func buildChildEnv(exePath string) []string {
	drop := map[string]bool{
		"FROGBOT_MASTER_KEY": true,
		"FROGBOT_API_KEY":    true,
		"FROGBOT_PASSWORD":   true,
	}
	base := os.Environ()
	out := make([]string, 0, len(base)+3)
	hasHome := false
	for _, kv := range base {
		k, _, _ := cutString(kv, '=')
		if drop[k] || strings.EqualFold(k, "PATH") {
			continue
		}
		if k == "HOME" {
			hasHome = true
		}
		out = append(out, kv)
	}
	if !hasHome {
		if h, err := os.UserHomeDir(); err == nil && h != "" {
			out = append(out, "HOME="+h)
		}
	}

	seen := map[string]bool{}
	var pathParts []string
	addP := func(p string) {
		p = strings.TrimSpace(p)
		if p != "" && !seen[p] {
			seen[p] = true
			pathParts = append(pathParts, p)
		}
	}
	if exePath != "" {
		addP(filepath.Dir(exePath))
	}
	for _, d := range hostSearchDirs() {
		addP(d)
	}
	out = append(out, "PATH="+strings.Join(pathParts, string(os.PathListSeparator)))
	extraEnvMu.RLock()
	fn := extraEnvFn
	extraEnvMu.RUnlock()
	if fn != nil {
		existing := map[string]bool{}
		for _, kv := range out {
			if k, _, ok := strings.Cut(kv, "="); ok {
				existing[k] = true
			}
		}
		for k, v := range fn() {
			if k != "" && v != "" && !existing[k] {
				out = append(out, k+"="+v)
			}
		}
	}
	return out
}

func probeCLIVersion(exePath string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()
	cmd := exec.CommandContext(ctx, exePath, "--version")
	procutil.HideWindow(cmd)
	cmd.Env = buildChildEnv(exePath)
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	line := firstNonEmptyLine(string(bytes.TrimSpace(out)))
	return truncateRunes(strings.TrimSpace(line), 48)
}

var (
	agyModelsCacheMu sync.Mutex
	agyModelsCache   struct {
		exe    string
		at     time.Time
		models []ModelOption
	}
)

// parseAgyModelsOutput 解析 `agy models` 输出的制表符分隔列表（`<id>\t<name>`）。
func parseAgyModelsOutput(raw string) []ModelOption {
	var out []ModelOption
	seen := map[string]bool{}
	for _, line := range strings.Split(raw, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		id, name, ok := strings.Cut(line, "\t")
		if !ok {
			continue
		}
		id = strings.TrimSpace(id)
		name = strings.TrimSpace(name)
		if id == "" || strings.ContainsAny(id, " \r\n") || seen[id] {
			continue
		}
		if name == "" {
			name = id
		}
		seen[id] = true
		out = append(out, ModelOption{ID: id, Name: name})
	}
	return out
}

func probeAgyModels(ctx context.Context, exePath string) []ModelOption {
	if exePath == "" {
		return nil
	}
	agyModelsCacheMu.Lock()
	if agyModelsCache.exe == exePath && time.Since(agyModelsCache.at) < 5*time.Minute && len(agyModelsCache.models) > 0 {
		cached := slices.Clone(agyModelsCache.models)
		agyModelsCacheMu.Unlock()
		return cached
	}
	agyModelsCacheMu.Unlock()

	pctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	cmd := exec.CommandContext(pctx, exePath, "models")
	procutil.HideWindow(cmd)
	cmd.Env = buildChildEnv(exePath)
	out, err := cmd.Output()
	if err != nil {
		return nil
	}
	parsed := parseAgyModelsOutput(string(out))
	if len(parsed) == 0 {
		return nil
	}
	agyModelsCacheMu.Lock()
	agyModelsCache.exe = exePath
	agyModelsCache.at = time.Now()
	agyModelsCache.models = slices.Clone(parsed)
	agyModelsCacheMu.Unlock()
	return parsed
}

// AgyUsageBucket 描述 `agy usage --json` 返回的单个额度窗口（如 5h / weekly）。
type AgyUsageBucket struct {
	ID           string  `json:"id"`
	Label        string  `json:"label"`
	Window       string  `json:"window"`
	RemainingPct float64 `json:"remaining_pct"`
	ResetTime    string  `json:"reset_time,omitempty"`
}

// AgyUsageGroup 描述 `agy usage --json` 返回的一组模型共享额度池（如 Gemini Models / Claude and GPT models）。
type AgyUsageGroup struct {
	Name    string           `json:"name"`
	Short   string           `json:"short"`
	Buckets []AgyUsageBucket `json:"buckets"`
}

var (
	agyUsageCacheMu sync.Mutex
	agyUsageCache   struct {
		exe    string
		at     time.Time
		groups []AgyUsageGroup
	}
)

func shortUsageGroupName(raw string) string {
	lower := strings.ToLower(strings.TrimSpace(raw))
	switch {
	case strings.Contains(lower, "gemini"):
		return "Gemini"
	case strings.Contains(lower, "claude") && strings.Contains(lower, "gpt"):
		return "Claude/GPT"
	case strings.Contains(lower, "claude"):
		return "Claude"
	case strings.Contains(lower, "gpt") || strings.Contains(lower, "codex"):
		return "GPT"
	default:
		s := strings.TrimSpace(raw)
		s = strings.TrimSuffix(s, " Models")
		s = strings.TrimSuffix(s, " models")
		return strings.TrimSpace(s)
	}
}

func shortUsageWindowLabel(win, name string) string {
	lw := strings.ToLower(strings.TrimSpace(win))
	ln := strings.ToLower(strings.TrimSpace(name))
	switch {
	case lw == "5h" || strings.Contains(ln, "five hour") || strings.Contains(ln, "5-hour") || strings.Contains(ln, "5h"):
		return "5h"
	case lw == "weekly" || lw == "7d" || strings.Contains(ln, "weekly") || strings.Contains(ln, "7-day"):
		return "周"
	case lw == "daily" || lw == "24h" || strings.Contains(ln, "daily"):
		return "日"
	case lw != "":
		return lw
	default:
		return ""
	}
}

func usageWindowSortRank(label string) int {
	switch label {
	case "5h":
		return 0
	case "日", "今日":
		return 1
	case "周", "7d":
		return 2
	default:
		return 3
	}
}

func parseAgyUsageJSON(raw []byte) []AgyUsageGroup {
	var envelope struct {
		Status  string `json:"status"`
		Command struct {
			Data struct {
				Groups []struct {
					Name    string `json:"name"`
					Buckets []struct {
						ID                string  `json:"id"`
						Name              string  `json:"name"`
						Window            string  `json:"window"`
						RemainingFraction float64 `json:"remaining_fraction"`
						ResetTime         string  `json:"reset_time"`
					} `json:"buckets"`
				} `json:"groups"`
			} `json:"data"`
		} `json:"command"`
	}
	// 某些 CLI 会在 JSON 前输出 spinner/提示行，找到第一个 '{' 再解析
	idx := bytes.IndexByte(raw, '{')
	if idx < 0 {
		return nil
	}
	if err := json.Unmarshal(raw[idx:], &envelope); err != nil {
		return nil
	}
	var out []AgyUsageGroup
	for _, g := range envelope.Command.Data.Groups {
		var buckets []AgyUsageBucket
		for _, b := range g.Buckets {
			pct := math.Round(b.RemainingFraction * 100.0)
			if pct < 0 {
				pct = 0
			}
			if pct > 100 {
				pct = 100
			}
			reset := strings.TrimSpace(b.ResetTime)
			if strings.HasPrefix(reset, "1970-01-01") {
				reset = ""
			}
			label := shortUsageWindowLabel(b.Window, b.Name)
			buckets = append(buckets, AgyUsageBucket{
				ID:           b.ID,
				Label:        label,
				Window:       b.Window,
				RemainingPct: pct,
				ResetTime:    reset,
			})
		}
		if len(buckets) == 0 {
			continue
		}
		sort.SliceStable(buckets, func(i, j int) bool {
			return usageWindowSortRank(buckets[i].Label) < usageWindowSortRank(buckets[j].Label)
		})
		out = append(out, AgyUsageGroup{
			Name:    strings.TrimSpace(g.Name),
			Short:   shortUsageGroupName(g.Name),
			Buckets: buckets,
		})
	}
	return out
}

// ProbeAgyUsage 调用 `agy usage --json` 获取真实的多模型池 / 多窗口剩余额度，并做 2 分钟缓存。
func ProbeAgyUsage(ctx context.Context, exePath string) []AgyUsageGroup {
	if exePath == "" {
		return nil
	}
	agyUsageCacheMu.Lock()
	if agyUsageCache.exe == exePath && time.Since(agyUsageCache.at) < 2*time.Minute && len(agyUsageCache.groups) > 0 {
		cached := slices.Clone(agyUsageCache.groups)
		agyUsageCacheMu.Unlock()
		return cached
	}
	agyUsageCacheMu.Unlock()

	pctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	cmd := exec.CommandContext(pctx, exePath, "usage", "--json")
	procutil.HideWindow(cmd)
	cmd.Env = buildChildEnv(exePath)
	out, err := cmd.Output()
	if err != nil {
		return nil
	}
	parsed := parseAgyUsageJSON(out)
	if len(parsed) == 0 {
		return nil
	}
	agyUsageCacheMu.Lock()
	agyUsageCache.exe = exePath
	agyUsageCache.at = time.Now()
	agyUsageCache.groups = slices.Clone(parsed)
	agyUsageCacheMu.Unlock()
	return parsed
}

// ProbeCodexRateLimits 被动只读扫描 `~/.codex/sessions/**/rollout-*.jsonl` 最新尾部事件，
// 提取 Codex 官方记录的 5h / 7d 剩余额度窗口（绝不触碰任何凭证或发起主动 API 探测）。
func ProbeCodexRateLimits(homeDir string) []AgyUsageBucket {
	if strings.TrimSpace(homeDir) == "" {
		var err error
		homeDir, err = os.UserHomeDir()
		if err != nil || homeDir == "" {
			return nil
		}
	}
	root := filepath.Join(homeDir, ".codex", "sessions")
	type cand struct {
		path string
		mod  time.Time
	}
	var cands []cand
	_ = filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if !strings.HasSuffix(d.Name(), ".jsonl") {
			return nil
		}
		if info, e := d.Info(); e == nil {
			cands = append(cands, cand{path: p, mod: info.ModTime()})
		}
		return nil
	})
	if len(cands) == 0 {
		return nil
	}
	sort.Slice(cands, func(i, j int) bool { return cands[i].mod.After(cands[j].mod) })
	now := time.Now()
	for i := 0; i < len(cands) && i < 5; i++ {
		raw := readFileTail(cands[i].path, 128<<10)
		if len(raw) == 0 {
			continue
		}
		if buckets := parseCodexRateLimitsJSONL(raw, now); len(buckets) > 0 {
			return buckets
		}
	}
	return nil
}

func readFileTail(path string, maxBytes int64) []byte {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || info.Size() == 0 {
		return nil
	}
	off := int64(0)
	if info.Size() > maxBytes {
		off = info.Size() - maxBytes
	}
	if _, err := f.Seek(off, io.SeekStart); err != nil {
		return nil
	}
	data, _ := io.ReadAll(io.LimitReader(f, maxBytes))
	return data
}

func parseCodexRateLimitsJSONL(raw []byte, now time.Time) []AgyUsageBucket {
	type rlWin struct {
		UsedPercent   *float64 `json:"used_percent"`
		WindowMinutes int      `json:"window_minutes"`
		ResetsAt      int64    `json:"resets_at"`
	}
	type rlBlock struct {
		Primary   *rlWin `json:"primary"`
		Secondary *rlWin `json:"secondary"`
	}
	type lineObj struct {
		RateLimits *rlBlock `json:"rate_limits"`
		Payload    *struct {
			RateLimits *rlBlock `json:"rate_limits"`
		} `json:"payload"`
	}
	lines := bytes.Split(raw, []byte("\n"))
	for i := len(lines) - 1; i >= 0; i-- {
		ln := bytes.TrimSpace(lines[i])
		if len(ln) == 0 || !bytes.Contains(ln, []byte("rate_limits")) {
			continue
		}
		var obj lineObj
		if json.Unmarshal(ln, &obj) != nil {
			continue
		}
		rl := obj.RateLimits
		if rl == nil && obj.Payload != nil {
			rl = obj.Payload.RateLimits
		}
		if rl == nil {
			continue
		}
		var out []AgyUsageBucket
		addWin := func(id, defLabel string, w *rlWin) {
			if w == nil || w.UsedPercent == nil {
				return
			}
			rem := math.Round(100.0 - *w.UsedPercent)
			if w.ResetsAt > 0 && now.Unix() >= w.ResetsAt {
				rem = 100
			}
			if rem < 0 {
				rem = 0
			}
			if rem > 100 {
				rem = 100
			}
			label := defLabel
			switch {
			case w.WindowMinutes > 0 && w.WindowMinutes <= 360:
				label = fmt.Sprintf("%dh", max(1, w.WindowMinutes/60))
			case w.WindowMinutes >= 10000:
				label = "周"
			case w.WindowMinutes >= 1300 && w.WindowMinutes <= 1500:
				label = "日"
			}
			reset := ""
			if w.ResetsAt > 0 {
				reset = time.Unix(w.ResetsAt, 0).UTC().Format(time.RFC3339)
			}
			out = append(out, AgyUsageBucket{
				ID:           id,
				Label:        label,
				Window:       label,
				RemainingPct: rem,
				ResetTime:    reset,
			})
		}
		addWin("codex-5h", "5h", rl.Primary)
		addWin("codex-7d", "周", rl.Secondary)
		if len(out) > 0 {
			return out
		}
	}
	return nil
}
