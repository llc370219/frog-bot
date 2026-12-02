package memory

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf8"

	"frogbot/internal/atomicfile"
)

// FocusMaxChars is the hard rune cap for FOCUS.md — intentionally compact so it
// acts as a living direction compass rather than a rigid task backlog.
const FocusMaxChars = 600

// FocusUsage reports rune consumption against the FOCUS.md hard cap.
type FocusUsage struct {
	UsedChars    int     `json:"used_chars"`
	MaxChars     int     `json:"max_chars"`
	Ratio        float64 `json:"ratio"`
	NearCapacity bool    `json:"near_capacity"`
}

// FocusResult is returned after a focus_manage mutation or read.
type FocusResult struct {
	Action  string     `json:"action"`
	Content string     `json:"content"`
	Usage   FocusUsage `json:"usage"`
	Note    string     `json:"note,omitempty"`
}

// FocusStore manages per-bot FOCUS.md: a concise, mutable direction & assumptions
// compass injected dynamically at the tail of history (never busting Prompt Cache).
type FocusStore struct {
	Path     string
	MaxChars int
}

func NewFocusStore(path string, maxChars int) *FocusStore {
	if maxChars <= 0 {
		maxChars = FocusMaxChars
	}
	return &FocusStore{Path: path, MaxChars: maxChars}
}

func (f *FocusStore) usageOf(content string) FocusUsage {
	used := utf8.RuneCountInString(strings.TrimSpace(content))
	ratio := 0.0
	if f.MaxChars > 0 {
		ratio = float64(used) / float64(f.MaxChars)
	}
	return FocusUsage{
		UsedChars:    used,
		MaxChars:     f.MaxChars,
		Ratio:        ratio,
		NearCapacity: ratio >= WarnRatio,
	}
}

func (f *FocusStore) Read() (string, FocusUsage, error) {
	mu := lockPath(f.Path)
	mu.Lock()
	defer mu.Unlock()
	raw, err := os.ReadFile(f.Path)
	if errors.Is(err, os.ErrNotExist) {
		return "", f.usageOf(""), nil
	}
	if err != nil {
		return "", FocusUsage{}, err
	}
	content := strings.TrimSpace(string(raw))
	return content, f.usageOf(content), nil
}

func (f *FocusStore) Set(content string) (FocusResult, error) {
	content = strings.TrimSpace(strings.ReplaceAll(content, "\r\n", "\n"))
	usage := f.usageOf(content)
	if usage.UsedChars > f.MaxChars {
		return FocusResult{Action: "set", Content: content, Usage: usage},
			fmt.Errorf("%w: FOCUS.md 上限 %d 字，当前 %d 字。请只保留最核心的大方向与待验证假设，去掉执行细节", ErrCapacityExceeded, f.MaxChars, usage.UsedChars)
	}
	mu := lockPath(f.Path)
	mu.Lock()
	defer mu.Unlock()
	if content == "" {
		if err := os.Remove(f.Path); err != nil && !errors.Is(err, os.ErrNotExist) {
			return FocusResult{}, err
		}
		return FocusResult{
			Action: "clear",
			Usage:  f.usageOf(""),
			Note:   "已清空 FOCUS.md；下一轮动态上下文立即生效，不破坏 Prompt Cache。",
		}, nil
	}
	if err := os.MkdirAll(filepath.Dir(f.Path), 0o700); err != nil {
		return FocusResult{}, err
	}
	if err := atomicfile.Write(f.Path, []byte(content+"\n"), 0o600); err != nil {
		return FocusResult{}, err
	}
	return FocusResult{
		Action:  "set",
		Content: content,
		Usage:   usage,
		Note:    "已更新 FOCUS.md；下一轮动态上下文立即生效，不破坏 Prompt Cache。",
	}, nil
}

func (f *FocusStore) Clear() (FocusResult, error) {
	return f.Set("")
}

// Manage dispatches focus_manage(action, content) where action is read | set | clear.
func (f *FocusStore) Manage(action, content string) (FocusResult, error) {
	switch strings.ToLower(strings.TrimSpace(action)) {
	case "", "read", "get":
		c, u, err := f.Read()
		if err != nil {
			return FocusResult{}, err
		}
		return FocusResult{Action: "read", Content: c, Usage: u}, nil
	case "set", "update", "write":
		return f.Set(content)
	case "clear", "remove", "delete":
		return f.Clear()
	default:
		return FocusResult{}, fmt.Errorf("未知 action: %s（仅支持 read|set|clear）", action)
	}
}
