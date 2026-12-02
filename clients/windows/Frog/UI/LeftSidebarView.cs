using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// 左侧导航栏（严格复刻重构后 macOS / iOS 视觉）：
/// - 顶栏：折叠侧边栏 + 前进/后退 + Bot/Coding 两段胶囊切换
/// - 搜索框 + 二级筛选/额度弹窗（含 Coding Agent 筛选 + 圆形额度环）+ 快速新建
/// - Bot 模式：可折叠 置顶 / 最近 列表（圆形 Bot 头像、状态点、最新摘要、时间、蓝色未读角标）
/// - Coding 模式：三级折叠树（项目 -> Agent -> 会话）
/// - 底部栏：左下机器/主机切换器 + 右下设置按钮（无自动调度器、无浏览器按钮）
/// </summary>
public sealed class LeftSidebarView : Border
{
    private readonly AppModel _model;
    private readonly Action _onToggleSidebar;
    private readonly Action _onOpenSettings;
    private readonly Action<ServerEntry?> _onOpenServerDialog;
    private readonly Action<ServerEntry, BotProfile?> _onOpenBotEditor;
    private readonly Action<ServerEntry> _onOpenNewProject;

    private string _search = "";
    private bool _pinnedCollapsed;
    private bool _recentCollapsed;
    private readonly HashSet<string> _collapsedProjects = new();
    private readonly HashSet<string> _collapsedAgents = new();

    private readonly Grid _rootGrid = new();
    private readonly Border _topBarHost = new();
    private readonly StackPanel _searchBarHost = new();
    private readonly StackPanel _listPanel = new();
    private readonly Border _footerHost = new();
    private TextBox? _searchBox;

    public LeftSidebarView(
        AppModel model,
        Action onToggleSidebar,
        Action onOpenSettings,
        Action<ServerEntry?> onOpenServerDialog,
        Action<ServerEntry, BotProfile?> onOpenBotEditor,
        Action<ServerEntry> onOpenNewProject)
    {
        _model = model;
        _onToggleSidebar = onToggleSidebar;
        _onOpenSettings = onOpenSettings;
        _onOpenServerDialog = onOpenServerDialog;
        _onOpenBotEditor = onOpenBotEditor;
        _onOpenNewProject = onOpenNewProject;

        _rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) }); // Topbar
        _rootGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });     // Search
        _rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // List
        _rootGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });     // Divider
        _rootGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(46) }); // Bottom Footer

        Grid.SetRow(_topBarHost, 0);
        Grid.SetRow(_searchBarHost, 1);
        var scroller = Ui.MakeScrollViewer(_listPanel);
        Grid.SetRow(scroller, 2);
        Grid.SetRow(_footerHost, 4);

        _rootGrid.Children.Add(_topBarHost);
        _rootGrid.Children.Add(_searchBarHost);
        _rootGrid.Children.Add(scroller);
        _rootGrid.Children.Add(_footerHost);

        Child = _rootGrid;
        RebuildAll();
    }

    public void Refresh()
    {
        var p = ThemeManager.Current;
        Background = p.SidebarBrush;
        RebuildTopBar();
        RebuildList();
        RebuildFooter();
    }

    public void RebuildAll()
    {
        var p = ThemeManager.Current;
        Background = p.SidebarBrush;
        RebuildTopBar();
        RebuildSearchRow();
        RebuildList();
        RebuildFooter();
    }

    private void RebuildTopBar()
    {
        var p = ThemeManager.Current;
        var row = new Grid { Margin = new Thickness(10, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var leftTools = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        leftTools.Children.Add(Ui.IconButton(VectorIcons.SidebarLeft, _onToggleSidebar, "收起左侧栏 (Ctrl+Alt+S)"));
        leftTools.Children.Add(new Border { Width = 2 });
        leftTools.Children.Add(Ui.IconButton(VectorIcons.ChevronLeft, () => _model.GoBack(), "后退 (Alt+←)", size: 24, iconSize: 13, enabled: _model.CanGoBack));
        leftTools.Children.Add(Ui.IconButton(VectorIcons.ChevronRight, () => _model.GoForward(), "前进 (Alt+→)", size: 24, iconSize: 13, enabled: _model.CanGoForward));
        Grid.SetColumn(leftTools, 0);
        row.Children.Add(leftTools);

        var modeSwitch = Ui.AppleSegmentedControl(
            new (WorkspaceMode, string, Geometry?)[]
            {
                (WorkspaceMode.Bot, "", VectorIcons.BotChat),
                (WorkspaceMode.Coding, "", VectorIcons.CodingBraces)
            },
            _model.Mode,
            m => _model.SetMode(m),
            height: 28);
        Grid.SetColumn(modeSwitch, 2);
        row.Children.Add(modeSwitch);

        _topBarHost.BorderBrush = p.LineBrush;
        _topBarHost.BorderThickness = new Thickness(0, 0, 0, 1);
        _topBarHost.Child = row;
    }

    private void RebuildSearchRow()
    {
        var p = ThemeManager.Current;
        _searchBarHost.Children.Clear();

        var grid = new Grid { Margin = new Thickness(10, 8, 10, 8) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(6) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(4) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var (searchBorder, tb) = Ui.MakeSearchBox("搜索 Bot、项目或会话…", _search, txt =>
        {
            _search = txt;
            RebuildList();
        });
        _searchBox = tb;
        Grid.SetColumn(searchBorder, 0);
        grid.Children.Add(searchBorder);

        Border? filterBtn = null;
        filterBtn = Ui.IconButton(VectorIcons.Sliders, () =>
        {
            if (filterBtn is not null) ShowFilterAndQuotaPopup(filterBtn);
        }, "筛选与额度");
        filterBtn.Background = p.S1Brush;
        filterBtn.BorderBrush = p.LineBrush;
        filterBtn.BorderThickness = new Thickness(1);
        Grid.SetColumn(filterBtn, 2);
        grid.Children.Add(filterBtn);

        var plusBtn = Ui.IconButton(VectorIcons.Plus, HandleQuickCreate, _model.Mode == WorkspaceMode.Bot ? "新建 Bot" : "新建 Coding 对话");
        plusBtn.Background = p.S1Brush;
        plusBtn.BorderBrush = p.LineBrush;
        plusBtn.BorderThickness = new Thickness(1);
        Grid.SetColumn(plusBtn, 4);
        grid.Children.Add(plusBtn);

        _searchBarHost.Children.Add(grid);
    }

    private void HandleQuickCreate()
    {
        var srv = _model.ActiveServer;
        if (srv is null) { _onOpenServerDialog(null); return; }
        if (_model.Mode == WorkspaceMode.Bot)
        {
            _onOpenBotEditor(srv, null);
        }
        else
        {
            var agy = _model.Agy(srv);
            if (agy.DefaultTargetProject is null)
            {
                _onOpenNewProject(srv);
                return;
            }
            _ = Task.Run(async () =>
            {
                try
                {
                    var s = await agy.CreateSessionAsync();
                    Application.Current.Dispatcher.Invoke(() => _model.SelectCodingSession(srv.Id, s));
                }
                catch { }
            });
        }
    }

    /// <summary>
    /// 二级菜单弹窗：Coding 模式下内置 Agent CLI 筛选（不再占用侧边栏行），并展示当前主机实时用量额度环。
    /// </summary>
    private void ShowFilterAndQuotaPopup(UIElement anchor)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 270 };
        Popup? popup = null;

        var srv = _model.ActiveServer;
        if (srv is not null && _model.Mode == WorkspaceMode.Coding)
        {
            var agy = _model.Agy(srv);
            root.Children.Add(Ui.Label("Coding Agent 筛选", 11.5, FontWeights.SemiBold, p.Fg2Brush));
            root.Children.Add(new Border { Height = 6 });

            var wrap = new WrapPanel { Orientation = Orientation.Horizontal };
            var cur = agy.EffectiveAgentFilter;
            var allChip = Ui.AppleFilterChip("全部", cur == AgyStore.AllAgentsId, () =>
            {
                agy.SetAgentFilter(AgyStore.AllAgentsId);
                popup?.SetCurrentValue(Popup.IsOpenProperty, false);
            }, compact: true);
            allChip.Margin = new Thickness(0, 0, 5, 5);
            wrap.Children.Add(allChip);

            var agents = agy.InstalledAgents.Count > 0
                ? agy.InstalledAgents.Select(a => (a.Id, a.Name)).ToList()
                : CodingAgentMeta.OrderedIds.Select(id => (id, CodingAgentMeta.DisplayName(id))).ToList();

            foreach (var (id, name) in agents)
            {
                bool active = string.Equals(cur, id, StringComparison.OrdinalIgnoreCase);
                var chip = Ui.AppleFilterChip(name, active, () =>
                {
                    _ = agy.SelectAgentAsync(id);
                    popup?.SetCurrentValue(Popup.IsOpenProperty, false);
                }, leading: AvatarWidgets.AgentIcon(id, 13), compact: true);
                chip.Margin = new Thickness(0, 0, 5, 5);
                wrap.Children.Add(chip);
            }
            root.Children.Add(wrap);
            root.Children.Add(new Border { Height = 6 });
            root.Children.Add(Ui.DividerH(p));
            root.Children.Add(new Border { Height = 8 });
        }

        // 用量额度区
        var qHeader = new Grid();
        qHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        qHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        qHeader.Children.Add(Ui.Label("额度与余额", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        if (srv is not null)
        {
            var refBtn = Ui.IconButton(VectorIcons.Refresh, () => _ = _model.Workspace(srv).RefreshUsageAsync(), "刷新额度", size: 22, iconSize: 11);
            Grid.SetColumn(refBtn, 1);
            qHeader.Children.Add(refBtn);
        }
        root.Children.Add(qHeader);
        root.Children.Add(new Border { Height = 6 });

        var ws = srv is not null ? _model.Workspace(srv) : null;
        if (ws is null || ws.UsageItems.Count == 0)
        {
            root.Children.Add(Ui.Label("暂无已上报的 CLI / API 额度数据", 11.5, FontWeights.Normal, p.Fg4Brush));
        }
        else
        {
            foreach (var item in ws.UsageItems.Take(6))
            {
                var row = new Grid { Margin = new Thickness(0, 3, 0, 3) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                var left = new StackPanel();
                left.Children.Add(Ui.Label(item.Name, 12, FontWeights.Medium, p.FgBrush));
                if (!string.IsNullOrEmpty(item.UsedText))
                    left.Children.Add(Ui.Label(item.UsedText, 10.5, FontWeights.Normal, p.Fg4Brush));
                Grid.SetColumn(left, 0);
                row.Children.Add(left);

                var rings = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
                foreach (var w in item.DisplayWindows.Take(2))
                {
                    rings.Children.Add(BuildQuotaRing(w.RemainingPct, w.Label));
                }
                Grid.SetColumn(rings, 1);
                row.Children.Add(rings);
                root.Children.Add(row);
            }
        }

        popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }

    private static StackPanel BuildQuotaRing(double pct, string label)
    {
        var p = ThemeManager.Current;
        double clamped = Math.Clamp(pct, 0, 100);
        var color = clamped < 15 ? p.StatusDangerBrush : clamped < 35 ? p.StatusWarnBrush : p.StatusOnlineBrush;

        var ring = new Grid { Width = 28, Height = 28, Margin = new Thickness(4, 0, 0, 0) };
        ring.Children.Add(new Ellipse { Stroke = p.S2Brush, StrokeThickness = 2.6 });

        if (clamped > 0)
        {
            double angle = clamped / 100.0 * 359.9;
            double rad = (angle - 90) * Math.PI / 180.0;
            double r = 12.2, cx = 14, cy = 14;
            var start = new Point(cx, cy - r);
            var end = new Point(cx + r * Math.Cos(rad), cy + r * Math.Sin(rad));
            var fig = new PathFigure { StartPoint = start };
            fig.Segments.Add(new ArcSegment(end, new Size(r, r), 0, angle > 180, SweepDirection.Clockwise, true));
            var geo = new PathGeometry([fig]);
            ring.Children.Add(new System.Windows.Shapes.Path { Data = geo, Stroke = color, StrokeThickness = 2.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round });
        }

        var pctText = Ui.Label($"{(int)Math.Round(clamped)}", 8.5, FontWeights.SemiBold, p.Fg2Brush, trim: false);
        pctText.HorizontalAlignment = HorizontalAlignment.Center;
        pctText.VerticalAlignment = VerticalAlignment.Center;
        ring.Children.Add(pctText);

        var wrap = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center };
        wrap.Children.Add(ring);
        if (!string.IsNullOrEmpty(label))
        {
            var lb = Ui.Label(label, 9, FontWeights.Normal, p.Fg4Brush, trim: false);
            lb.HorizontalAlignment = HorizontalAlignment.Center;
            wrap.Children.Add(lb);
        }
        return wrap;
    }

    // MARK: - 列表主体

    private void RebuildList()
    {
        _listPanel.Children.Clear();
        var srv = _model.ActiveServer;
        if (srv is null)
        {
            var empty = new StackPanel { Margin = new Thickness(16, 28, 16, 16), HorizontalAlignment = HorizontalAlignment.Center };
            empty.Children.Add(Ui.Label("尚未连接主机", 13, FontWeights.SemiBold, ThemeManager.Current.Fg2Brush));
            empty.Children.Add(new Border { Height = 6 });
            empty.Children.Add(Ui.PillButton("添加服务器", PillButtonKind.Primary, () => _onOpenServerDialog(null), compact: true));
            _listPanel.Children.Add(empty);
            return;
        }

        if (_model.Mode == WorkspaceMode.Bot)
            BuildBotList(srv);
        else
            BuildCodingTree(srv);
    }

    private void BuildBotList(ServerEntry srv)
    {
        var p = ThemeManager.Current;
        var q = _search.Trim();

        var allBots = new List<(DeviceGroup Group, BotProfile Bot, BotRef Ref, BotSession? Session, double LastTime)>();
        foreach (var group in srv.Devices)
        {
            foreach (var bot in group.Bots)
            {
                if (!string.IsNullOrEmpty(q) &&
                    !bot.Name.Contains(q, StringComparison.OrdinalIgnoreCase) &&
                    !group.Name.Contains(q, StringComparison.OrdinalIgnoreCase))
                    continue;
                var bref = new BotRef(srv.Id, group.Id, bot.Id);
                var sess = _model.Session(bref);
                var (_, ts) = sess?.LatestPreview() ?? ("", 0);
                allBots.Add((group, bot, bref, sess, ts));
            }
        }

        var pinned = allBots.Where(x => _model.IsPinned(x.Ref)).OrderByDescending(x => x.LastTime).ToList();
        var recent = allBots.Where(x => !_model.IsPinned(x.Ref)).OrderByDescending(x => x.LastTime).ToList();

        if (pinned.Count > 0)
        {
            _listPanel.Children.Add(BuildSectionHeader("置顶", pinned.Count, _pinnedCollapsed, () => { _pinnedCollapsed = !_pinnedCollapsed; RebuildList(); }));
            if (!_pinnedCollapsed)
            {
                foreach (var item in pinned) _listPanel.Children.Add(BuildBotRow(srv, item.Group, item.Bot, item.Ref, item.Session));
            }
        }

        _listPanel.Children.Add(BuildSectionHeader("最近", recent.Count, _recentCollapsed, () => { _recentCollapsed = !_recentCollapsed; RebuildList(); }));
        if (!_recentCollapsed)
        {
            if (recent.Count == 0 && pinned.Count == 0)
            {
                var msg = srv.Status == ServerStatus.NeedsLogin ? "当前主机需要登录" :
                          !srv.IsOnline ? "正在连接主机…" : "暂无匹配的 Bot";
                var empty = Ui.Label(msg, 12, FontWeights.Normal, p.Fg4Brush);
                empty.Margin = new Thickness(16, 12, 16, 12);
                _listPanel.Children.Add(empty);
            }
            else
            {
                foreach (var item in recent) _listPanel.Children.Add(BuildBotRow(srv, item.Group, item.Bot, item.Ref, item.Session));
            }
        }
    }

    private UIElement BuildSectionHeader(string title, int count, bool collapsed, Action onToggle)
    {
        var p = ThemeManager.Current;
        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Margin = new Thickness(12, 6, 12, 4),
            Cursor = Cursors.Hand,
            Background = Brushes.Transparent
        };
        row.Children.Add(VectorIcons.Create(collapsed ? VectorIcons.ChevronRight : VectorIcons.ChevronDown, 10, p.Fg4Brush));
        row.Children.Add(new Border { Width = 5 });
        row.Children.Add(Ui.Label(title, 11, FontWeights.SemiBold, p.Fg4Brush));
        row.Children.Add(new Border { Width = 4 });
        row.Children.Add(Ui.Label(count.ToString(), 10.5, FontWeights.Normal, p.Fg4Brush));
        row.MouseLeftButtonUp += (_, e) => { e.Handled = true; onToggle(); };
        return row;
    }

    private UIElement BuildBotRow(ServerEntry srv, DeviceGroup group, BotProfile bot, BotRef bref, BotSession? sess)
    {
        var p = ThemeManager.Current;
        bool selected = _model.Mode == WorkspaceMode.Bot && _model.BotSelection == bref;
        var (preview, ts) = sess?.LatestPreview() ?? ("", 0);
        if (string.IsNullOrEmpty(preview))
            preview = group.Id == "local" ? (bot.Instructions ?? "点击开始对话") : $"来自 {group.Name}";
        int unread = _model.UnreadCounts.GetValueOrDefault(bref.Key);
        bool busy = sess is { Busy: true } || sess is { Working: true };
        bool warn = (sess?.PendingApprovals ?? 0) > 0;

        var grid = new Grid { Margin = new Thickness(8, 7, 8, 7) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        // 头像 + 右下状态点
        var avatarWrap = new Grid { Width = 36, Height = 36, VerticalAlignment = VerticalAlignment.Center };
        avatarWrap.Children.Add(AvatarWidgets.BotAvatar(bot, 36));
        var statusColor = warn ? p.StatusWarnBrush : busy ? p.StatusBusyBrush : (group.Online ? p.StatusOnlineBrush : p.Fg4Brush);
        avatarWrap.Children.Add(new Ellipse
        {
            Width = 9,
            Height = 9,
            Fill = statusColor,
            Stroke = p.SidebarBrush,
            StrokeThickness = 1.6,
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Bottom
        });
        Grid.SetColumn(avatarWrap, 0);
        grid.Children.Add(avatarWrap);

        // 右侧两行
        var textStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };

        var line1 = new Grid();
        line1.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line1.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line1.Children.Add(Ui.Label(bot.Name, 13, selected ? FontWeights.SemiBold : FontWeights.Medium, p.FgBrush));
        if (ts > 0)
        {
            var tm = Ui.Label(Fmt.ChatListTime(ts), 10.5, FontWeights.Normal, p.Fg4Brush, trim: false);
            Grid.SetColumn(tm, 1);
            line1.Children.Add(tm);
        }
        textStack.Children.Add(line1);
        textStack.Children.Add(new Border { Height = 2 });

        var line2 = new Grid();
        line2.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line2.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        line2.Children.Add(Ui.Label(preview, 11.5, FontWeights.Normal, warn ? p.StatusWarnBrush : p.Fg3Brush));
        if (unread > 0)
        {
            var badge = new Border
            {
                MinWidth = 17,
                Height = 17,
                CornerRadius = new CornerRadius(8.5),
                Background = p.UnreadBadgeBrush,
                Padding = new Thickness(5, 0, 5, 0),
                Margin = new Thickness(6, 0, 0, 0),
                Child = Ui.Label(unread > 99 ? "99+" : unread.ToString(), 10, FontWeights.SemiBold, Brushes.White, trim: false)
            };
            Grid.SetColumn(badge, 1);
            line2.Children.Add(badge);
        }
        textStack.Children.Add(line2);
        Grid.SetColumn(textStack, 2);
        grid.Children.Add(textStack);

        var bg = selected ? p.CardHoverBrush : Brushes.Transparent;
        var container = new Border
        {
            Margin = new Thickness(6, 1, 6, 1),
            CornerRadius = new CornerRadius(10),
            Background = bg,
            Cursor = Cursors.Hand,
            Child = grid
        };
        container.MouseLeftButtonUp += (_, e) => { e.Handled = true; _model.SelectBot(bref); };
        if (!selected)
        {
            container.MouseEnter += (_, _) => container.Background = p.Brush(p.IsDark ? ThemePalette.Hex(0xFFFFFF, 0x09) : ThemePalette.Hex(0x000000, 0x06));
            container.MouseLeave += (_, _) => container.Background = Brushes.Transparent;
        }

        // 右键菜单
        var cm = new ContextMenu();
        var pinItem = new MenuItem { Header = _model.IsPinned(bref) ? "取消置顶" : "置顶" };
        pinItem.Click += (_, _) => _model.TogglePin(bref);
        cm.Items.Add(pinItem);
        if (group.Id == "local")
        {
            var editItem = new MenuItem { Header = "编辑 Bot…" };
            editItem.Click += (_, _) => _onOpenBotEditor(srv, bot);
            cm.Items.Add(editItem);

            var delItem = new MenuItem { Header = "删除 Bot" };
            delItem.Click += (_, _) =>
            {
                if (MessageBox.Show($"确定要删除「{bot.Name}」吗？", "删除 Bot", MessageBoxButton.YesNo, MessageBoxImage.Warning) == MessageBoxResult.Yes)
                    _ = _model.DeleteBotAsync(srv, bot.Id);
            };
            cm.Items.Add(delItem);
        }
        container.ContextMenu = cm;
        return container;
    }

    private void BuildCodingTree(ServerEntry srv)
    {
        var p = ThemeManager.Current;
        var agy = _model.Agy(srv);
        var q = _search.Trim();

        if (agy.Projects.Count == 0)
        {
            var empty = new StackPanel { Margin = new Thickness(16, 20, 16, 16) };
            empty.Children.Add(Ui.Label(agy.Loading ? "正在加载项目…" : "暂无 Coding 项目", 12.5, FontWeights.Medium, p.Fg3Brush));
            empty.Children.Add(new Border { Height = 8 });
            empty.Children.Add(Ui.PillButton("新建或关联项目", PillButtonKind.Secondary, () => _onOpenNewProject(srv), compact: true));
            _listPanel.Children.Add(empty);
            return;
        }

        var filteredSessions = agy.FilteredSessions;

        foreach (var proj in agy.Projects)
        {
            var projSessions = filteredSessions.Where(s => s.ProjectId == proj.Id).ToList();
            if (!string.IsNullOrEmpty(q))
            {
                bool projMatch = proj.Name.Contains(q, StringComparison.OrdinalIgnoreCase);
                if (!projMatch)
                    projSessions = projSessions.Where(s => s.Title.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
                if (!projMatch && projSessions.Count == 0) continue;
            }

            bool pCollapsed = _collapsedProjects.Contains(proj.Id);
            var pRow = new Grid { Margin = new Thickness(8, 4, 8, 2), Cursor = Cursors.Hand, Background = Brushes.Transparent };
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(5) });
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(6) });
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            pRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            pRow.Children.Add(VectorIcons.Create(pCollapsed ? VectorIcons.ChevronRight : VectorIcons.ChevronDown, 10, p.Fg4Brush));
            var folderIc = VectorIcons.Create(VectorIcons.Folder, 13, p.Fg3Brush);
            Grid.SetColumn(folderIc, 2);
            pRow.Children.Add(folderIc);

            var pName = Ui.Label(proj.Name, 12.5, FontWeights.SemiBold, p.FgBrush);
            Grid.SetColumn(pName, 4);
            pRow.Children.Add(pName);

            var addSessBtn = Ui.IconButton(VectorIcons.Plus, () =>
            {
                _ = Task.Run(async () =>
                {
                    try
                    {
                        var created = await agy.CreateSessionAsync(projectId: proj.Id);
                        Application.Current.Dispatcher.Invoke(() => _model.SelectCodingSession(srv.Id, created));
                    }
                    catch { }
                });
            }, $"在 {proj.Name} 中新建对话", size: 22, iconSize: 11);
            Grid.SetColumn(addSessBtn, 5);
            pRow.Children.Add(addSessBtn);

            pRow.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                if (!_collapsedProjects.Add(proj.Id)) _collapsedProjects.Remove(proj.Id);
                agy.SelectProject(proj.Id);
                RebuildList();
            };
            _listPanel.Children.Add(pRow);

            if (pCollapsed) continue;

            // 二级：按 Agent 分组
            var byAgent = projSessions
                .GroupBy(s => (string.IsNullOrEmpty(s.Agent) ? "agy" : s.Agent).ToLowerInvariant())
                .ToList();

            if (byAgent.Count == 0)
            {
                var none = Ui.Label("暂无会话", 11, FontWeights.Normal, p.Fg4Brush);
                none.Margin = new Thickness(32, 2, 10, 6);
                _listPanel.Children.Add(none);
                continue;
            }

            foreach (var grp in byAgent)
            {
                var agKey = grp.Key;
                var agTreeKey = $"{proj.Id}|{agKey}";
                bool aCollapsed = _collapsedAgents.Contains(agTreeKey);

                var agRow = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    Margin = new Thickness(22, 3, 10, 2),
                    Cursor = Cursors.Hand,
                    Background = Brushes.Transparent
                };
                agRow.Children.Add(VectorIcons.Create(aCollapsed ? VectorIcons.ChevronRight : VectorIcons.ChevronDown, 9, p.Fg4Brush));
                agRow.Children.Add(new Border { Width = 5 });
                agRow.Children.Add(AvatarWidgets.AgentIcon(agKey, 14));
                agRow.Children.Add(new Border { Width = 6 });
                agRow.Children.Add(Ui.Label(CodingAgentMeta.DisplayName(agKey, grp.First().AgentName), 11.5, FontWeights.Medium, p.Fg2Brush));
                agRow.MouseLeftButtonUp += (_, e) =>
                {
                    e.Handled = true;
                    if (!_collapsedAgents.Add(agTreeKey)) _collapsedAgents.Remove(agTreeKey);
                    RebuildList();
                };
                _listPanel.Children.Add(agRow);

                if (aCollapsed) continue;

                // 三级：会话列表
                foreach (var sess in grp)
                {
                    bool selected = _model.CodingSelection is { } cs && cs.ServerId == srv.Id && cs.SessionId == sess.Id;
                    var sGrid = new Grid { Margin = new Thickness(8, 5, 8, 5) };
                    sGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                    sGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                    sGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                    if (sess.Busy || sess.PendingPermissions > 0)
                    {
                        var dot = new Ellipse
                        {
                            Width = 6, Height = 6,
                            Fill = sess.PendingPermissions > 0 ? p.StatusWarnBrush : p.StatusBusyBrush,
                            Margin = new Thickness(0, 0, 6, 0),
                            VerticalAlignment = VerticalAlignment.Center
                        };
                        Grid.SetColumn(dot, 0);
                        sGrid.Children.Add(dot);
                    }

                    var title = Ui.Label(string.IsNullOrEmpty(sess.Title) ? "新对话" : sess.Title, 12, selected ? FontWeights.SemiBold : FontWeights.Normal, selected ? p.FgBrush : p.Fg2Brush);
                    Grid.SetColumn(title, 1);
                    sGrid.Children.Add(title);

                    var time = Ui.Label(Fmt.IsoListTime(sess.UpdatedAt), 10, FontWeights.Normal, p.Fg4Brush, trim: false);
                    time.Margin = new Thickness(6, 0, 0, 0);
                    Grid.SetColumn(time, 2);
                    sGrid.Children.Add(time);

                    var rowBg = selected ? p.CardHoverBrush : Brushes.Transparent;
                    var rowBorder = new Border
                    {
                        Margin = new Thickness(34, 1, 8, 1),
                        CornerRadius = new CornerRadius(7),
                        Background = rowBg,
                        Cursor = Cursors.Hand,
                        Child = sGrid
                    };
                    rowBorder.MouseLeftButtonUp += (_, e) => { e.Handled = true; _model.SelectCodingSession(srv.Id, sess); };
                    if (!selected)
                    {
                        rowBorder.MouseEnter += (_, _) => rowBorder.Background = p.Brush(p.IsDark ? ThemePalette.Hex(0xFFFFFF, 0x09) : ThemePalette.Hex(0x000000, 0x06));
                        rowBorder.MouseLeave += (_, _) => rowBorder.Background = Brushes.Transparent;
                    }

                    var cm = new ContextMenu();
                    var delItem = new MenuItem { Header = "删除对话" };
                    delItem.Click += (_, _) => _ = agy.DeleteSessionAsync(sess.Id);
                    cm.Items.Add(delItem);
                    rowBorder.ContextMenu = cm;

                    _listPanel.Children.Add(rowBorder);
                }
            }
        }
    }

    // MARK: - 底部栏（左下主机切换 + 右下设置，已移除旧版自动调度器）

    private void RebuildFooter()
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(10, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(6) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var srv = _model.ActiveServer;
        var hostStack = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var dotColor = srv is null ? p.Fg4Brush :
            srv.Status == ServerStatus.Online ? p.StatusOnlineBrush :
            srv.Status == ServerStatus.NeedsLogin ? p.StatusWarnBrush :
            srv.Status == ServerStatus.Connecting ? p.StatusBusyBrush : p.StatusDangerBrush;

        hostStack.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = dotColor, Margin = new Thickness(0, 0, 7, 0) });
        hostStack.Children.Add(Ui.Label(srv?.Name ?? "连接主机…", 12, FontWeights.Medium, p.FgBrush));
        if (srv?.Config.TunnelBadge is { } badge)
        {
            hostStack.Children.Add(new Border { Width = 6 });
            hostStack.Children.Add(Ui.Label(badge, 10, FontWeights.Normal, p.Fg4Brush, trim: false));
        }

        Border? hostBtn = null;
        hostBtn = new Border
        {
            Height = 30,
            CornerRadius = new CornerRadius(8),
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(9, 0, 9, 0),
            Cursor = Cursors.Hand,
            Child = hostStack
        };
        hostBtn.MouseLeftButtonUp += (_, e) => { e.Handled = true; ShowHostSwitcherPopup(hostBtn); };
        hostBtn.MouseEnter += (_, _) => hostBtn.Background = p.CardHoverBrush;
        hostBtn.MouseLeave += (_, _) => hostBtn.Background = p.S1Brush;
        Grid.SetColumn(hostBtn, 0);
        grid.Children.Add(hostBtn);

        var settingsBtn = Ui.IconButton(VectorIcons.Settings, _onOpenSettings, "设置 (Ctrl+,)", size: 30, iconSize: 15);
        settingsBtn.Background = p.S1Brush;
        settingsBtn.BorderBrush = p.LineBrush;
        settingsBtn.BorderThickness = new Thickness(1);
        Grid.SetColumn(settingsBtn, 2);
        grid.Children.Add(settingsBtn);

        _footerHost.BorderBrush = p.LineBrush;
        _footerHost.BorderThickness = new Thickness(0, 1, 0, 0);
        _footerHost.Child = grid;
    }

    private void ShowHostSwitcherPopup(UIElement anchor)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 250 };
        Popup? popup = null;

        root.Children.Add(Ui.Label("切换机器与服务", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        root.Children.Add(new Border { Height = 6 });

        foreach (var s in _model.Servers)
        {
            bool active = s.Id == _model.ActiveServer?.Id;
            var rowGrid = new Grid { Margin = new Thickness(6, 5, 6, 5) };
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var dc = s.Status == ServerStatus.Online ? p.StatusOnlineBrush :
                     s.Status == ServerStatus.NeedsLogin ? p.StatusWarnBrush : p.StatusDangerBrush;
            rowGrid.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = dc, VerticalAlignment = VerticalAlignment.Center });

            var col = new StackPanel();
            col.Children.Add(Ui.Label(s.Name, 12.5, active ? FontWeights.SemiBold : FontWeights.Normal, p.FgBrush));
            var sub = s.Config.IsTunneled ? (s.Config.TunnelBadge ?? "E2EE") : s.Config.Url;
            col.Children.Add(Ui.Label(sub, 10.5, FontWeights.Normal, p.Fg4Brush));
            Grid.SetColumn(col, 2);
            rowGrid.Children.Add(col);

            if (active)
            {
                var ck = VectorIcons.Create(VectorIcons.Check, 13, p.FgBrush);
                Grid.SetColumn(ck, 3);
                rowGrid.Children.Add(ck);
            }

            var itemBorder = new Border
            {
                CornerRadius = new CornerRadius(7),
                Background = active ? p.CardHoverBrush : Brushes.Transparent,
                Cursor = Cursors.Hand,
                Child = rowGrid
            };
            var captured = s;
            itemBorder.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                popup?.SetCurrentValue(Popup.IsOpenProperty, false);
                if (captured.Status == ServerStatus.NeedsLogin) _onOpenServerDialog(captured);
                else _model.SelectServer(captured.Id);
            };
            if (!active)
            {
                itemBorder.MouseEnter += (_, _) => itemBorder.Background = p.S1Brush;
                itemBorder.MouseLeave += (_, _) => itemBorder.Background = Brushes.Transparent;
            }
            root.Children.Add(itemBorder);
        }

        root.Children.Add(new Border { Height = 6 });
        root.Children.Add(Ui.DividerH(p));
        root.Children.Add(new Border { Height = 6 });

        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        actions.Children.Add(Ui.PillButton("添加主机", PillButtonKind.Primary, () =>
        {
            popup?.SetCurrentValue(Popup.IsOpenProperty, false);
            _onOpenServerDialog(null);
        }, compact: true, icon: VectorIcons.Plus));
        actions.Children.Add(new Border { Width = 6 });
        actions.Children.Add(Ui.PillButton("扫描本机", PillButtonKind.Secondary, () =>
        {
            popup?.SetCurrentValue(Popup.IsOpenProperty, false);
            _ = _model.DiscoverLocalOnceAsync();
        }, compact: true, icon: VectorIcons.Refresh));
        root.Children.Add(actions);

        popup = Ui.CreatePopup(anchor, root, PlacementMode.Top);
        popup.IsOpen = true;
    }
}
