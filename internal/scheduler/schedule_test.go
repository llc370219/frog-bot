package scheduler

import (
	"testing"
	"time"
)

func loadLoc(t *testing.T, name string) *time.Location {
	t.Helper()
	loc, err := time.LoadLocation(name)
	if err != nil {
		t.Fatalf("load location: %v", err)
	}
	return loc
}

func TestValidate(t *testing.T) {
	if err := (Spec{Kind: "monthly"}).Validate(); err == nil {
		t.Fatal("unknown kind should fail")
	}
	if err := (Spec{Kind: Once, Timezone: "Not/AZone", AtLocal: time.Now()}).Validate(); err == nil {
		t.Fatal("bad timezone should fail")
	}
	if err := (Spec{Kind: Once}).Validate(); err == nil {
		t.Fatal("once without at_local should fail")
	}
	if err := (Spec{Kind: Daily, Hour: 24}).Validate(); err == nil {
		t.Fatal("hour 24 should fail")
	}
	if err := (Spec{Kind: Weekly, Hour: 9, Minute: 0}).Validate(); err == nil {
		t.Fatal("weekly without weekdays should fail")
	}
	if err := (Spec{Kind: Weekly, Hour: 9, Minute: 0, Weekdays: []time.Weekday{time.Monday, time.Monday}}).Validate(); err == nil {
		t.Fatal("duplicate weekday should fail")
	}
	if err := (Spec{Kind: Daily, Hour: 9, Minute: 30}).Validate(); err != nil {
		t.Fatal(err)
	}
}

func TestDefaultTimezoneIsShanghai(t *testing.T) {
	loc, err := LoadLocation("")
	if err != nil || loc.String() != DefaultTimezone {
		t.Fatalf("got %v %v", loc, err)
	}
	sh := loadLoc(t, "Asia/Shanghai")
	now := time.Date(2026, 11, 9, 8, 0, 0, 0, sh)
	s := Spec{Kind: Daily, Hour: 9, Minute: 0} // empty tz → Shanghai
	next, ok, err := s.Next(now)
	if err != nil || !ok || next.Location().String() != DefaultTimezone {
		t.Fatalf("next=%v ok=%v err=%v", next, ok, err)
	}
	if !next.Equal(time.Date(2026, 11, 9, 9, 0, 0, 0, sh)) {
		t.Fatalf("got %v", next)
	}
}

func TestOnceNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")
	now := time.Date(2026, 11, 9, 10, 0, 0, 0, loc)
	at := time.Date(2026, 11, 9, 18, 0, 0, 0, time.UTC)
	s := Spec{Kind: Once, Timezone: "Asia/Shanghai", AtLocal: at}

	next, ok, err := s.Next(now)
	if err != nil || !ok {
		t.Fatalf("next: ok=%v err=%v", ok, err)
	}
	want := time.Date(2026, 11, 9, 18, 0, 0, 0, loc)
	if !next.Equal(want) {
		t.Fatalf("got %v want %v", next, want)
	}
	past := Spec{Kind: Once, Timezone: "Asia/Shanghai", AtLocal: time.Date(2026, 11, 9, 9, 0, 0, 0, loc)}
	if _, ok, err := past.Next(now); err != nil || ok {
		t.Fatalf("expired once should be !ok, got ok=%v err=%v", ok, err)
	}
}

func TestDailyNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")
	s := Spec{Kind: Daily, Timezone: "Asia/Shanghai", Hour: 9, Minute: 0}

	now := time.Date(2026, 11, 9, 8, 0, 0, 0, loc)
	next, ok, err := s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 9, 9, 0, 0, 0, loc)) {
		t.Fatalf("got %v ok=%v err=%v", next, ok, err)
	}
	now = time.Date(2026, 11, 9, 9, 0, 0, 0, loc)
	next, ok, err = s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 10, 9, 0, 0, 0, loc)) {
		t.Fatalf("got %v ok=%v err=%v", next, ok, err)
	}
	sUTC := Spec{Kind: Daily, Timezone: "UTC", Hour: 0, Minute: 0}
	nowUTC := time.Date(2026, 11, 9, 0, 0, 0, 0, time.UTC)
	next, ok, err = sUTC.Next(nowUTC)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 10, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("utc next=%v ok=%v err=%v", next, ok, err)
	}
}

func TestWeeklyNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")
	s := Spec{
		Kind: Weekly, Timezone: "Asia/Shanghai", Hour: 9, Minute: 30,
		Weekdays: []time.Weekday{time.Monday, time.Wednesday, time.Friday},
	}
	now := time.Date(2026, 11, 9, 8, 0, 0, 0, loc) // Monday
	next, ok, err := s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 9, 9, 30, 0, 0, loc)) {
		t.Fatalf("mon morning got %v ok=%v err=%v", next, ok, err)
	}
	now = time.Date(2026, 11, 9, 10, 0, 0, 0, loc)
	next, ok, err = s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 11, 9, 30, 0, 0, loc)) {
		t.Fatalf("mon late got %v ok=%v err=%v", next, ok, err)
	}
	now = time.Date(2026, 11, 13, 10, 0, 0, 0, loc) // Friday
	next, ok, err = s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 11, 16, 9, 30, 0, 0, loc)) {
		t.Fatalf("fri late got %v ok=%v err=%v", next, ok, err)
	}
}

func TestDSTSpringForwardAmericaNewYork(t *testing.T) {
	loc := loadLoc(t, "America/New_York")
	s := Spec{Kind: Daily, Timezone: "America/New_York", Hour: 2, Minute: 30}
	now := time.Date(2026, 3, 8, 1, 0, 0, 0, loc)
	next, ok, err := s.Next(now)
	if err != nil || !ok || !next.After(now) || next.Location().String() != "America/New_York" {
		t.Fatalf("unexpected DST result %v ok=%v err=%v", next, ok, err)
	}
}

func TestMonthlyNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")
	s := Spec{Kind: Monthly, Timezone: "Asia/Shanghai", MonthDays: []int{1, 15, 31}, Hour: 9, Minute: 0}
	now := time.Date(2026, 1, 31, 10, 0, 0, 0, loc)
	next, ok, err := s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 2, 1, 9, 0, 0, 0, loc)) {
		t.Fatalf("feb 1 got %v ok=%v err=%v", next, ok, err)
	}
	// Feb has no 31st -> skips to March 1
	now = time.Date(2026, 2, 16, 0, 0, 0, 0, loc)
	next, ok, err = s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 3, 1, 9, 0, 0, 0, loc)) {
		t.Fatalf("mar 1 got %v ok=%v err=%v", next, ok, err)
	}
}

func TestIntervalNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")

	// 1. Plain every 15 minutes
	plain := Spec{Kind: Interval, Timezone: "Asia/Shanghai", IntervalMinutes: 15}
	now := time.Date(2026, 12, 4, 10, 4, 0, 0, loc)
	next, ok, err := plain.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 4, 10, 15, 0, 0, loc)) {
		t.Fatalf("plain interval got %v ok=%v err=%v", next, ok, err)
	}

	// 2. Daytime window 09:00-18:00 every 10 minutes on weekdays only
	win := Spec{
		Kind:            Interval,
		Timezone:        "Asia/Shanghai",
		IntervalMinutes: 10,
		WindowStart:     "09:00",
		WindowEnd:       "18:00",
		Weekdays:        []time.Weekday{time.Monday, time.Tuesday, time.Wednesday, time.Thursday, time.Friday},
	}
	// Friday 17:55 -> 18:00 (inclusive window end)
	friBeforeEnd := time.Date(2026, 12, 4, 17, 55, 0, 0, loc)
	next, ok, err = win.Next(friBeforeEnd)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 4, 18, 0, 0, 0, loc)) {
		t.Fatalf("weekday window end got %v ok=%v err=%v", next, ok, err)
	}
	// Friday 18:00 exact -> rolls over to Monday 09:00
	friEnd := time.Date(2026, 12, 4, 18, 0, 0, 0, loc)
	next, ok, err = win.Next(friEnd)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 7, 9, 0, 0, 0, loc)) {
		t.Fatalf("weekday window rollover got %v ok=%v err=%v", next, ok, err)
	}
	// Friday 09:00 exact -> 09:10
	friStart := time.Date(2026, 12, 4, 9, 0, 0, 0, loc)
	next, ok, err = win.Next(friStart)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 4, 9, 10, 0, 0, loc)) {
		t.Fatalf("window step got %v ok=%v err=%v", next, ok, err)
	}

	// 3. Overnight window 22:00-02:00 every 30 minutes
	night := Spec{Kind: Interval, Timezone: "Asia/Shanghai", IntervalMinutes: 30, WindowStart: "22:00", WindowEnd: "02:00"}
	afterMidnight := time.Date(2026, 12, 5, 0, 10, 0, 0, loc)
	next, ok, err = night.Next(afterMidnight)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 5, 0, 30, 0, 0, loc)) {
		t.Fatalf("overnight got %v ok=%v err=%v", next, ok, err)
	}
}

func TestCronNext(t *testing.T) {
	loc := loadLoc(t, "Asia/Shanghai")
	// Every 5 minutes between 09:00 and 18:55 on Mon-Fri
	s := Spec{Kind: Cron, Timezone: "Asia/Shanghai", CronExpr: "*/5 9-18 * * 1-5"}
	// Friday 18:56 -> Monday 09:00
	now := time.Date(2026, 12, 4, 18, 56, 0, 0, loc)
	next, ok, err := s.Next(now)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 7, 9, 0, 0, 0, loc)) {
		t.Fatalf("cron weekday rollover got %v ok=%v err=%v", next, ok, err)
	}
	// Monday 09:00 -> Monday 09:05
	next, ok, err = s.Next(next)
	if err != nil || !ok || !next.Equal(time.Date(2026, 12, 7, 9, 5, 0, 0, loc)) {
		t.Fatalf("cron step got %v ok=%v err=%v", next, ok, err)
	}

	// Invalid cron fails validation
	if err := (Spec{Kind: Cron, CronExpr: "* * *"}).Validate(); err == nil {
		t.Fatal("short cron should fail")
	}
	if err := (Spec{Kind: Cron, CronExpr: "61 * * * *"}).Validate(); err == nil {
		t.Fatal("minute 61 should fail")
	}
}
