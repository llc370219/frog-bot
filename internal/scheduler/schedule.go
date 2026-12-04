// Package scheduler 是 frogbot 的定时唤醒器。
//
// 计算下次触发时间、持久化计划/认领记录，到点把任务交给现有任务队列。
// 本包不调用模型；后端进程不在时无法执行（前端开不开无关）。
package scheduler

import (
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

// DefaultTimezone 是应用级默认时区（IANA）。Spec.Timezone 为空时使用它。
const DefaultTimezone = "Asia/Shanghai"

// Kind 是触发节奏。
type Kind string

const (
	Once     Kind = "once"     // 指定日期时刻只跑一次
	Daily    Kind = "daily"    // 每天固定时刻
	Weekly   Kind = "weekly"   // 每周若干天的固定时刻
	Monthly  Kind = "monthly"  // 每月若干日的固定时刻
	Interval Kind = "interval" // 每隔 N 分钟（可叠加每日时间窗口与星期限制）
	Cron     Kind = "cron"     // 标准 5 段 Cron 表达式（分 时 日 月 周）
)

// Spec 描述一条 Bot 定时任务的触发规则（纯触发点，不含持续时长）。
//
// 时间一律按 Timezone（空 = DefaultTimezone）的墙上时钟理解：
//   - Once: AtLocal（该时区的本地年月日时分秒）
//   - Daily: Hour、Minute（0–23 / 0–59）
//   - Weekly: Weekdays（0=周日 … 6=周六）+ Hour、Minute
//   - Monthly: MonthDays（1..31）+ Hour、Minute
//   - Interval: IntervalMinutes（1..1440），可选 WindowStart / WindowEnd（"HH:MM"），可选 Weekdays（空=每天）
//   - Cron: CronExpr（标准 5 段：分 时 日 月 周）
type Spec struct {
	Kind            Kind           `json:"kind"`
	Timezone        string         `json:"timezone"`
	AtLocal         time.Time      `json:"at_local,omitempty"`
	Hour            int            `json:"hour,omitempty"`
	Minute          int            `json:"minute,omitempty"`
	Weekdays        []time.Weekday `json:"weekdays,omitempty"`
	MonthDays       []int          `json:"month_days,omitempty"`
	IntervalMinutes int            `json:"interval_minutes,omitempty"`
	WindowStart     string         `json:"window_start,omitempty"` // "HH:MM"（可选，需与 WindowEnd 成对出现）
	WindowEnd       string         `json:"window_end,omitempty"`   // "HH:MM"（可选，允许小于 WindowStart 表示跨午夜）
	CronExpr        string         `json:"cron_expr,omitempty"`    // 标准 5 段 Cron：分 时 日 月 周
}

// Validate 检查字段是否合理，不计算下次时间。
func (s Spec) Validate() error {
	switch s.Kind {
	case Once, Daily, Weekly, Monthly, Interval, Cron:
	default:
		return fmt.Errorf("未知节奏 %q（支持 once / daily / weekly / monthly / interval / cron）", s.Kind)
	}
	if _, err := LoadLocation(s.Timezone); err != nil {
		return err
	}
	switch s.Kind {
	case Once:
		if s.AtLocal.IsZero() {
			return errors.New("单次任务需要指定触发时间 at_local")
		}
	case Daily, Weekly, Monthly:
		if s.Hour < 0 || s.Hour > 23 {
			return fmt.Errorf("小时要在 0–23，收到 %d", s.Hour)
		}
		if s.Minute < 0 || s.Minute > 59 {
			return fmt.Errorf("分钟要在 0–59，收到 %d", s.Minute)
		}
		if s.Kind == Weekly {
			if err := validateWeekdays(s.Weekdays, true); err != nil {
				return err
			}
		}
		if s.Kind == Monthly {
			if len(s.MonthDays) == 0 {
				return errors.New("每月任务至少选择一天（1–31）")
			}
			seen := map[int]bool{}
			for _, d := range s.MonthDays {
				if d < 1 || d > 31 {
					return fmt.Errorf("每月日期要在 1–31，收到 %d", d)
				}
				if seen[d] {
					return fmt.Errorf("每月日期重复：%d", d)
				}
				seen[d] = true
			}
		}
	case Interval:
		if s.IntervalMinutes < 1 || s.IntervalMinutes > 1440 {
			return fmt.Errorf("间隔分钟数要在 1–1440，收到 %d", s.IntervalMinutes)
		}
		ws := strings.TrimSpace(s.WindowStart)
		we := strings.TrimSpace(s.WindowEnd)
		if (ws == "") != (we == "") {
			return errors.New("时间窗口的开始和结束时间必须同时设置")
		}
		if ws != "" {
			if _, err := parseHHMM(ws); err != nil {
				return fmt.Errorf("window_start 无效：%w", err)
			}
			if _, err := parseHHMM(we); err != nil {
				return fmt.Errorf("window_end 无效：%w", err)
			}
		}
		if err := validateWeekdays(s.Weekdays, false); err != nil {
			return err
		}
	case Cron:
		if _, err := parseCron5(s.CronExpr); err != nil {
			return err
		}
	}
	return nil
}

func validateWeekdays(days []time.Weekday, required bool) error {
	if required && len(days) == 0 {
		return errors.New("每周任务至少选一天")
	}
	seen := map[time.Weekday]bool{}
	for _, d := range days {
		if d < time.Sunday || d > time.Saturday {
			return fmt.Errorf("星期取值要在 0–6，收到 %d", d)
		}
		if seen[d] {
			return fmt.Errorf("星期重复：%v", d)
		}
		seen[d] = true
	}
	return nil
}

func parseHHMM(raw string) (int, error) {
	parts := strings.Split(strings.TrimSpace(raw), ":")
	if len(parts) != 2 {
		return 0, fmt.Errorf("格式应为 HH:MM，收到 %q", raw)
	}
	h, err1 := strconv.Atoi(parts[0])
	m, err2 := strconv.Atoi(parts[1])
	if err1 != nil || err2 != nil || h < 0 || h > 23 || m < 0 || m > 59 {
		return 0, fmt.Errorf("时间超出范围（00:00–23:59），收到 %q", raw)
	}
	return h*60 + m, nil
}

// Next 返回严格晚于 now 的下一次触发时刻（带该时区的 Location）。
// 单次计划若已过期，返回 ok=false。
func (s Spec) Next(now time.Time) (next time.Time, ok bool, err error) {
	if err := s.Validate(); err != nil {
		return time.Time{}, false, err
	}
	loc, err := LoadLocation(s.Timezone)
	if err != nil {
		return time.Time{}, false, err
	}
	now = now.In(loc)

	switch s.Kind {
	case Once:
		at := WallIn(loc, s.AtLocal)
		if !at.After(now) {
			return time.Time{}, false, nil
		}
		return at, true, nil

	case Daily:
		cand := time.Date(now.Year(), now.Month(), now.Day(), s.Hour, s.Minute, 0, 0, loc)
		if !cand.After(now) {
			cand = cand.AddDate(0, 0, 1)
		}
		return cand, true, nil

	case Weekly:
		days := append([]time.Weekday(nil), s.Weekdays...)
		sort.Slice(days, func(i, j int) bool { return days[i] < days[j] })
		for i := 0; i < 14; i++ {
			d := now.AddDate(0, 0, i)
			if !hasWeekday(days, d.Weekday()) {
				continue
			}
			cand := time.Date(d.Year(), d.Month(), d.Day(), s.Hour, s.Minute, 0, 0, loc)
			if cand.After(now) {
				return cand, true, nil
			}
		}
		return time.Time{}, false, errors.New("每周任务算不出下次时间")

	case Monthly:
		mdays := append([]int(nil), s.MonthDays...)
		sort.Ints(mdays)
		baseYear, baseMonth := now.Year(), now.Month()
		for mOff := 0; mOff <= 48; mOff++ {
			first := time.Date(baseYear, baseMonth+time.Month(mOff), 1, 0, 0, 0, 0, loc)
			daysInMonth := time.Date(first.Year(), first.Month()+1, 0, 0, 0, 0, 0, loc).Day()
			for _, day := range mdays {
				if day > daysInMonth {
					continue
				}
				cand := time.Date(first.Year(), first.Month(), day, s.Hour, s.Minute, 0, 0, loc)
				if cand.After(now) {
					return cand, true, nil
				}
			}
		}
		return time.Time{}, false, errors.New("每月任务算不出下次时间")

	case Interval:
		return nextInterval(s, now, loc)

	case Cron:
		c, err := parseCron5(s.CronExpr)
		if err != nil {
			return time.Time{}, false, err
		}
		return c.next(now, loc)
	}
	return time.Time{}, false, fmt.Errorf("未知节奏 %q", s.Kind)
}

func nextInterval(s Spec, now time.Time, loc *time.Location) (time.Time, bool, error) {
	step := s.IntervalMinutes
	wsRaw := strings.TrimSpace(s.WindowStart)
	weRaw := strings.TrimSpace(s.WindowEnd)
	hasWindow := wsRaw != "" && weRaw != ""

	var startMin, endMin int
	if hasWindow {
		var err error
		if startMin, err = parseHHMM(wsRaw); err != nil {
			return time.Time{}, false, err
		}
		if endMin, err = parseHHMM(weRaw); err != nil {
			return time.Time{}, false, err
		}
	}

	dayAllowed := func(wd time.Weekday) bool {
		if len(s.Weekdays) == 0 {
			return true
		}
		return hasWeekday(s.Weekdays, wd)
	}

	// 非跨午夜 / 无窗口：按当天零点或 window_start 对齐步进
	// 跨午夜窗口（如 22:00–02:00）：从前一天开始检查，确保刚过零点仍命中前一天开启的窗口
	startOffset := 0
	if hasWindow && endMin < startMin {
		startOffset = -1
	}

	for dayOff := startOffset; dayOff <= 14; dayOff++ {
		day := time.Date(now.Year(), now.Month(), now.Day()+dayOff, 0, 0, 0, 0, loc)
		if !dayAllowed(day.Weekday()) {
			continue
		}

		winBegin := day
		var winEnd time.Time
		if !hasWindow {
			winBegin = day
			winEnd = day.Add(24*time.Hour - time.Minute)
		} else {
			winBegin = day.Add(time.Duration(startMin) * time.Minute)
			if endMin >= startMin {
				winEnd = day.Add(time.Duration(endMin) * time.Minute)
			} else {
				// 跨午夜：结束时刻在次日 endMin
				winEnd = day.Add(24*time.Hour + time.Duration(endMin)*time.Minute)
			}
		}

		if !winEnd.After(now) {
			continue
		}

		if winBegin.After(now) {
			return winBegin, true, nil
		}

		// now 落在 [winBegin, winEnd) 内：找到严格大于 now 的最小 winBegin + k*step
		elapsedMin := int(now.Sub(winBegin) / time.Minute)
		k := elapsedMin/step + 1
		cand := winBegin.Add(time.Duration(k*step) * time.Minute)
		if !cand.After(now) {
			cand = cand.Add(time.Duration(step) * time.Minute)
		}
		if !cand.After(winEnd) {
			return cand, true, nil
		}
	}
	return time.Time{}, false, errors.New("间隔任务算不出下次时间")
}

// ==================== 标准 5 段 Cron 解析与计算 ====================

type cron5 struct {
	min       [60]bool
	hour      [24]bool
	dom       [32]bool // 1..31
	month     [13]bool // 1..12
	dow       [7]bool  // 0..6 (0=Sunday)
	domWild   bool
	dowWild   bool
	rawFields []string
}

func parseCron5(expr string) (*cron5, error) {
	fields := strings.Fields(strings.TrimSpace(expr))
	if len(fields) != 5 {
		return nil, fmt.Errorf("Cron 表达式需为 5 段（分 时 日 月 周），收到 %d 段", len(fields))
	}
	c := &cron5{rawFields: fields}
	var err error
	if _, err = parseCronField(fields[0], 0, 59, c.min[:], false); err != nil {
		return nil, fmt.Errorf("Cron 分钟字段无效：%w", err)
	}
	if _, err = parseCronField(fields[1], 0, 23, c.hour[:], false); err != nil {
		return nil, fmt.Errorf("Cron 小时字段无效：%w", err)
	}
	if c.domWild, err = parseCronField(fields[2], 1, 31, c.dom[:], false); err != nil {
		return nil, fmt.Errorf("Cron 日期字段无效：%w", err)
	}
	if _, err = parseCronField(fields[3], 1, 12, c.month[:], false); err != nil {
		return nil, fmt.Errorf("Cron 月份字段无效：%w", err)
	}
	if c.dowWild, err = parseCronField(fields[4], 0, 7, c.dow[:], true); err != nil {
		return nil, fmt.Errorf("Cron 星期字段无效：%w", err)
	}
	return c, nil
}

func parseCronField(field string, minVal, maxVal int, bits []bool, isDow bool) (isWild bool, err error) {
	field = strings.TrimSpace(field)
	if field == "" {
		return false, errors.New("不能为空")
	}
	if field == "*" {
		for v := minVal; v <= maxVal; v++ {
			idx := v
			if isDow && idx == 7 {
				idx = 0
			}
			bits[idx] = true
		}
		return true, nil
	}
	parts := strings.Split(field, ",")
	for _, part := range parts {
		part = strings.TrimSpace(part)
		if part == "" {
			return false, fmt.Errorf("语法错误 %q", field)
		}
		step := 1
		rangePart := part
		if strings.Contains(part, "/") {
			sp := strings.Split(part, "/")
			if len(sp) != 2 {
				return false, fmt.Errorf("步长格式错误 %q", part)
			}
			rangePart = sp[0]
			s, err := strconv.Atoi(sp[1])
			if err != nil || s <= 0 {
				return false, fmt.Errorf("步长必须为正整数：%q", part)
			}
			step = s
		}

		var lo, hi int
		if rangePart == "*" {
			lo, hi = minVal, maxVal
			if isDow {
				hi = 6
			}
		} else if strings.Contains(rangePart, "-") {
			rp := strings.Split(rangePart, "-")
			if len(rp) != 2 {
				return false, fmt.Errorf("范围格式错误 %q", part)
			}
			var err1, err2 error
			lo, err1 = strconv.Atoi(rp[0])
			hi, err2 = strconv.Atoi(rp[1])
			if err1 != nil || err2 != nil {
				return false, fmt.Errorf("数字无效 %q", part)
			}
			if lo < minVal || hi > maxVal || lo > hi {
				return false, fmt.Errorf("范围越界 %q（允许 %d–%d）", part, minVal, maxVal)
			}
		} else {
			v, err := strconv.Atoi(rangePart)
			if err != nil {
				return false, fmt.Errorf("数字无效 %q", part)
			}
			if v < minVal || v > maxVal {
				return false, fmt.Errorf("数值越界 %d（允许 %d–%d）", v, minVal, maxVal)
			}
			lo = v
			if strings.Contains(part, "/") {
				hi = maxVal
				if isDow {
					hi = 6
				}
			} else {
				hi = v
			}
		}

		for v := lo; v <= hi; v += step {
			idx := v
			if isDow && idx == 7 {
				idx = 0
			}
			bits[idx] = true
		}
	}
	return false, nil
}

func (c *cron5) matchDay(t time.Time) bool {
	domOK := c.dom[t.Day()]
	dowOK := c.dow[int(t.Weekday())]
	if c.domWild && c.dowWild {
		return true
	}
	if c.domWild {
		return dowOK
	}
	if c.dowWild {
		return domOK
	}
	return domOK || dowOK
}

func (c *cron5) next(now time.Time, loc *time.Location) (time.Time, bool, error) {
	// 从下一整分钟开始搜索，最多跨 5 年覆盖闰年 2 月 29 日
	t := now.In(loc).Truncate(time.Minute).Add(time.Minute)
	limit := t.AddDate(5, 0, 0)

	for t.Before(limit) {
		if !c.month[int(t.Month())] {
			t = time.Date(t.Year(), t.Month()+1, 1, 0, 0, 0, 0, loc)
			continue
		}
		if !c.matchDay(t) {
			t = time.Date(t.Year(), t.Month(), t.Day()+1, 0, 0, 0, 0, loc)
			continue
		}
		if !c.hour[t.Hour()] {
			t = time.Date(t.Year(), t.Month(), t.Day(), t.Hour()+1, 0, 0, 0, loc)
			continue
		}
		if !c.min[t.Minute()] {
			t = t.Add(time.Minute)
			continue
		}
		return t, true, nil
	}
	return time.Time{}, false, errors.New("Cron 表达式在未来 5 年内没有可触发的时间点")
}

// LoadLocation 解析 IANA 时区；空或 "UTC" 以外的空值使用 DefaultTimezone。
func LoadLocation(name string) (*time.Location, error) {
	if name == "" {
		name = DefaultTimezone
	}
	if name == "UTC" {
		return time.UTC, nil
	}
	loc, err := time.LoadLocation(name)
	if err != nil {
		return nil, fmt.Errorf("时区 %q 无效：%w", name, err)
	}
	return loc, nil
}

// WallIn 把 t 的年月日时分秒按 loc 的墙上时钟重新解释（丢掉原 Location）。
func WallIn(loc *time.Location, t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), t.Hour(), t.Minute(), t.Second(), t.Nanosecond(), loc)
}

func hasWeekday(days []time.Weekday, want time.Weekday) bool {
	for _, d := range days {
		if d == want {
			return true
		}
	}
	return false
}
