package bot

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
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

// PersonalCalendarEvent 是宿主机持久化的用户个人日程事件，与 Bot 自动化定时任务同屏展示。
type PersonalCalendarEvent struct {
	ID              string    `json:"id"`
	Title           string    `json:"title"`
	Date            string    `json:"date"`             // YYYY-MM-DD
	StartHour       int       `json:"start_hour"`       // 0..23
	StartMinute     int       `json:"start_minute"`     // 0..59
	DurationMinutes int       `json:"duration_minutes"` // 15..1440
	RepeatRule      string    `json:"repeat_rule"`      // once | daily | weekdays | weekly
	Color           string    `json:"color,omitempty"`  // blue | green | amber | purple | rose | gray
	Note            string    `json:"note,omitempty"`
	Completed       bool      `json:"completed,omitempty"`
	CreatedAt       time.Time `json:"created_at"`
	UpdatedAt       time.Time `json:"updated_at"`
}

func newCalendarID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return "cal_" + hex.EncodeToString(b[:])
}

func (bs *Bots) calendarPath() string {
	return filepath.Join(bs.main.cfg.DataDir, "calendar-events.json")
}

func (bs *Bots) loadCalendarEventsLocked() ([]PersonalCalendarEvent, error) {
	raw, err := os.ReadFile(bs.calendarPath())
	if errors.Is(err, os.ErrNotExist) {
		return []PersonalCalendarEvent{}, nil
	}
	if err != nil {
		return nil, err
	}
	var list []PersonalCalendarEvent
	if err := json.Unmarshal(raw, &list); err != nil {
		return nil, err
	}
	if list == nil {
		list = []PersonalCalendarEvent{}
	}
	return list, nil
}

func (bs *Bots) saveCalendarEventsLocked(list []PersonalCalendarEvent) error {
	sort.Slice(list, func(i, j int) bool {
		if list[i].Date != list[j].Date {
			return list[i].Date < list[j].Date
		}
		if list[i].StartHour != list[j].StartHour {
			return list[i].StartHour < list[j].StartHour
		}
		if list[i].StartMinute != list[j].StartMinute {
			return list[i].StartMinute < list[j].StartMinute
		}
		return list[i].ID < list[j].ID
	})
	raw, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	return atomicfile.Write(bs.calendarPath(), raw, 0o600)
}

func validateCalendarEvent(ev *PersonalCalendarEvent) error {
	ev.Title = strings.TrimSpace(ev.Title)
	ev.Note = strings.TrimSpace(ev.Note)
	ev.Date = strings.TrimSpace(ev.Date)
	if ev.Title == "" || utf8.RuneCountInString(ev.Title) > 120 {
		return errors.New("日程标题需为 1–120 字")
	}
	if utf8.RuneCountInString(ev.Note) > 2000 {
		return errors.New("日程备注最多 2000 字")
	}
	if _, err := time.Parse("2006-01-02", ev.Date); err != nil {
		return errors.New("日期格式需为 YYYY-MM-DD")
	}
	if ev.StartHour < 0 || ev.StartHour > 23 || ev.StartMinute < 0 || ev.StartMinute > 59 {
		return errors.New("开始时间无效")
	}
	if ev.DurationMinutes <= 0 {
		ev.DurationMinutes = 30
	}
	if ev.DurationMinutes > 24*60 {
		ev.DurationMinutes = 24 * 60
	}
	ev.RepeatRule = strings.ToLower(strings.TrimSpace(ev.RepeatRule))
	if ev.RepeatRule == "" {
		ev.RepeatRule = "once"
	}
	switch ev.RepeatRule {
	case "once", "daily", "weekdays", "weekly":
	default:
		return fmt.Errorf("repeat_rule 仅支持 once/daily/weekdays/weekly")
	}
	ev.Color = strings.ToLower(strings.TrimSpace(ev.Color))
	switch ev.Color {
	case "", "blue", "green", "amber", "purple", "rose", "gray":
	default:
		ev.Color = "blue"
	}
	return nil
}

// ListCalendarEvents 返回所有个人日程事件。
func (bs *Bots) ListCalendarEvents() ([]PersonalCalendarEvent, error) {
	bs.calendarMu.Lock()
	defer bs.calendarMu.Unlock()
	return bs.loadCalendarEventsLocked()
}

// CreateCalendarEvent 新建一条个人日程。
func (bs *Bots) CreateCalendarEvent(ev PersonalCalendarEvent) (PersonalCalendarEvent, error) {
	if err := validateCalendarEvent(&ev); err != nil {
		return PersonalCalendarEvent{}, err
	}
	bs.calendarMu.Lock()
	defer bs.calendarMu.Unlock()
	list, err := bs.loadCalendarEventsLocked()
	if err != nil {
		return PersonalCalendarEvent{}, err
	}
	now := time.Now().UTC()
	ev.ID = newCalendarID()
	ev.CreatedAt = now
	ev.UpdatedAt = now
	list = append(list, ev)
	if err := bs.saveCalendarEventsLocked(list); err != nil {
		return PersonalCalendarEvent{}, err
	}
	return ev, nil
}

// UpdateCalendarEvent 更新已有个人日程。
func (bs *Bots) UpdateCalendarEvent(id string, ev PersonalCalendarEvent) (PersonalCalendarEvent, error) {
	id = strings.TrimSpace(id)
	if id == "" {
		return PersonalCalendarEvent{}, errors.New("缺少日程 ID")
	}
	if err := validateCalendarEvent(&ev); err != nil {
		return PersonalCalendarEvent{}, err
	}
	bs.calendarMu.Lock()
	defer bs.calendarMu.Unlock()
	list, err := bs.loadCalendarEventsLocked()
	if err != nil {
		return PersonalCalendarEvent{}, err
	}
	idx := slices.IndexFunc(list, func(x PersonalCalendarEvent) bool { return x.ID == id })
	if idx < 0 {
		return PersonalCalendarEvent{}, os.ErrNotExist
	}
	ev.ID = id
	ev.CreatedAt = list[idx].CreatedAt
	ev.UpdatedAt = time.Now().UTC()
	list[idx] = ev
	if err := bs.saveCalendarEventsLocked(list); err != nil {
		return PersonalCalendarEvent{}, err
	}
	return ev, nil
}

// DeleteCalendarEvent 删除一条个人日程。
func (bs *Bots) DeleteCalendarEvent(id string) error {
	id = strings.TrimSpace(id)
	if id == "" {
		return errors.New("缺少日程 ID")
	}
	bs.calendarMu.Lock()
	defer bs.calendarMu.Unlock()
	list, err := bs.loadCalendarEventsLocked()
	if err != nil {
		return err
	}
	idx := slices.IndexFunc(list, func(x PersonalCalendarEvent) bool { return x.ID == id })
	if idx < 0 {
		return os.ErrNotExist
	}
	list = slices.Delete(list, idx, idx+1)
	return bs.saveCalendarEventsLocked(list)
}

// AllBotSchedules 汇总本机所有 Bot 的自动化日程，附带 bot_id / bot_name / bot_avatar_slot。
func (bs *Bots) AllBotSchedules() []map[string]any {
	bs.mu.RLock()
	profiles := slices.Clone(bs.profiles)
	bots := make([]*Bot, len(profiles))
	for i, p := range profiles {
		bots[i] = bs.runtimes[p.ID]
	}
	bs.mu.RUnlock()

	out := make([]map[string]any, 0)
	for i, b := range bots {
		if b == nil {
			continue
		}
		p := profiles[i]
		for _, item := range b.Schedules() {
			row := make(map[string]any, len(item)+3)
			for k, v := range item {
				row[k] = v
			}
			row["bot_id"] = p.ID
			row["bot_name"] = p.Name
			row["bot_avatar_slot"] = p.AvatarSlot
			out = append(out, row)
		}
	}
	return out
}

// AllWorkspaceConfigs 一次性返回本机所有 Bot 的工作区关联配置，便于项目页反查关联的 Bot。
func (bs *Bots) AllWorkspaceConfigs() map[string]BotWorkspaceConfig {
	bs.mu.RLock()
	profiles := slices.Clone(bs.profiles)
	bots := make([]*Bot, len(profiles))
	for i, p := range profiles {
		bots[i] = bs.runtimes[p.ID]
	}
	bs.mu.RUnlock()

	out := make(map[string]BotWorkspaceConfig, len(profiles))
	for i, b := range bots {
		if b == nil {
			continue
		}
		out[profiles[i].ID] = b.WorkspaceConfig()
	}
	return out
}

// calendarTools 让 AI Bot 可以协助用户查看、创建、修改、完成与删除个人日程（日程专为人用，与 Bot 自动化定时任务分离）。
func (b *Bot) calendarTools() []onefrog.Tool {
	tool := func(name, desc, schema string, fn func(json.RawMessage) (string, error)) onefrog.Tool {
		return onefrog.PassSecrets{FuncTool: onefrog.FuncTool{
			ToolName:   name,
			Desc:       desc,
			JSONSchema: schema,
			RiskFn:     safe,
			Fn: func(_ context.Context, _ onefrog.ToolEnv, a json.RawMessage) (string, error) {
				if b.coordinator == nil {
					return "", errors.New("当前运行模式未挂载个人日程存储")
				}
				return fn(a)
			},
		}}
	}

	return []onefrog.Tool{
		tool(
			"list_calendar_events",
			"查看用户的个人日程安排（给用户自己看的日程、会议、待办等，区别于 Bot 自动化定时任务）。可按 start_date/end_date（YYYY-MM-DD）筛选。",
			`{"type":"object","properties":{"start_date":{"type":"string"},"end_date":{"type":"string"}}}`,
			func(a json.RawMessage) (string, error) {
				v, _ := readArgs[struct {
					StartDate string `json:"start_date"`
					EndDate   string `json:"end_date"`
				}](a)
				list, err := b.coordinator.ListCalendarEvents()
				if err != nil {
					return "", err
				}
				start := strings.TrimSpace(v.StartDate)
				end := strings.TrimSpace(v.EndDate)
				var filtered []PersonalCalendarEvent
				for _, ev := range list {
					if start != "" && ev.RepeatRule == "once" && ev.Date < start {
						continue
					}
					if end != "" && ev.Date > end {
						continue
					}
					filtered = append(filtered, ev)
				}
				if len(filtered) == 0 {
					return "暂无匹配的个人日程。", nil
				}
				var sb strings.Builder
				fmt.Fprintf(&sb, "共 %d 条个人日程：\n", len(filtered))
				for _, ev := range filtered {
					done := ""
					if ev.Completed {
						done = " [已完成]"
					}
					note := ""
					if ev.Note != "" {
						note = " · 备注：" + ev.Note
					}
					fmt.Fprintf(&sb, "- %s | %s %02d:%02d (%dm, %s) 「%s」%s%s\n",
						ev.ID, ev.Date, ev.StartHour, ev.StartMinute, ev.DurationMinutes, ev.RepeatRule, ev.Title, done, note)
				}
				return sb.String(), nil
			},
		),
		tool(
			"create_calendar_event",
			"帮用户新建一条个人日程（用于用户自己的会议、约会、计划安排，带开始时间与持续时长；若用户要让 Bot 到点自动干活请用 create_schedule）。",
			`{"type":"object","properties":{"title":{"type":"string"},"date":{"type":"string","description":"YYYY-MM-DD"},"start_hour":{"type":"integer"},"start_minute":{"type":"integer"},"duration_minutes":{"type":"integer","description":"持续分钟数，默认 30"},"repeat_rule":{"type":"string","enum":["once","daily","weekdays","weekly"]},"color":{"type":"string","enum":["blue","green","amber","purple","rose","gray"]},"note":{"type":"string"}},"required":["title","date","start_hour","start_minute"]}`,
			func(a json.RawMessage) (string, error) {
				v, err := readArgs[PersonalCalendarEvent](a)
				if err != nil {
					return "", err
				}
				created, err := b.coordinator.CreateCalendarEvent(v)
				if err != nil {
					return "", err
				}
				return fmt.Sprintf("已为用户添加个人日程 %s：%s %02d:%02d（%d 分钟，%s）「%s」",
					created.ID, created.Date, created.StartHour, created.StartMinute, created.DurationMinutes, created.RepeatRule, created.Title), nil
			},
		),
		tool(
			"update_calendar_event",
			"更新用户的已有个人日程（可修改时间、标题、持续时长、颜色、备注，或标记 completed=true/false）。未提供的字段会保留原值。",
			`{"type":"object","properties":{"id":{"type":"string"},"title":{"type":"string"},"date":{"type":"string"},"start_hour":{"type":"integer"},"start_minute":{"type":"integer"},"duration_minutes":{"type":"integer"},"repeat_rule":{"type":"string","enum":["once","daily","weekdays","weekly"]},"color":{"type":"string","enum":["blue","green","amber","purple","rose","gray"]},"note":{"type":"string"},"completed":{"type":"boolean"}},"required":["id"]}`,
			func(a json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID              string  `json:"id"`
					Title           *string `json:"title"`
					Date            *string `json:"date"`
					StartHour       *int    `json:"start_hour"`
					StartMinute     *int    `json:"start_minute"`
					DurationMinutes *int    `json:"duration_minutes"`
					RepeatRule      *string `json:"repeat_rule"`
					Color           *string `json:"color"`
					Note            *string `json:"note"`
					Completed       *bool   `json:"completed"`
				}](a)
				if err != nil {
					return "", err
				}
				list, err := b.coordinator.ListCalendarEvents()
				if err != nil {
					return "", err
				}
				idx := slices.IndexFunc(list, func(x PersonalCalendarEvent) bool { return x.ID == strings.TrimSpace(v.ID) })
				if idx < 0 {
					return "", fmt.Errorf("未找到个人日程 %q，请先用 list_calendar_events 确认 ID", v.ID)
				}
				cur := list[idx]
				if v.Title != nil {
					cur.Title = *v.Title
				}
				if v.Date != nil {
					cur.Date = *v.Date
				}
				if v.StartHour != nil {
					cur.StartHour = *v.StartHour
				}
				if v.StartMinute != nil {
					cur.StartMinute = *v.StartMinute
				}
				if v.DurationMinutes != nil {
					cur.DurationMinutes = *v.DurationMinutes
				}
				if v.RepeatRule != nil {
					cur.RepeatRule = *v.RepeatRule
				}
				if v.Color != nil {
					cur.Color = *v.Color
				}
				if v.Note != nil {
					cur.Note = *v.Note
				}
				if v.Completed != nil {
					cur.Completed = *v.Completed
				}
				updated, err := b.coordinator.UpdateCalendarEvent(cur.ID, cur)
				if err != nil {
					return "", err
				}
				return fmt.Sprintf("已更新个人日程 %s：%s %02d:%02d（%d 分钟）「%s」",
					updated.ID, updated.Date, updated.StartHour, updated.StartMinute, updated.DurationMinutes, updated.Title), nil
			},
		),
		tool(
			"delete_calendar_event",
			"删除用户的一条个人日程。",
			`{"type":"object","properties":{"id":{"type":"string"}},"required":["id"]}`,
			func(a json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID string `json:"id"`
				}](a)
				if err != nil {
					return "", err
				}
				if err := b.coordinator.DeleteCalendarEvent(v.ID); err != nil {
					return "", err
				}
				return fmt.Sprintf("已删除个人日程 %s。", v.ID), nil
			},
		),
	}
}
