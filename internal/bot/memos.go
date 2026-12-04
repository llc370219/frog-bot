package bot

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	"frogbot/internal/atomicfile"
	"frogbot/internal/onefrog"
)

// Memo 是宿主机全局的备忘录笔记：用户在客户端右下角编辑，所有 Bot 都能主动读取。
// Access 控制 AI 的权限：read = AI 只读；readwrite = AI 可修改正文/标题。
type Memo struct {
	ID        string    `json:"id"`
	Title     string    `json:"title"`
	Content   string    `json:"content"`
	Access    string    `json:"access"` // read | readwrite
	Pinned    bool      `json:"pinned,omitempty"`
	UpdatedBy string    `json:"updated_by,omitempty"` // user | bot 名称
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

const (
	memoAccessRead      = "read"
	memoAccessReadWrite = "readwrite"
	maxMemoTitleRunes   = 120
	maxMemoContentRunes = 20000
	maxMemoCount        = 200
)

var errMemoReadOnly = errors.New("该备忘录被用户设为只读，AI 不能修改")

func newMemoID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return "memo_" + hex.EncodeToString(b[:])
}

func (bs *Bots) memosPath() string {
	return filepath.Join(bs.main.cfg.DataDir, "memos.json")
}

func (bs *Bots) loadMemosLocked() ([]Memo, error) {
	raw, err := os.ReadFile(bs.memosPath())
	if errors.Is(err, os.ErrNotExist) {
		return []Memo{}, nil
	}
	if err != nil {
		return nil, err
	}
	var list []Memo
	if err := json.Unmarshal(raw, &list); err != nil {
		return nil, err
	}
	if list == nil {
		list = []Memo{}
	}
	return list, nil
}

func sortMemos(list []Memo) {
	sort.SliceStable(list, func(i, j int) bool {
		if list[i].Pinned != list[j].Pinned {
			return list[i].Pinned
		}
		return list[i].UpdatedAt.After(list[j].UpdatedAt)
	})
}

func (bs *Bots) saveMemosLocked(list []Memo) error {
	sortMemos(list)
	raw, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	return atomicfile.Write(bs.memosPath(), raw, 0o600)
}

func normalizeMemoAccess(a string) string {
	switch strings.ToLower(strings.TrimSpace(a)) {
	case memoAccessReadWrite, "rw", "write", "read_write":
		return memoAccessReadWrite
	default:
		return memoAccessRead
	}
}

func validateMemo(m *Memo) error {
	m.Title = strings.TrimSpace(m.Title)
	m.Content = strings.TrimRight(m.Content, " \t\r\n")
	m.Access = normalizeMemoAccess(m.Access)
	if m.Title == "" {
		// 未填写标题时取正文首行，方便“随手记”。
		first, _, _ := strings.Cut(strings.TrimSpace(m.Content), "\n")
		first = strings.TrimSpace(strings.TrimLeft(first, "#-* "))
		if r := []rune(first); len(r) > 40 {
			first = string(r[:40])
		}
		m.Title = first
	}
	if m.Title == "" {
		m.Title = "未命名备忘录"
	}
	if utf8.RuneCountInString(m.Title) > maxMemoTitleRunes {
		return fmt.Errorf("备忘录标题最多 %d 字", maxMemoTitleRunes)
	}
	if utf8.RuneCountInString(m.Content) > maxMemoContentRunes {
		return fmt.Errorf("备忘录正文最多 %d 字", maxMemoContentRunes)
	}
	return nil
}

// ListMemos 返回全部备忘录（置顶优先，其余按更新时间倒序）。
func (bs *Bots) ListMemos() ([]Memo, error) {
	bs.memoMu.Lock()
	defer bs.memoMu.Unlock()
	list, err := bs.loadMemosLocked()
	if err != nil {
		return nil, err
	}
	sortMemos(list)
	return list, nil
}

// CreateMemo 新建备忘录。
func (bs *Bots) CreateMemo(m Memo, by string) (Memo, error) {
	if err := validateMemo(&m); err != nil {
		return Memo{}, err
	}
	bs.memoMu.Lock()
	defer bs.memoMu.Unlock()
	list, err := bs.loadMemosLocked()
	if err != nil {
		return Memo{}, err
	}
	if len(list) >= maxMemoCount {
		return Memo{}, fmt.Errorf("备忘录最多 %d 条，请先清理旧的", maxMemoCount)
	}
	now := time.Now().UTC()
	m.ID = newMemoID()
	m.CreatedAt, m.UpdatedAt, m.UpdatedBy = now, now, by
	list = append(list, m)
	if err := bs.saveMemosLocked(list); err != nil {
		return Memo{}, err
	}
	return m, nil
}

// UpdateMemo 由用户更新备忘录（可修改权限）。
func (bs *Bots) UpdateMemo(id string, m Memo) (Memo, error) {
	return bs.mutateMemo(id, false, func(cur *Memo) error {
		cur.Title, cur.Content, cur.Access, cur.Pinned = m.Title, m.Content, m.Access, m.Pinned
		cur.UpdatedBy = "user"
		return nil
	})
}

// mutateMemo 在锁内读取-修改-校验-保存。asAI=true 时只读备忘录拒绝修改。
func (bs *Bots) mutateMemo(id string, asAI bool, fn func(*Memo) error) (Memo, error) {
	id = strings.TrimSpace(id)
	if id == "" {
		return Memo{}, errors.New("缺少备忘录 ID")
	}
	bs.memoMu.Lock()
	defer bs.memoMu.Unlock()
	list, err := bs.loadMemosLocked()
	if err != nil {
		return Memo{}, err
	}
	idx := findMemo(list, id)
	if idx < 0 {
		return Memo{}, os.ErrNotExist
	}
	cur := list[idx]
	if asAI && cur.Access != memoAccessReadWrite {
		return Memo{}, errMemoReadOnly
	}
	access := cur.Access
	if err := fn(&cur); err != nil {
		return Memo{}, err
	}
	if asAI {
		cur.Access = access // AI 永远不能改权限
	}
	if err := validateMemo(&cur); err != nil {
		return Memo{}, err
	}
	cur.UpdatedAt = time.Now().UTC()
	list[idx] = cur
	if err := bs.saveMemosLocked(list); err != nil {
		return Memo{}, err
	}
	return cur, nil
}

// DeleteMemo 删除备忘录（仅用户可调用）。
func (bs *Bots) DeleteMemo(id string) error {
	id = strings.TrimSpace(id)
	bs.memoMu.Lock()
	defer bs.memoMu.Unlock()
	list, err := bs.loadMemosLocked()
	if err != nil {
		return err
	}
	idx := slices.IndexFunc(list, func(x Memo) bool { return x.ID == id })
	if idx < 0 {
		return os.ErrNotExist
	}
	return bs.saveMemosLocked(slices.Delete(list, idx, idx+1))
}

// findMemo 按 ID 或精确标题查找。
func findMemo(list []Memo, key string) int {
	key = strings.TrimSpace(key)
	if i := slices.IndexFunc(list, func(x Memo) bool { return x.ID == key }); i >= 0 {
		return i
	}
	return slices.IndexFunc(list, func(x Memo) bool { return strings.EqualFold(x.Title, key) })
}

func (bs *Bots) broadcastMemoChanged(action, id string) {
	bs.mu.RLock()
	targets := make([]*Bot, 0, len(bs.runtimes)+1)
	targets = append(targets, bs.main)
	for _, b := range bs.runtimes {
		if b != nil && b != bs.main {
			targets = append(targets, b)
		}
	}
	bs.mu.RUnlock()
	for _, b := range targets {
		if b != nil && b.store != nil {
			b.store.Broadcast("memo.changed", map[string]string{"action": action, "id": id})
		}
	}
}

func memoAccessZh(a string) string {
	if a == memoAccessReadWrite {
		return "可读写"
	}
	return "只读"
}

// memoBrief 注入系统提示：列出备忘录目录，置顶且较短的直接附上正文，其余提示按需 read_memo。
func (b *Bot) memoBrief() string {
	if b.coordinator == nil {
		return ""
	}
	list, err := b.coordinator.ListMemos()
	if err != nil || len(list) == 0 {
		return ""
	}
	var sb strings.Builder
	sb.WriteString("用户备忘录（用户在客户端维护的笔记，与当前话题相关时请主动用 read_memo 读取后再回答；只读的不可修改，可读写的可用 update_memo 更新）：\n")
	inline := 0
	for i, m := range list {
		if i >= 30 {
			fmt.Fprintf(&sb, "…另有 %d 条，可用 list_memos 查看。\n", len(list)-i)
			break
		}
		pin := ""
		if m.Pinned {
			pin = "📌"
		}
		fmt.Fprintf(&sb, "- %s%s「%s」[%s，%d字]\n", pin, m.ID, m.Title, memoAccessZh(m.Access), utf8.RuneCountInString(m.Content))
		if m.Pinned && inline < 1500 {
			body := []rune(b.vault.Scrub(m.Content))
			if len(body) > 600 {
				body = append(body[:600], []rune("…")...)
			}
			if len(body) > 0 {
				fmt.Fprintf(&sb, "  内容：%s\n", strings.ReplaceAll(string(body), "\n", "\n  "))
				inline += len(body)
			}
		}
	}
	return sb.String()
}

// memoTools 让 AI 主动读取备忘录；仅当用户设为“可读写”时才能修改。AI 新建的备忘录默认可读写，AI 无法删除或改权限。
func (b *Bot) memoTools(forChat bool) []onefrog.Tool {
	mk := func(name, desc, schema string, fn func(context.Context, json.RawMessage) (string, error)) onefrog.Tool {
		return onefrog.PassSecrets{FuncTool: onefrog.FuncTool{
			ToolName:   name,
			Desc:       desc,
			JSONSchema: schema,
			RiskFn:     safe,
			Fn: func(ctx context.Context, _ onefrog.ToolEnv, raw json.RawMessage) (string, error) {
				if ctx.Err() != nil {
					return "", ctx.Err()
				}
				if b.coordinator == nil {
					return "", errors.New("当前运行模式未挂载备忘录存储")
				}
				return fn(ctx, raw)
			},
		}}
	}
	botName := func() string {
		if n := strings.TrimSpace(b.botProfile().Name); n != "" {
			return n
		}
		return "bot"
	}

	return []onefrog.Tool{
		mk("list_memos",
			"列出用户的备忘录笔记目录（ID、标题、权限、字数）。用户提到“我的笔记/备忘/之前记过”等时先调用此工具。",
			`{"type":"object","properties":{"query":{"type":"string","description":"可选，按标题/正文关键词过滤"}}}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, _ := readArgs[struct {
					Query string `json:"query"`
				}](raw)
				list, err := b.coordinator.ListMemos()
				if err != nil {
					return "", err
				}
				q := strings.ToLower(strings.TrimSpace(v.Query))
				var sb strings.Builder
				n := 0
				for _, m := range list {
					if q != "" && !strings.Contains(strings.ToLower(m.Title+"\n"+m.Content), q) {
						continue
					}
					n++
					fmt.Fprintf(&sb, "- %s「%s」[%s，%d字，更新于 %s]\n", m.ID, m.Title, memoAccessZh(m.Access),
						utf8.RuneCountInString(m.Content), m.UpdatedAt.Local().Format("2006-01-02 15:04"))
				}
				if n == 0 {
					if q != "" {
						return fmt.Sprintf("没有包含「%s」的备忘录。", v.Query), nil
					}
					return "用户目前没有备忘录。", nil
				}
				return fmt.Sprintf("共 %d 条备忘录：\n%s如需正文请调用 read_memo(id=...)。", n, sb.String()), nil
			}),

		mk("read_memo",
			"读取一条备忘录的完整正文。id 可传备忘录 ID 或精确标题。",
			`{"type":"object","properties":{"id":{"type":"string"}},"required":["id"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID string `json:"id"`
				}](raw)
				if err != nil {
					return "", err
				}
				list, err := b.coordinator.ListMemos()
				if err != nil {
					return "", err
				}
				idx := findMemo(list, v.ID)
				if idx < 0 {
					return "", fmt.Errorf("未找到备忘录 %q，请先用 list_memos 确认", v.ID)
				}
				m := list[idx]
				content := b.vault.Scrub(m.Content)
				if strings.TrimSpace(content) == "" {
					content = "（空）"
				}
				return fmt.Sprintf("# %s\nID: %s | 权限: %s | 更新于 %s\n\n%s", m.Title, m.ID, memoAccessZh(m.Access),
					m.UpdatedAt.Local().Format("2006-01-02 15:04"), content), nil
			}),

		mk("update_memo",
			"修改一条“可读写”的备忘录。mode=replace（默认）覆盖正文，mode=append 追加到末尾；可同时修改 title。只读备忘录会被拒绝，此时请把建议内容告诉用户。",
			`{"type":"object","properties":{"id":{"type":"string"},"title":{"type":"string"},"content":{"type":"string"},"mode":{"type":"string","enum":["replace","append"]}},"required":["id"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID      string  `json:"id"`
					Title   *string `json:"title"`
					Content *string `json:"content"`
					Mode    string  `json:"mode"`
				}](raw)
				if err != nil {
					return "", err
				}
				list, err := b.coordinator.ListMemos()
				if err != nil {
					return "", err
				}
				idx := findMemo(list, v.ID)
				if idx < 0 {
					return "", fmt.Errorf("未找到备忘录 %q，请先用 list_memos 确认", v.ID)
				}
				if list[idx].Access != memoAccessReadWrite {
					return "", errMemoReadOnly
				}
				if forChat {
					if err := b.enforceKnowledgeTaint(ctx, "memo_write", fmt.Sprintf("修改备忘录「%s」", list[idx].Title)); err != nil {
						return "", err
					}
				}
				m, err := b.coordinator.mutateMemo(list[idx].ID, true, func(cur *Memo) error {
					if v.Title != nil {
						cur.Title = b.vault.Redact(*v.Title)
					}
					if v.Content != nil {
						c := b.vault.Redact(*v.Content)
						if strings.EqualFold(v.Mode, "append") && strings.TrimSpace(cur.Content) != "" {
							cur.Content = strings.TrimRight(cur.Content, "\n") + "\n" + c
						} else {
							cur.Content = c
						}
					}
					cur.UpdatedBy = botName()
					return nil
				})
				if err != nil {
					return "", err
				}
				b.coordinator.broadcastMemoChanged("updated", m.ID)
				return fmt.Sprintf("已更新备忘录 %s「%s」（%d 字）。", m.ID, m.Title, utf8.RuneCountInString(m.Content)), nil
			}),

		mk("create_memo",
			"为用户新建一条备忘录笔记（用户要求“记下来/记个备忘”时使用）。新建的备忘录默认可读写，用户可在界面改为只读。",
			`{"type":"object","properties":{"title":{"type":"string"},"content":{"type":"string"}},"required":["content"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					Title   string `json:"title"`
					Content string `json:"content"`
				}](raw)
				if err != nil {
					return "", err
				}
				if forChat {
					if err := b.enforceKnowledgeTaint(ctx, "memo_write", fmt.Sprintf("新建备忘录「%s」", v.Title)); err != nil {
						return "", err
					}
				}
				m, err := b.coordinator.CreateMemo(Memo{
					Title:   b.vault.Redact(v.Title),
					Content: b.vault.Redact(v.Content),
					Access:  memoAccessReadWrite,
				}, botName())
				if err != nil {
					return "", err
				}
				b.coordinator.broadcastMemoChanged("created", m.ID)
				return fmt.Sprintf("已新建备忘录 %s「%s」。", m.ID, m.Title), nil
			}),
	}
}

func (bs *Bots) mountMemoRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/memos", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		list, err := bs.ListMemos()
		writeJSON(w, list, err)
	})
	mux.HandleFunc("POST /api/memos", func(w http.ResponseWriter, r *http.Request) {
		var m Memo
		if !decodeJSON(w, r, &m, 256<<10) {
			return
		}
		created, err := bs.CreateMemo(m, "user")
		if err == nil {
			bs.broadcastMemoChanged("created", created.ID)
		}
		writeJSON(w, created, err)
	})
	mux.HandleFunc("PUT /api/memos/{id}", func(w http.ResponseWriter, r *http.Request) {
		var m Memo
		if !decodeJSON(w, r, &m, 256<<10) {
			return
		}
		updated, err := bs.UpdateMemo(r.PathValue("id"), m)
		if errors.Is(err, os.ErrNotExist) {
			http.NotFound(w, r)
			return
		}
		if err == nil {
			bs.broadcastMemoChanged("updated", updated.ID)
		}
		writeJSON(w, updated, err)
	})
	mux.HandleFunc("DELETE /api/memos/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		err := bs.DeleteMemo(id)
		if errors.Is(err, os.ErrNotExist) {
			http.NotFound(w, r)
			return
		}
		if err == nil {
			bs.broadcastMemoChanged("deleted", id)
		}
		writeJSON(w, map[string]bool{"ok": true}, err)
	})
}
