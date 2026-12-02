package bot

import (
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
