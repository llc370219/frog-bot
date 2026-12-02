using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;

namespace Frog.UI;

public enum ScheduleFilterKind { All, Bot, Personal }

/// <summary>
/// Bot 模式右侧栏上半区：日程管理面板（严格同步 macOS / iOS 视觉）：
/// - 顶栏：日历图标 +「日程 · X月」+ 刷新 & 新建按钮
/// - 定高紧凑 `AppleSegmentedControl`（全部 / Bot / 个人）+ `< 今天 >` 胶囊
/// - 7 天周一~周日条（今天珊瑚红高亮 + 有日程日期点标）
/// - 当日日程清单（Bot 自动化日程含圆形 Bot 头像胶囊 + MonochromeSwitch；个人日程含勾选完成）
/// </summary>
public sealed class RightSchedulePanel : Border
{
    private readonly AppModel _model;
    private ScheduleFilterKind _filter = ScheduleFilterKind.All;
    private DateTime _selectedDate = DateTime.Today;

    private readonly Grid _root = new();
    private readonly Border _headerHost = new();
    private readonly StackPanel _calendarBand = new();
    private readonly StackPanel _agendaList = new() { Margin = new Thickness(12, 8, 12, 12) };

    public RightSchedulePanel(AppModel model)
    {
        _model = model;
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(40) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        Grid.SetRow(_headerHost, 0);
        Grid.SetRow(_calendarBand, 1);
        var scroller = Ui.MakeScrollViewer(_agendaList);
        Grid.SetRow(scroller, 2);

        _root.Children.Add(_headerHost);
        _root.Children.Add(_calendarBand);
        _root.Children.Add(scroller);
        Child = _root;
        Refresh();
    }

    public void Refresh()
    {
        var p = ThemeManager.Current;
        Background = p.InspectorCanvasBrush;
        RebuildHeader();
        RebuildCalendarBand();
        RebuildAgenda();
    }

    private void RebuildHeader()
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(12, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(VectorIcons.Create(VectorIcons.Calendar, 14, p.Fg2Brush));
        left.Children.Add(new Border { Width = 7 });
        left.Children.Add(Ui.Label("日程", 13, FontWeights.SemiBold, p.FgBrush, trim: false));
        left.Children.Add(new Border { Width = 5 });
        left.Children.Add(Ui.Label($"· {_selectedDate.Month}月", 12, FontWeights.Normal, p.Fg4Brush, trim: false));
        grid.Children.Add(left);

        var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (_model.ActiveServer is { } srv)
        {
            right.Children.Add(Ui.IconButton(VectorIcons.Refresh, () => _ = _model.Workspace(srv).RefreshSchedulesAsync(), "刷新日程", size: 24, iconSize: 12.5));
            right.Children.Add(Ui.IconButton(VectorIcons.Plus, () => OpenScheduleEditor(srv), "新建日程", size: 24, iconSize: 13));
        }
        Grid.SetColumn(right, 1);
        grid.Children.Add(right);

        _headerHost.BorderBrush = p.LineBrush;
        _headerHost.BorderThickness = new Thickness(0, 0, 0, 1);
        _headerHost.Child = grid;
    }

    private void RebuildCalendarBand()
    {
        var p = ThemeManager.Current;
        _calendarBand.Children.Clear();

        // 筛选 + < 今天 >
        var bar = new Grid { Margin = new Thickness(12, 10, 12, 10) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var seg = Ui.AppleSegmentedControl(
            new (ScheduleFilterKind, string, Geometry?)[]
            {
                (ScheduleFilterKind.All, "全部", null),
                (ScheduleFilterKind.Bot, "Bot", null),
                (ScheduleFilterKind.Personal, "个人", null)
            },
            _filter,
            f => { _filter = f; Refresh(); },
            height: 26, fontSize: 11.5);
        bar.Children.Add(seg);

        var navPanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        navPanel.Children.Add(Ui.IconButton(VectorIcons.ChevronLeft, () => { _selectedDate = _selectedDate.AddDays(-7); Refresh(); }, "上一周", size: 22, iconSize: 11));
        var todayText = Ui.Label("今天", 11.5, FontWeights.SemiBold, p.FgBrush, trim: false);
        todayText.Margin = new Thickness(4, 0, 4, 0);
        todayText.Cursor = Cursors.Hand;
        todayText.MouseLeftButtonUp += (_, e) => { e.Handled = true; _selectedDate = DateTime.Today; Refresh(); };
        navPanel.Children.Add(todayText);
        navPanel.Children.Add(Ui.IconButton(VectorIcons.ChevronRight, () => { _selectedDate = _selectedDate.AddDays(7); Refresh(); }, "下一周", size: 22, iconSize: 11));

        var navCapsule = new Border
        {
            Height = 26,
            CornerRadius = new CornerRadius(13),
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(3, 0, 3, 0),
            Child = navPanel
        };
        Grid.SetColumn(navCapsule, 1);
        bar.Children.Add(navCapsule);
        _calendarBand.Children.Add(bar);

        // 7 天周一~周日条
        int offset = ((int)_selectedDate.DayOfWeek + 6) % 7;
        var monday = _selectedDate.Date.AddDays(-offset);
        string[] wdLabels = ["一", "二", "三", "四", "五", "六", "日"];

        var weekGrid = new Grid { Margin = new Thickness(8, 0, 8, 10) };
        for (int i = 0; i < 7; i++)
            weekGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var ws = _model.ActiveServer is { } srv ? _model.Workspace(srv) : null;

        for (int i = 0; i < 7; i++)
        {
            var day = monday.AddDays(i);
            bool isToday = day == DateTime.Today;
            bool isSelected = day == _selectedDate.Date;
            bool hasEvents = ws is not null && (MatchesBotSchedules(ws, day).Count > 0 || MatchesPersonalEvents(ws, day).Count > 0);

            var cell = new StackPanel
            {
                HorizontalAlignment = HorizontalAlignment.Center,
                Cursor = Cursors.Hand,
                Background = Brushes.Transparent
            };
            var wd = Ui.Label(wdLabels[i], 10.5, isToday ? FontWeights.SemiBold : FontWeights.Normal, isToday ? p.FgBrush : p.Fg4Brush, trim: false);
            wd.HorizontalAlignment = HorizontalAlignment.Center;
            cell.Children.Add(wd);
            cell.Children.Add(new Border { Height = 4 });

            var badgeBg = isToday ? p.CalendarTodayBrush : (isSelected ? p.S2Brush : Brushes.Transparent);
            var badgeFg = isToday ? Brushes.White : (isSelected ? p.FgBrush : p.Fg2Brush);
            var dayBadge = new Border
            {
                Width = 26,
                Height = 26,
                CornerRadius = new CornerRadius(8),
                Background = badgeBg,
                BorderBrush = isSelected && !isToday ? p.LineStrongBrush : Brushes.Transparent,
                BorderThickness = new Thickness(1),
                Child = new TextBlock
                {
                    Text = day.Day.ToString(),
                    FontFamily = ThemeManager.UiFont,
                    FontSize = 12,
                    FontWeight = isToday || isSelected ? FontWeights.SemiBold : FontWeights.Medium,
                    Foreground = badgeFg,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };
            cell.Children.Add(dayBadge);
            cell.Children.Add(new Border { Height = 3 });
            cell.Children.Add(new Ellipse
            {
                Width = 4, Height = 4,
                Fill = hasEvents ? p.Fg3Brush : Brushes.Transparent,
                HorizontalAlignment = HorizontalAlignment.Center
            });

            var capturedDay = day;
            cell.MouseLeftButtonUp += (_, e) => { e.Handled = true; _selectedDate = capturedDay; Refresh(); };
            Grid.SetColumn(cell, i);
            weekGrid.Children.Add(cell);
        }

        _calendarBand.Children.Add(weekGrid);
        _calendarBand.Children.Add(Ui.DividerH(p));
    }

    private void RebuildAgenda()
    {
        var p = ThemeManager.Current;
        _agendaList.Children.Clear();

        var srv = _model.ActiveServer;
        var ws = srv is not null ? _model.Workspace(srv) : null;

        var dayTitle = _selectedDate.Date == DateTime.Today
            ? $"今天 · {_selectedDate.Month}月{_selectedDate.Day}日"
            : $"{_selectedDate.Month}月{_selectedDate.Day}日";

        var hdr = new Grid { Margin = new Thickness(0, 2, 0, 8) };
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hdr.Children.Add(Ui.Label(dayTitle, 12.5, FontWeights.SemiBold, p.FgBrush));
        if (srv is not null)
        {
            var plus = Ui.IconButton(VectorIcons.Plus, () => OpenScheduleEditor(srv), "在此日期新建日程", size: 22, iconSize: 11);
            Grid.SetColumn(plus, 1);
            hdr.Children.Add(plus);
        }
        _agendaList.Children.Add(hdr);

        if (ws is null)
        {
            _agendaList.Children.Add(Ui.Label("连接主机后自动同步日程", 12, FontWeights.Normal, p.Fg4Brush));
            return;
        }

        var botList = _filter == ScheduleFilterKind.Personal ? new List<AggregatedSchedule>() : MatchesBotSchedules(ws, _selectedDate.Date);
        var personalList = _filter == ScheduleFilterKind.Bot ? new List<PersonalCalendarEvent>() : MatchesPersonalEvents(ws, _selectedDate.Date);

        if (botList.Count == 0 && personalList.Count == 0)
        {
            _agendaList.Children.Add(Ui.Label("暂无日程安排", 12, FontWeights.Normal, p.Fg4Brush));
            return;
        }

        foreach (var s in botList)
        {
            _agendaList.Children.Add(BuildBotScheduleRow(ws, s));
        }
        foreach (var ev in personalList)
        {
            _agendaList.Children.Add(BuildPersonalEventRow(ws, ev));
        }
    }

    private UIElement BuildBotScheduleRow(HostWorkspaceStore ws, AggregatedSchedule s)
    {
        var p = ThemeManager.Current;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel();
        left.Children.Add(Ui.Label(s.Title, 12.5, FontWeights.SemiBold, s.Enabled ? p.FgBrush : p.Fg4Brush));
        left.Children.Add(new Border { Height = 3 });

        var meta = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var timeStr = $"{s.Hour ?? 0:D2}:{s.Minute ?? 0:D2}";
        meta.Children.Add(Ui.Label(timeStr, 11, FontWeights.Medium, p.Fg3Brush, trim: false));
        meta.Children.Add(new Border { Width = 6 });
        var botProfile = new BotProfile { Id = s.BotId, Name = s.BotName, AvatarSlot = s.BotAvatarSlot };
        var botPillRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        botPillRow.Children.Add(AvatarWidgets.BotAvatar(botProfile, 14, forceCircleBacking: true));
        botPillRow.Children.Add(new Border { Width = 4 });
        botPillRow.Children.Add(Ui.Label(s.BotName, 10.5, FontWeights.Medium, p.Fg2Brush, trim: false));
        meta.Children.Add(new Border
        {
            Background = p.S1Brush,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(4, 1, 6, 1),
            Child = botPillRow
        });
        left.Children.Add(meta);
        grid.Children.Add(left);

        var sw = Ui.MonochromeSwitch(s.Enabled, next => _ = ws.ToggleBotScheduleAsync(s.BotId, s.Id, next));
        Grid.SetColumn(sw, 2);
        grid.Children.Add(sw);

        var card = new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(10, 8, 10, 8),
            Margin = new Thickness(0, 0, 0, 6),
            Child = grid
        };

        var cm = new ContextMenu();
        var runNow = new MenuItem { Header = "立即运行一次" };
        runNow.Click += (_, _) => _ = ws.RunBotScheduleNowAsync(s.BotId, s.Id);
        cm.Items.Add(runNow);
        var del = new MenuItem { Header = "删除计划" };
        del.Click += (_, _) => _ = ws.DeleteBotScheduleAsync(s.BotId, s.Id);
        cm.Items.Add(del);
        card.ContextMenu = cm;
        return card;
    }

    private UIElement BuildPersonalEventRow(HostWorkspaceStore ws, PersonalCalendarEvent ev)
    {
        var p = ThemeManager.Current;
        bool done = ev.Completed == true;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var chk = new Border
        {
            Width = 16, Height = 16,
            CornerRadius = new CornerRadius(4),
            Background = done ? p.AccentBrush : Brushes.Transparent,
            BorderBrush = done ? p.AccentBrush : p.LineStrongBrush,
            BorderThickness = new Thickness(1.2),
            Cursor = Cursors.Hand,
            VerticalAlignment = VerticalAlignment.Center,
            Child = done ? VectorIcons.Create(VectorIcons.Check, 10, p.AccentFgBrush) : null
        };
        chk.MouseLeftButtonUp += (_, e) =>
        {
            e.Handled = true;
            ev.Completed = !done;
            _ = ws.UpdatePersonalEventAsync(ev);
        };
        grid.Children.Add(chk);

        var info = new StackPanel();
        info.Children.Add(Ui.Label(ev.Title, 12.5, FontWeights.Medium, done ? p.Fg4Brush : p.FgBrush));
        info.Children.Add(Ui.Label($"{ev.StartHour:D2}:{ev.StartMinute:D2} · {ev.DurationMinutes} 分钟", 10.5, FontWeights.Normal, p.Fg4Brush));
        Grid.SetColumn(info, 2);
        grid.Children.Add(info);

        var card = new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(10, 8, 10, 8),
            Margin = new Thickness(0, 0, 0, 6),
            Child = grid
        };
        var cm = new ContextMenu();
        var del = new MenuItem { Header = "删除个人日程" };
        del.Click += (_, _) => _ = ws.DeletePersonalEventAsync(ev.Id);
        cm.Items.Add(del);
        card.ContextMenu = cm;
        return card;
    }

    private static List<AggregatedSchedule> MatchesBotSchedules(HostWorkspaceStore ws, DateTime date)
    {
        var dayStr = date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        int wd = (int)date.DayOfWeek; // 0 = Sun
        return ws.BotSchedules.Where(s =>
        {
            var kind = (s.Kind ?? "daily").ToLowerInvariant();
            if (kind == "daily") return true;
            if (kind == "weekly") return s.Weekdays is null || s.Weekdays.Count == 0 || s.Weekdays.Contains(wd);
            if (kind == "once")
                return (!string.IsNullOrEmpty(s.AtLocal) && s.AtLocal.StartsWith(dayStr, StringComparison.Ordinal))
                    || (!string.IsNullOrEmpty(s.NextRunLocal) && s.NextRunLocal.StartsWith(dayStr, StringComparison.Ordinal));
            return true;
        }).OrderBy(s => (s.Hour ?? 0) * 60 + (s.Minute ?? 0)).ToList();
    }

    private static List<PersonalCalendarEvent> MatchesPersonalEvents(HostWorkspaceStore ws, DateTime date)
    {
        var dayStr = date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        return ws.PersonalEvents.Where(ev =>
        {
            var rule = (ev.RepeatRule ?? "once").ToLowerInvariant();
            if (rule == "daily") return true;
            if (rule == "weekdays") return date.DayOfWeek is >= DayOfWeek.Monday and <= DayOfWeek.Friday;
            if (rule == "weekly" && DateTime.TryParse(ev.Date, out var orig)) return orig.DayOfWeek == date.DayOfWeek;
            return ev.Date == dayStr;
        }).OrderBy(ev => ev.StartHour * 60 + ev.StartMinute).ToList();
    }

    private void OpenScheduleEditor(ServerEntry srv)
    {
        var ws = _model.Workspace(srv);
        var p = ThemeManager.Current;
        var win = new Window
        {
            Title = "新建日程",
            Width = 380,
            Height = 380,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Owner = Window.GetWindow(this),
            Background = p.BgBrush,
            ResizeMode = ResizeMode.NoResize
        };
        Native.Win32Chrome.ApplyModernFrame(win, p.IsDark);

        bool isBotMode = true;
        var titleBox = Ui.MakeInput();
        var promptBox = Ui.MakeInput(multiLine: true, minHeight: 68);
        var hourBox = Ui.MakeInput("9");
        var minBox = Ui.MakeInput("0");
        var botCombo = new ComboBox { Height = 30 };
        foreach (var b in ws.LocalBots) botCombo.Items.Add(new ComboBoxItem { Content = b.Name, Tag = b.Id });
        if (botCombo.Items.Count > 0) botCombo.SelectedIndex = 0;

        var form = new StackPanel { Margin = new Thickness(18) };
        var modeHost = new Border { Margin = new Thickness(0, 0, 0, 10) };
        var botSection = new StackPanel();
        botSection.Children.Add(Ui.Label("执行 Bot", 11.5, FontWeights.Medium, p.Fg3Brush));
        botSection.Children.Add(botCombo);
        botSection.Children.Add(new Border { Height = 8 });
        botSection.Children.Add(Ui.Label("自动化指令 Prompt", 11.5, FontWeights.Medium, p.Fg3Brush));
        botSection.Children.Add(promptBox);

        void RebuildToggle()
        {
            modeHost.Child = Ui.AppleSegmentedControl(
                new (bool, string, Geometry?)[] { (true, "Bot 定时任务", null), (false, "个人日程", null) },
                isBotMode,
                v => { isBotMode = v; botSection.Visibility = v ? Visibility.Visible : Visibility.Collapsed; RebuildToggle(); });
        }
        RebuildToggle();
        form.Children.Add(modeHost);

        form.Children.Add(Ui.Label("标题", 11.5, FontWeights.Medium, p.Fg3Brush));
        form.Children.Add(titleBox);
        form.Children.Add(new Border { Height = 8 });

        var timeGrid = new Grid();
        timeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        timeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        timeGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var hCol = new StackPanel(); hCol.Children.Add(Ui.Label("小时 (0-23)", 11, FontWeights.Medium, p.Fg3Brush)); hCol.Children.Add(hourBox);
        var mCol = new StackPanel(); mCol.Children.Add(Ui.Label("分钟 (0-59)", 11, FontWeights.Medium, p.Fg3Brush)); mCol.Children.Add(minBox);
        Grid.SetColumn(hCol, 0); Grid.SetColumn(mCol, 2);
        timeGrid.Children.Add(hCol); timeGrid.Children.Add(mCol);
        form.Children.Add(timeGrid);
        form.Children.Add(new Border { Height = 8 });
        form.Children.Add(botSection);
        form.Children.Add(new Border { Height = 14 });

        var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        btns.Children.Add(Ui.PillButton("取消", PillButtonKind.Ghost, () => win.Close(), compact: true));
        btns.Children.Add(new Border { Width = 6 });
        btns.Children.Add(Ui.PillButton("保存", PillButtonKind.Primary, () =>
        {
            var title = titleBox.Text.Trim();
            if (string.IsNullOrEmpty(title)) return;
            int hh = int.TryParse(hourBox.Text, out var h) ? Math.Clamp(h, 0, 23) : 9;
            int mm = int.TryParse(minBox.Text, out var m) ? Math.Clamp(m, 0, 59) : 0;
            if (isBotMode && botCombo.SelectedItem is ComboBoxItem ci && ci.Tag is string botId)
            {
                _ = ws.CreateBotScheduleAsync(botId, new ScheduleDraftPayload
                {
                    Title = title,
                    Prompt = string.IsNullOrWhiteSpace(promptBox.Text) ? title : promptBox.Text.Trim(),
                    Kind = "daily",
                    Hour = hh,
                    Minute = mm
                });
            }
            else
            {
                _ = ws.CreatePersonalEventAsync(new PersonalCalendarEvent
                {
                    Title = title,
                    Date = _selectedDate.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
                    StartHour = hh,
                    StartMinute = mm,
                    DurationMinutes = 30,
                    RepeatRule = "once"
                });
            }
            win.Close();
        }, compact: true));
        form.Children.Add(btns);

        win.Content = form;
        win.ShowDialog();
    }
}
