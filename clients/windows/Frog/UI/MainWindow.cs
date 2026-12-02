using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Threading;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// Windows 原生三栏工作台主窗口（严格对齐重构后的 macOS 首页与设计美学）：
/// - 无边框现代 Win11 DWM 圆角深浅色窗体（WindowChrome + 原生集成式最小化/最大化/关闭按钮）
/// - 三栏可自由拖拽宽度的布局：左栏（Bot / Coding 树 + 底部主机/设置）| 中栏（Bot 对话 / Coding 工作台）| 右栏（上：日程或文件树/项目列表，下：Obsidian 2D 链路图谱）
/// - 节流式 UI 刷新机制，高吞吐 SSE 流式回复期间仍保持 60fps 顺滑体验
/// </summary>
public sealed class MainWindow : Window
{
    private readonly AppModel _model;

    private readonly Grid _outerGrid = new();
    private readonly Grid _workbenchGrid = new();
    private readonly ColumnDefinition _leftCol = new() { Width = new GridLength(252), MinWidth = 210, MaxWidth = 360 };
    private readonly ColumnDefinition _leftSplitCol = new() { Width = new GridLength(1) };
    private readonly ColumnDefinition _centerCol = new() { Width = new GridLength(1, GridUnitType.Star), MinWidth = 380 };
    private readonly ColumnDefinition _rightSplitCol = new() { Width = new GridLength(1) };
    private readonly ColumnDefinition _rightCol = new() { Width = new GridLength(320), MinWidth = 260, MaxWidth = 480 };

    private readonly LeftSidebarView _leftSidebar;
    private readonly ChatView _chatView;
    private readonly CodingWorkspaceView _codingView;
    private readonly RightSchedulePanel _schedulePanel;
    private readonly RightCodingPanel _codingPanel;
    private readonly ObsidianGraphView _graphView;

    private readonly Grid _rightInspectorGrid = new();
    private readonly Border _rightTopHost = new();
    private readonly Border _centerHost = new();
    private readonly Border _firstRunHost = new();
    private readonly Border _toastBanner = new();

    private readonly DispatcherTimer _coalesceTimer;
    private bool _refreshQueued;

    public MainWindow(AppModel model)
    {
        _model = model;

        Title = "frog";
        Width = 1340;
        Height = 840;
        MinWidth = 940;
        MinHeight = 620;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = ThemeManager.UiFont;

        // 现代自定义无边框窗口：支持拖动、贴边分屏与平滑边缘缩放
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.CanResize;
        WindowChrome.SetWindowChrome(this, new WindowChrome
        {
            CaptionHeight = 0,
            CornerRadius = new CornerRadius(10),
            GlassFrameThickness = new Thickness(0),
            ResizeBorderThickness = new Thickness(6),
            UseAeroCaptionButtons = false
        });

        _leftSidebar = new LeftSidebarView(
            _model,
            ToggleLeftSidebar,
            OpenSettings,
            OpenServerDialog,
            OpenBotEditor,
            OpenNewProject);

        _chatView = new ChatView(_model, BuildLeadingCollapsedChrome, BuildTrailingChrome, OpenV2Control);
        _codingView = new CodingWorkspaceView(_model, BuildLeadingCollapsedChrome, BuildTrailingChrome);
        _schedulePanel = new RightSchedulePanel(_model);
        _codingPanel = new RightCodingPanel(_model, OpenNewProject);
        _graphView = new ObsidianGraphView(_model, isModal: false, onNavigate: HandleGraphNavigation);

        BuildLayout();
        ApplyTheme();

        _coalesceTimer = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromMilliseconds(35) };
        _coalesceTimer.Tick += (_, _) =>
        {
            _coalesceTimer.Stop();
            if (!_refreshQueued) return;
            _refreshQueued = false;
            RefreshAllViews();
        };

        _model.StateChanged += ScheduleRefresh;
        _model.ToastRequested += OnToastRequested;
        ThemeManager.ThemeChanged += () => Dispatcher.BeginInvoke(ApplyTheme);
        PreviewKeyDown += OnGlobalKeyDown;
        MouseLeftButtonDown += OnWindowMouseDown;
        StateChanged += (_, _) => AdjustMaximizeMargin();
        Closed += async (_, _) =>
        {
            _graphView.Stop();
            await _model.ShutdownAsync();
        };

        RefreshAllViews();
        _model.Start();
    }

    private void BuildLayout()
    {
        _workbenchGrid.ColumnDefinitions.Add(_leftCol);
        _workbenchGrid.ColumnDefinitions.Add(_leftSplitCol);
        _workbenchGrid.ColumnDefinitions.Add(_centerCol);
        _workbenchGrid.ColumnDefinitions.Add(_rightSplitCol);
        _workbenchGrid.ColumnDefinitions.Add(_rightCol);

        Grid.SetColumn(_leftSidebar, 0);
        _workbenchGrid.Children.Add(_leftSidebar);

        var splitLeft = MakeVerticalSplitter();
        Grid.SetColumn(splitLeft, 1);
        _workbenchGrid.Children.Add(splitLeft);

        Grid.SetColumn(_centerHost, 2);
        _workbenchGrid.Children.Add(_centerHost);

        var splitRight = MakeVerticalSplitter();
        Grid.SetColumn(splitRight, 3);
        _workbenchGrid.Children.Add(splitRight);

        // 右侧栏上下分割：上（日程 / 文件树&项目）+ 下（Obsidian 2D 链路图谱）
        _rightInspectorGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1.05, GridUnitType.Star), MinHeight = 180 });
        _rightInspectorGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(4) });
        _rightInspectorGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(0.95, GridUnitType.Star), MinHeight = 190 });

        Grid.SetRow(_rightTopHost, 0);
        _rightInspectorGrid.Children.Add(_rightTopHost);

        var hSplit = new GridSplitter
        {
            Height = 4,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center,
            ResizeDirection = GridResizeDirection.Rows,
            Background = Brushes.Transparent,
            Cursor = Cursors.SizeNS
        };
        Grid.SetRow(hSplit, 1);
        _rightInspectorGrid.Children.Add(hSplit);

        Grid.SetRow(_graphView, 2);
        _rightInspectorGrid.Children.Add(_graphView);

        Grid.SetColumn(_rightInspectorGrid, 4);
        _workbenchGrid.Children.Add(_rightInspectorGrid);

        _toastBanner.HorizontalAlignment = HorizontalAlignment.Center;
        _toastBanner.VerticalAlignment = VerticalAlignment.Bottom;
        _toastBanner.Margin = new Thickness(0, 0, 0, 18);
        _toastBanner.Visibility = Visibility.Collapsed;
        _toastBanner.IsHitTestVisible = false;

        _outerGrid.Children.Add(_workbenchGrid);
        _outerGrid.Children.Add(_firstRunHost);
        _outerGrid.Children.Add(_toastBanner);
        Content = _outerGrid;
    }

    private static GridSplitter MakeVerticalSplitter() => new()
    {
        Width = 3,
        HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Stretch,
        ResizeDirection = GridResizeDirection.Columns,
        Background = ThemeManager.Current.LineBrush,
        Cursor = Cursors.SizeWE
    };

    private void ApplyTheme()
    {
        var p = ThemeManager.Current;
        Background = p.BgBrush;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);
        _leftSidebar.RebuildAll();
        RefreshAllViews();
    }

    private void ScheduleRefresh()
    {
        _refreshQueued = true;
        Dispatcher.BeginInvoke(() =>
        {
            if (!_coalesceTimer.IsEnabled) _coalesceTimer.Start();
        });
    }

    private void RefreshAllViews()
    {
        bool hasServers = _model.Servers.Count > 0;
        _workbenchGrid.Visibility = hasServers ? Visibility.Visible : Visibility.Collapsed;
        _firstRunHost.Visibility = hasServers ? Visibility.Collapsed : Visibility.Visible;

        if (!hasServers)
        {
            RebuildFirstRunView();
            return;
        }

        // 左右侧栏显示状态
        _leftCol.Width = _model.LeftSidebarVisible ? new GridLength(252) : new GridLength(0);
        _leftCol.MinWidth = _model.LeftSidebarVisible ? 210 : 0;
        _leftSplitCol.Width = _model.LeftSidebarVisible ? new GridLength(1) : new GridLength(0);

        _rightCol.Width = _model.RightSidebarVisible ? new GridLength(320) : new GridLength(0);
        _rightCol.MinWidth = _model.RightSidebarVisible ? 260 : 0;
        _rightSplitCol.Width = _model.RightSidebarVisible ? new GridLength(1) : new GridLength(0);

        _leftSidebar.Refresh();

        if (_model.Mode == WorkspaceMode.Bot)
        {
            _centerHost.Child = _chatView;
            _chatView.Refresh();
            _rightTopHost.Child = _schedulePanel;
            _schedulePanel.Refresh();
        }
        else
        {
            _centerHost.Child = _codingView;
            _codingView.Refresh();
            _rightTopHost.Child = _codingPanel;
            _codingPanel.Refresh();
        }

        _graphView.Refresh();
    }

    /// <summary>
    /// 左侧栏收起时，在中栏顶栏最左侧展示展开按钮 + 前进/后退 + Bot/Coding 胶囊。
    /// </summary>
    private UIElement? BuildLeadingCollapsedChrome()
    {
        if (_model.LeftSidebarVisible) return null;
        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        row.Children.Add(Ui.IconButton(VectorIcons.SidebarLeft, ToggleLeftSidebar, "展开左侧栏 (Ctrl+Alt+S)"));
        row.Children.Add(Ui.IconButton(VectorIcons.ChevronLeft, () => _model.GoBack(), "后退", size: 24, iconSize: 12, enabled: _model.CanGoBack));
        row.Children.Add(Ui.IconButton(VectorIcons.ChevronRight, () => _model.GoForward(), "前进", size: 24, iconSize: 12, enabled: _model.CanGoForward));
        row.Children.Add(new Border { Width = 6 });
        row.Children.Add(Ui.AppleSegmentedControl(
            new (WorkspaceMode, string, Geometry?)[]
            {
                (WorkspaceMode.Bot, "", VectorIcons.BotChat),
                (WorkspaceMode.Coding, "", VectorIcons.CodingBraces)
            },
            _model.Mode,
            m => _model.SetMode(m),
            height: 26));
        return row;
    }

    /// <summary>
    /// 顶栏右侧：右侧检查栏开关 + 原生 Windows 最小化/最大化/关闭集成按钮。
    /// </summary>
    private UIElement BuildTrailingChrome()
    {
        var p = ThemeManager.Current;
        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        row.Children.Add(Ui.IconButton(VectorIcons.SidebarRight, ToggleRightSidebar,
            _model.RightSidebarVisible ? "收起右侧栏 (Ctrl+Alt+I)" : "展开右侧栏 (Ctrl+Alt+I)",
            active: _model.RightSidebarVisible));

        // 集成窗口控制按钮（当右侧栏收起时显示在中栏右上；展开时也提供便捷窗口操作）
        row.Children.Add(new Border { Width = 6 });
        row.Children.Add(Ui.DividerV(p));
        row.Children.Add(new Border { Width = 4 });
        row.Children.Add(Ui.IconButton(VectorIcons.Minimize, () => WindowState = WindowState.Minimized, "最小化", size: 26, iconSize: 11));
        row.Children.Add(Ui.IconButton(VectorIcons.Maximize, () =>
            WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized, "最大化 / 还原", size: 26, iconSize: 10.5));
        var closeBtn = Ui.IconButton(VectorIcons.Close, Close, "关闭", size: 26, iconSize: 11);
        closeBtn.MouseEnter += (_, _) => closeBtn.Background = p.StatusDangerBrush;
        closeBtn.MouseLeave += (_, _) => closeBtn.Background = Brushes.Transparent;
        row.Children.Add(closeBtn);
        return row;
    }

    private void RebuildFirstRunView()
    {
        var p = ThemeManager.Current;
        _firstRunHost.Background = p.BgBrush;
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var topRight = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
        topRight.Children.Add(Ui.IconButton(VectorIcons.Minimize, () => WindowState = WindowState.Minimized, "最小化", size: 28, iconSize: 11));
        topRight.Children.Add(Ui.IconButton(VectorIcons.Close, Close, "关闭", size: 28, iconSize: 11));
        Grid.SetRow(topRight, 0);
        grid.Children.Add(topRight);

        var card = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Width = 380 };
        var frogBmp = AssetLoader.LoadRelative("frog.png") ?? AssetLoader.LoadBotAvatarFile("avatar-003.webp");
        if (frogBmp is not null)
        {
            var img = new Image { Source = frogBmp, Width = 64, Height = 64, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 14) };
            RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
            card.Children.Add(img);
        }
        var t1 = Ui.Label("欢迎使用 Frog Windows 工作台", 20, FontWeights.SemiBold, p.FgBrush, trim: false);
        t1.HorizontalAlignment = HorizontalAlignment.Center;
        card.Children.Add(t1);
        card.Children.Add(new Border { Height = 6 });
        var t2 = Ui.Label("原生桌面客户端 · 自动发现本机服务，也支持 froge2ee:// 端到端加密直连远程主机", 12.5, FontWeights.Normal, p.Fg3Brush, trim: false);
        t2.TextAlignment = TextAlignment.Center;
        t2.TextWrapping = TextWrapping.Wrap;
        card.Children.Add(t2);
        card.Children.Add(new Border { Height = 20 });

        var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        btns.Children.Add(Ui.PillButton("添加主机 / 粘贴配对码", PillButtonKind.Primary, () => OpenServerDialog(null), icon: VectorIcons.Plus));
        btns.Children.Add(new Border { Width = 10 });
        btns.Children.Add(Ui.PillButton("扫描本机服务", PillButtonKind.Secondary, () => _ = _model.DiscoverLocalOnceAsync(), icon: VectorIcons.Refresh));
        card.Children.Add(btns);

        Grid.SetRow(card, 1);
        grid.Children.Add(card);
        _firstRunHost.Child = grid;
    }

    // MARK: - 窗口拖拽与快捷键

    private void OnWindowMouseDown(object sender, MouseButtonEventArgs e)
    {
        // 点击顶栏 44px 空白区时允许拖动窗口或双击最大化
        var pos = e.GetPosition(this);
        if (pos.Y <= 44 && e.ChangedButton == MouseButton.Left)
        {
            if (e.ClickCount == 2)
                WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
            else
                try { DragMove(); } catch { }
        }
    }

    private void AdjustMaximizeMargin()
    {
        _outerGrid.Margin = WindowState == WindowState.Maximized ? new Thickness(7) : new Thickness(0);
    }

    private void OnGlobalKeyDown(object sender, KeyEventArgs e)
    {
        var mod = Keyboard.Modifiers;
        if (mod == ModifierKeys.Control)
        {
            if (e.Key == Key.D1) { _model.SetMode(WorkspaceMode.Bot); e.Handled = true; }
            else if (e.Key == Key.D2) { _model.SetMode(WorkspaceMode.Coding); e.Handled = true; }
            else if (e.Key == Key.OemComma) { OpenSettings(); e.Handled = true; }
            else if (e.Key == Key.R && _model.ActiveServer is { } srv) { _ = _model.RefreshServerAsync(srv); e.Handled = true; }
        }
        else if (mod == (ModifierKeys.Control | ModifierKeys.Alt))
        {
            if (e.Key == Key.S) { ToggleLeftSidebar(); e.Handled = true; }
            else if (e.Key == Key.I) { ToggleRightSidebar(); e.Handled = true; }
        }
        else if (mod == ModifierKeys.Alt)
        {
            if (e.SystemKey == Key.Left || e.Key == Key.Left) { _model.GoBack(); e.Handled = true; }
            else if (e.SystemKey == Key.Right || e.Key == Key.Right) { _model.GoForward(); e.Handled = true; }
        }
    }

    private void ToggleLeftSidebar()
    {
        _model.LeftSidebarVisible = !_model.LeftSidebarVisible;
        _model.SaveConfig();
        RefreshAllViews();
    }

    private void ToggleRightSidebar()
    {
        _model.RightSidebarVisible = !_model.RightSidebarVisible;
        _model.SaveConfig();
        RefreshAllViews();
    }

    private void HandleGraphNavigation(GraphNodeAction action)
    {
        switch (action)
        {
            case GraphNodeAction.Server s:
                _model.SelectServer(s.ServerId);
                break;
            case GraphNodeAction.Bot b:
                _model.SelectBot(b.Ref);
                break;
            case GraphNodeAction.BotConversation bc:
                _model.SelectBot(bc.Ref);
                break;
            case GraphNodeAction.Agent a:
                _model.SelectServer(a.ServerId);
                _model.SetMode(WorkspaceMode.Coding);
                if (_model.Servers.FirstOrDefault(s => s.Id == a.ServerId) is { } asrv)
                    _ = _model.Agy(asrv).SelectAgentAsync(a.AgentId);
                break;
            case GraphNodeAction.Project pr:
                _model.SelectServer(pr.ServerId);
                _model.SetMode(WorkspaceMode.Coding);
                _model.SetRightCodingTab(RightCodingTab.FileTree);
                if (_model.Servers.FirstOrDefault(s => s.Id == pr.ServerId) is { } psrv)
                    _model.Agy(psrv).SelectProject(pr.ProjectId);
                break;
            case GraphNodeAction.CodingSession cs:
                _model.SelectCodingSession(cs.ServerId, cs.Summary);
                break;
        }
    }

    private void OpenSettings() => new SettingsWindow(_model, OpenServerDialog, this).ShowDialog();
    private void OpenServerDialog(ServerEntry? existing) => new ServerDialog(_model, existing, this).ShowDialog();
    private void OpenBotEditor(ServerEntry srv, BotProfile? bot) => new BotEditorDialog(_model, srv, bot, this).ShowDialog();
    private void OpenNewProject(ServerEntry srv) => new NewProjectDialog(_model, srv, this).ShowDialog();
    private void OpenV2Control(ServerEntry srv) => new V2ControlWindow(srv, this).Show();

    private void OnToastRequested(string title, string body)
    {
        Dispatcher.BeginInvoke(async () =>
        {
            var p = ThemeManager.Current;
            var st = new StackPanel();
            st.Children.Add(Ui.Label(title, 12, FontWeights.SemiBold, p.FgBrush, trim: false));
            st.Children.Add(Ui.Label(body.Length > 80 ? body[..80] + "…" : body, 11.5, FontWeights.Normal, p.Fg3Brush, trim: false));
            _toastBanner.Background = p.CardBrush;
            _toastBanner.BorderBrush = p.LineStrongBrush;
            _toastBanner.BorderThickness = new Thickness(1);
            _toastBanner.CornerRadius = new CornerRadius(10);
            _toastBanner.Padding = new Thickness(14, 9, 14, 9);
            _toastBanner.Child = st;
            _toastBanner.Visibility = Visibility.Visible;
            await Task.Delay(3200);
            _toastBanner.Visibility = Visibility.Collapsed;
        });
    }
}
