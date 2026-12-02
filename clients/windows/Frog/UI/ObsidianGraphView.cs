using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// 高性能原生 WPF 2D Obsidian 链路图谱画布（DirectX 加速 OnRender）：
/// - 干净扁平 2D 节点：真实圆形 Bot 涂鸦头像 + 官方 Agent Logo + 状态光环
/// - 悬停 1-hop 邻域高亮 & 非关联节点/边柔化降噪
/// - 优先级文本包围盒防重叠裁剪（彻底杜绝文字挤在一起）
/// - 支持拖拽节点、拖拽平移、滚轮以指针为中心缩放、点击跳转
/// - 物理收敛后自动停止计时器（静置 0% CPU）
/// </summary>
public sealed class ObsidianGraphCanvas : FrameworkElement
{
    public ObsidianGraphEngine2D Engine { get; } = new();
    public WorkspaceGraphSnapshot Snapshot { get; private set; } = new(new(), new(), null);
    public string? HoveredNodeId { get; private set; }

    public event Action<GraphNode?>? HoverChanged;
    public event Action<GraphNode>? NodeClicked;

    private readonly DispatcherTimer _simTimer;
    private double _panX;
    private double _panY;
    private double _zoom = 1.0;
    private bool _hasFitted;

    private string? _draggingNodeId;
    private bool _isPanning;
    private Point _dragStartScreen;
    private double _panStartX;
    private double _panStartY;
    private bool _movedDuringDrag;

    public ObsidianGraphCanvas()
    {
        ClipToBounds = true;
        Focusable = false;
        _simTimer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(16) };
        _simTimer.Tick += (_, _) =>
        {
            Engine.TickFrame();
            InvalidateVisual();
            if (!Engine.IsSimulating) _simTimer.Stop();
        };
        SizeChanged += (_, _) =>
        {
            if (!_hasFitted && ActualWidth > 40 && ActualHeight > 40 && Engine.Nodes.Count > 0)
            {
                _hasFitted = true;
                FitToView();
            }
            InvalidateVisual();
        };
    }

    public void StopSimulation() => _simTimer.Stop();

    public void UpdateSnapshot(WorkspaceGraphSnapshot snapshot, bool refit = false)
    {
        Snapshot = snapshot;
        Engine.Update(snapshot);
        if (Engine.IsSimulating && !_simTimer.IsEnabled) _simTimer.Start();
        if ((refit || !_hasFitted) && ActualWidth > 40 && ActualHeight > 40 && Engine.Nodes.Count > 0)
        {
            _hasFitted = true;
            FitToView();
        }
        InvalidateVisual();
    }

    public void FitToView()
    {
        double w = ActualWidth > 40 ? ActualWidth : 300;
        double h = ActualHeight > 40 ? ActualHeight : 260;
        var (minX, minY, bw, bh) = Engine.BoundingBox();
        double pad = 42;
        double zx = (w - pad * 2) / Math.Max(120, bw);
        double zy = (h - pad * 2) / Math.Max(120, bh);
        _zoom = Math.Clamp(Math.Min(zx, zy), 0.35, 1.35);
        double cx = minX + bw / 2.0;
        double cy = minY + bh / 2.0;
        _panX = -cx * _zoom;
        _panY = -cy * _zoom;
        InvalidateVisual();
    }

    public void AdjustZoom(double factor)
    {
        _zoom = Math.Clamp(_zoom * factor, 0.28, 2.8);
        InvalidateVisual();
    }

    private Point WorldToScreen(Vec2 world) =>
        new(ActualWidth / 2.0 + _panX + world.X * _zoom, ActualHeight / 2.0 + _panY + world.Y * _zoom);

    private Vec2 ScreenToWorld(Point screen) =>
        new((screen.X - ActualWidth / 2.0 - _panX) / _zoom, (screen.Y - ActualHeight / 2.0 - _panY) / _zoom);

    private double ScreenRadius(GraphNode n)
    {
        double degBoost = Math.Min(3.2, Engine.Degrees.GetValueOrDefault(n.Id) * 0.32);
        return (GraphNodeKindMeta.BaseRadius(n.Kind) + degBoost) * Math.Clamp(_zoom, 0.65, 1.45);
    }

    private GraphNode? HitTestNode(Point screenPt)
    {
        for (int i = Engine.Nodes.Count - 1; i >= 0; i--)
        {
            var n = Engine.Nodes[i];
            if (!Engine.Positions.TryGetValue(n.Id, out var pos)) continue;
            var sp = WorldToScreen(pos);
            double r = Math.Max(12, ScreenRadius(n) + 4);
            double dx = screenPt.X - sp.X, dy = screenPt.Y - sp.Y;
            if (dx * dx + dy * dy <= r * r) return n;
        }
        return null;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        var pt = e.GetPosition(this);

        if (_draggingNodeId is not null)
        {
            if (Math.Abs(pt.X - _dragStartScreen.X) > 3 || Math.Abs(pt.Y - _dragStartScreen.Y) > 3)
                _movedDuringDrag = true;
            Engine.UpdateDrag(_draggingNodeId, ScreenToWorld(pt));
            if (!_simTimer.IsEnabled) _simTimer.Start();
            InvalidateVisual();
            return;
        }

        if (_isPanning)
        {
            _movedDuringDrag = true;
            _panX = _panStartX + (pt.X - _dragStartScreen.X);
            _panY = _panStartY + (pt.Y - _dragStartScreen.Y);
            InvalidateVisual();
            return;
        }

        var hit = HitTestNode(pt);
        if (hit?.Id != HoveredNodeId)
        {
            HoveredNodeId = hit?.Id;
            Cursor = hit is not null ? Cursors.Hand : Cursors.Arrow;
            HoverChanged?.Invoke(hit);
            InvalidateVisual();
        }
    }

    protected override void OnMouseLeave(MouseEventArgs e)
    {
        base.OnMouseLeave(e);
        if (_draggingNodeId is null && !_isPanning && HoveredNodeId is not null)
        {
            HoveredNodeId = null;
            HoverChanged?.Invoke(null);
            InvalidateVisual();
        }
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        var pt = e.GetPosition(this);
        _dragStartScreen = pt;
        _movedDuringDrag = false;
        var hit = HitTestNode(pt);
        if (hit is not null)
        {
            _draggingNodeId = hit.Id;
            Engine.BeginDrag(hit.Id, ScreenToWorld(pt));
            if (!_simTimer.IsEnabled) _simTimer.Start();
            CaptureMouse();
        }
        else
        {
            _isPanning = true;
            _panStartX = _panX;
            _panStartY = _panY;
            CaptureMouse();
        }
        e.Handled = true;
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonUp(e);
        if (_draggingNodeId is not null)
        {
            var id = _draggingNodeId;
            _draggingNodeId = null;
            Engine.EndDrag();
            ReleaseMouseCapture();
            if (!_movedDuringDrag)
            {
                var node = Engine.Nodes.FirstOrDefault(n => n.Id == id);
                if (node is not null) NodeClicked?.Invoke(node);
            }
        }
        else if (_isPanning)
        {
            _isPanning = false;
            ReleaseMouseCapture();
        }
        e.Handled = true;
    }

    protected override void OnMouseWheel(MouseWheelEventArgs e)
    {
        base.OnMouseWheel(e);
        var pt = e.GetPosition(this);
        var before = ScreenToWorld(pt);
        double factor = e.Delta > 0 ? 1.12 : 1.0 / 1.12;
        _zoom = Math.Clamp(_zoom * factor, 0.28, 2.8);
        var afterScreen = WorldToScreen(before);
        _panX += pt.X - afterScreen.X;
        _panY += pt.Y - afterScreen.Y;
        InvalidateVisual();
        e.Handled = true;
    }

    // MARK: - Obsidian 2D 渲染

    public static Color KindColor(GraphNodeKind kind, bool isDark) => kind switch
    {
        GraphNodeKind.Machine => ThemePalette.Hex(isDark ? 0x5EA1FFu : 0x3672E8u),
        GraphNodeKind.Bot => ThemePalette.Hex(isDark ? 0x45D68Cu : 0x22995Du),
        GraphNodeKind.Agent => ThemePalette.Hex(isDark ? 0xA88AFFu : 0x7654E8u),
        GraphNodeKind.Project => ThemePalette.Hex(isDark ? 0xF2B355u : 0xD1861Du),
        _ => ThemePalette.Hex(isDark ? 0x9AA0B0u : 0x737682u)
    };

    protected override void OnRender(DrawingContext dc)
    {
        var p = ThemeManager.Current;
        double w = ActualWidth, h = ActualHeight;
        if (w <= 2 || h <= 2) return;

        // 背景与极细点阵
        dc.DrawRectangle(p.InspectorCanvasBrush, null, new Rect(0, 0, w, h));
        var dotBrush = p.Brush(ThemePalette.Hex(p.IsDark ? 0xFFFFFFu : 0x000000u, p.IsDark ? (byte)0x0E : (byte)0x0C));
        double step = 22.0;
        double ox = ((_panX % step) + step) % step;
        double oy = ((_panY % step) + step) % step;
        for (double x = ox; x < w; x += step)
            for (double y = oy; y < h; y += step)
                dc.DrawRectangle(dotBrush, null, new Rect(x, y, 1.2, 1.2));

        if (Engine.Nodes.Count == 0) return;

        // 计算悬停 1-hop 邻域
        var focusId = HoveredNodeId;
        HashSet<string>? neighbors = null;
        if (focusId is not null)
        {
            neighbors = [focusId];
            foreach (var e in Engine.Edges)
            {
                if (e.Source == focusId) neighbors.Add(e.Target);
                else if (e.Target == focusId) neighbors.Add(e.Source);
            }
        }

        // 1. 绘制连线
        var baseEdgeColor = p.IsDark ? ThemePalette.Hex(0xFFFFFFu, 0x26) : ThemePalette.Hex(0x000000u, 0x20);
        var dimEdgeColor = p.IsDark ? ThemePalette.Hex(0xFFFFFFu, 0x0B) : ThemePalette.Hex(0x000000u, 0x09);
        var hiEdgeColor = p.IsDark ? ThemePalette.Hex(0xFFFFFFu, 0x82) : ThemePalette.Hex(0x000000u, 0x72);
        var dashStyle = new DashStyle([4, 3.5], 0);
        dashStyle.Freeze();

        foreach (var e in Engine.Edges)
        {
            if (!Engine.Positions.TryGetValue(e.Source, out var wA) || !Engine.Positions.TryGetValue(e.Target, out var wB)) continue;
            var pA = WorldToScreen(wA);
            var pB = WorldToScreen(wB);

            bool highlighted = focusId is not null && (e.Source == focusId || e.Target == focusId);
            bool dimmed = focusId is not null && !highlighted;
            var color = highlighted ? hiEdgeColor : dimmed ? dimEdgeColor : baseEdgeColor;
            double thick = highlighted ? 1.55 : (e.Strong ? 1.15 : 0.85);

            var pen = new Pen(new SolidColorBrush(color), thick);
            if (e.Dashed) pen.DashStyle = dashStyle;
            dc.DrawLine(pen, pA, pB);
        }

        // 2. 绘制节点
        var screenPositions = new Dictionary<string, (Point Center, double Radius)>(Engine.Nodes.Count);
        foreach (var node in Engine.Nodes)
        {
            if (!Engine.Positions.TryGetValue(node.Id, out var wPos)) continue;
            var center = WorldToScreen(wPos);
            double r = ScreenRadius(node);
            screenPositions[node.Id] = (center, r);

            bool isHovered = node.Id == HoveredNodeId;
            bool isActive = node.Id == Snapshot.ActiveNodeId;
            bool dimmed = neighbors is not null && !neighbors.Contains(node.Id);
            double alpha = dimmed ? 0.22 : (node.IsOffline ? 0.50 : 1.0);
            var kColor = KindColor(node.Kind, p.IsDark);

            dc.PushOpacity(alpha);

            // 状态光环（忙碌/待审批/活跃/悬停）
            if (node.IsWarning || node.IsBusy || isHovered || isActive)
            {
                var haloColor = node.IsWarning ? p.StatusWarn : node.IsBusy ? p.StatusOnline : kColor;
                var haloBrush = new SolidColorBrush(Color.FromArgb(isHovered ? (byte)0x55 : (byte)0x2E, haloColor.R, haloColor.G, haloColor.B));
                dc.DrawEllipse(haloBrush, null, center, r + (isHovered ? 5.5 : 3.6), r + (isHovered ? 5.5 : 3.6));
            }

            if (node.Kind == GraphNodeKind.Bot && !string.IsNullOrEmpty(node.BotAvatarFile))
            {
                // Bot 真实圆形涂鸦头像
                var circleBack = new SolidColorBrush(ThemePalette.Hex(0xF0F0F3u));
                var ringColor = node.IsWarning ? p.StatusWarn : node.IsBusy ? p.StatusOnline : kColor;
                var ringPen = new Pen(new SolidColorBrush(ringColor), isHovered || isActive ? 2.0 : 1.35);
                dc.DrawEllipse(circleBack, ringPen, center, r, r);

                var bmp = AssetLoader.LoadBotAvatarFile(node.BotAvatarFile);
                if (bmp is not null)
                {
                    var clip = new EllipseGeometry(center, Math.Max(2, r - 1.2), Math.Max(2, r - 1.2));
                    dc.PushClip(clip);
                    double imgR = r * 0.86;
                    dc.DrawImage(bmp, new Rect(center.X - imgR, center.Y - imgR, imgR * 2, imgR * 2));
                    dc.Pop();
                }
            }
            else if (node.Kind == GraphNodeKind.Agent && !string.IsNullOrEmpty(node.AgentIconId))
            {
                // Agent 官方 Logo 圆形徽章
                var backBrush = new SolidColorBrush(ThemePalette.Hex(p.IsDark ? 0x26262Bu : 0xFFFFFFu));
                var ringPen = new Pen(new SolidColorBrush(kColor), isHovered || isActive ? 1.8 : 1.15);
                dc.DrawEllipse(backBrush, ringPen, center, r, r);

                var bmp = AssetLoader.LoadAgentIcon(node.AgentIconId);
                if (bmp is not null)
                {
                    var clip = new EllipseGeometry(center, Math.Max(2, r - 1.2), Math.Max(2, r - 1.2));
                    dc.PushClip(clip);
                    double imgR = r * 0.78;
                    dc.DrawImage(bmp, new Rect(center.X - imgR, center.Y - imgR, imgR * 2, imgR * 2));
                    dc.Pop();
                }
            }
            else
            {
                var fill = new SolidColorBrush(kColor);
                var strokePen = (isHovered || isActive) ? new Pen(p.FgBrush, 1.4) : null;
                dc.DrawEllipse(fill, strokePen, center, r, r);
            }

            dc.Pop();
        }

        // 3. 优先级标签包围盒碰撞裁剪（彻底杜绝文字重叠加挤）
        var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
        var typeface = new Typeface(ThemeManager.UiFont, FontStyles.Normal, FontWeights.Medium, FontStretches.Normal);
        var boldTypeface = new Typeface(ThemeManager.UiFont, FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);

        int Priority(GraphNode n)
        {
            if (n.Id == HoveredNodeId) return 100;
            if (n.Id == Snapshot.ActiveNodeId) return 90;
            if (neighbors is not null && neighbors.Contains(n.Id)) return 80;
            return n.Kind switch
            {
                GraphNodeKind.Machine => 60,
                GraphNodeKind.Bot => 55,
                GraphNodeKind.Agent => 40,
                GraphNodeKind.Project => 30,
                _ => 15
            };
        }

        var orderedForLabels = Engine.Nodes
            .Where(n => screenPositions.ContainsKey(n.Id))
            .OrderByDescending(Priority)
            .ThenByDescending(n => Engine.Degrees.GetValueOrDefault(n.Id))
            .ToList();

        var occupiedRects = new List<Rect>();
        foreach (var node in orderedForLabels)
        {
            bool isFocused = node.Id == HoveredNodeId || node.Id == Snapshot.ActiveNodeId || (neighbors is not null && neighbors.Contains(node.Id));
            // 低缩放时跳过次要对话标签，仅保留高优先级节点及悬停邻域
            if (!isFocused && node.Kind == GraphNodeKind.Conversation && _zoom < 0.95) continue;
            if (!isFocused && node.Kind == GraphNodeKind.Project && _zoom < 0.72) continue;

            var (center, r) = screenPositions[node.Id];
            var textStr = node.Label.Length > 12 ? node.Label[..11] + "…" : node.Label;
            double fontSize = isFocused ? 11.0 : 10.0;
            var fg = isFocused ? p.FgBrush : p.Fg2Brush;

            var ft = new FormattedText(
                textStr,
                CultureInfo.CurrentUICulture,
                FlowDirection.LeftToRight,
                isFocused ? boldTypeface : typeface,
                fontSize,
                fg,
                dpi);

            var labelX = center.X - ft.Width / 2.0;
            var labelY = center.Y + r + 3.5;
            var paddedRect = new Rect(labelX - 5, labelY - 2, ft.Width + 10, ft.Height + 4);

            if (!isFocused && occupiedRects.Any(existing => existing.IntersectsWith(paddedRect)))
                continue;

            occupiedRects.Add(paddedRect);
            bool dimmed = neighbors is not null && !neighbors.Contains(node.Id);
            dc.PushOpacity(dimmed ? 0.16 : 0.95);
            dc.DrawText(ft, new Point(labelX, labelY));
            dc.Pop();
        }
    }
}

/// <summary>
/// 右侧栏下半区：Obsidian 2D 关系图谱完整面板（支持演示/实时切换、聚焦/全局、图例筛选、放大弹窗）。
/// </summary>
public sealed class ObsidianGraphView : Border
{
    private readonly AppModel _model;
    private readonly bool _isModal;
    private readonly Action<GraphNodeAction>? _onNavigate;

    private GraphDataMode _dataMode = GraphDataMode.Showcase;
    private bool _localFocusOnly;
    private readonly HashSet<GraphNodeKind> _visibleKinds = new(GraphNodeKindMeta.All);

    private readonly Grid _root = new();
    private readonly Border _headerHost = new();
    private readonly ObsidianGraphCanvas _canvas = new();
    private readonly Border _hoverBadgeHost = new() { IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(8) };
    private readonly Border _zoomHost = new() { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(8) };
    private readonly Border _legendHost = new();
    private string _lastSig = "";

    public ObsidianGraphView(AppModel model, bool isModal = false, Action<GraphNodeAction>? onNavigate = null)
    {
        _model = model;
        _isModal = isModal;
        _onNavigate = onNavigate;

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(36) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        Grid.SetRow(_headerHost, 0);

        var center = new Grid();
        center.Children.Add(_canvas);
        center.Children.Add(_hoverBadgeHost);
        center.Children.Add(_zoomHost);
        Grid.SetRow(center, 1);

        Grid.SetRow(_legendHost, 2);

        _root.Children.Add(_headerHost);
        _root.Children.Add(center);
        _root.Children.Add(_legendHost);

        _canvas.HoverChanged += OnHoverChanged;
        _canvas.NodeClicked += OnNodeClicked;

        Child = _root;
        Refresh(forceRefit: true);
    }

    public void Stop() => _canvas.StopSimulation();

    public void Refresh(bool forceRefit = false)
    {
        var p = ThemeManager.Current;
        Background = p.InspectorCanvasBrush;

        var snap = WorkspaceGraphBuilder.Build(_model, _visibleKinds, _localFocusOnly, _dataMode);
        var sig = $"{_dataMode}|{_localFocusOnly}|{snap.ActiveNodeId}|{snap.Nodes.Count}|{snap.Edges.Count}|{string.Join(",", _visibleKinds.OrderBy(x => x))}";
        bool changed = sig != _lastSig;
        _lastSig = sig;

        RebuildHeader(snap);
        RebuildZoomControls();
        RebuildLegend();

        if (changed || forceRefit)
            _canvas.UpdateSnapshot(snap, refit: forceRefit || changed);
        else
            _canvas.InvalidateVisual();
    }

    private void RebuildHeader(WorkspaceGraphSnapshot snap)
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(10, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(VectorIcons.Create(VectorIcons.GraphNetwork, 13.5, p.Fg2Brush));
        left.Children.Add(new Border { Width = 6 });
        left.Children.Add(Ui.Label("关系图谱", 12, FontWeights.SemiBold, p.FgBrush, trim: false));
        left.Children.Add(new Border { Width = 6 });
        left.Children.Add(Ui.Label($"{snap.Nodes.Count}·{snap.Edges.Count}", 10.5, FontWeights.Normal, p.Fg4Brush, trim: false));
        grid.Children.Add(left);

        var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        right.Children.Add(Ui.AppleSegmentedControl(
            new (GraphDataMode, string, Geometry?)[] { (GraphDataMode.Showcase, "演示", null), (GraphDataMode.Live, "实时", null) },
            _dataMode,
            m => { _dataMode = m; Refresh(forceRefit: true); },
            height: 22, fontSize: 10.5));
        right.Children.Add(new Border { Width = 5 });
        right.Children.Add(Ui.AppleFilterChip(_localFocusOnly ? "聚焦" : "全局", _localFocusOnly, () =>
        {
            _localFocusOnly = !_localFocusOnly;
            Refresh(forceRefit: true);
        }, compact: true));
        if (!_isModal)
        {
            right.Children.Add(new Border { Width = 4 });
            right.Children.Add(Ui.IconButton(VectorIcons.Expand, OpenExpandedModal, "全屏展开关系图谱", size: 22, iconSize: 11.5));
        }
        Grid.SetColumn(right, 1);
        grid.Children.Add(right);

        _headerHost.BorderBrush = p.LineBrush;
        _headerHost.BorderThickness = new Thickness(0, 0, 0, 1);
        _headerHost.Child = grid;
    }

    private void RebuildZoomControls()
    {
        var p = ThemeManager.Current;
        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        row.Children.Add(Ui.IconButton(VectorIcons.Minus, () => _canvas.AdjustZoom(1.0 / 1.18), "缩小", size: 24, iconSize: 11));
        row.Children.Add(Ui.IconButton(VectorIcons.CenterFocus, () => _canvas.FitToView(), "适配画布", size: 24, iconSize: 12));
        row.Children.Add(Ui.IconButton(VectorIcons.Plus, () => _canvas.AdjustZoom(1.18), "放大", size: 24, iconSize: 11));

        _zoomHost.Child = new Border
        {
            CornerRadius = new CornerRadius(13),
            Background = p.FrostedBgBrush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(3, 1, 3, 1),
            Child = row
        };
    }

    private void RebuildLegend()
    {
        var p = ThemeManager.Current;
        var wrap = new WrapPanel { Margin = new Thickness(8, 5, 8, 5), VerticalAlignment = VerticalAlignment.Center };
        foreach (var k in GraphNodeKindMeta.All)
        {
            bool active = _visibleKinds.Contains(k);
            var dot = new Ellipse
            {
                Width = 7, Height = 7,
                Fill = new SolidColorBrush(ObsidianGraphCanvas.KindColor(k, p.IsDark)),
                Opacity = active ? 1.0 : 0.35
            };
            var chip = Ui.AppleFilterChip(GraphNodeKindMeta.Label(k), active, () =>
            {
                if (active && _visibleKinds.Count > 1) _visibleKinds.Remove(k);
                else _visibleKinds.Add(k);
                Refresh(forceRefit: true);
            }, leading: dot, compact: true);
            chip.Margin = new Thickness(0, 0, 4, 3);
            wrap.Children.Add(chip);
        }

        _legendHost.BorderBrush = p.LineBrush;
        _legendHost.BorderThickness = new Thickness(0, 1, 0, 0);
        _legendHost.Child = wrap;
    }

    private void OnHoverChanged(GraphNode? node)
    {
        if (node is null) { _hoverBadgeHost.Child = null; return; }
        var p = ThemeManager.Current;
        int deg = _canvas.Engine.Degrees.GetValueOrDefault(node.Id);
        var st = new StackPanel();
        var top = new StackPanel { Orientation = Orientation.Horizontal };
        top.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = new SolidColorBrush(ObsidianGraphCanvas.KindColor(node.Kind, p.IsDark)), Margin = new Thickness(0, 0, 6, 0) });
        top.Children.Add(Ui.Label(node.Label, 11.5, FontWeights.SemiBold, p.FgBrush, trim: false));
        top.Children.Add(new Border { Width = 6 });
        top.Children.Add(Ui.Label($"{deg} 关联", 10, FontWeights.Normal, p.Fg4Brush, trim: false));
        st.Children.Add(top);
        if (!string.IsNullOrEmpty(node.Subtitle))
            st.Children.Add(Ui.Label(node.Subtitle, 10.5, FontWeights.Normal, p.Fg3Brush, trim: false));

        _hoverBadgeHost.Child = new Border
        {
            Background = p.FrostedBgBrush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(9),
            Padding = new Thickness(9, 5, 9, 5),
            Child = st
        };
    }

    private void OnNodeClicked(GraphNode node)
    {
        if (node.Action is not null)
            _onNavigate?.Invoke(node.Action);
    }

    private void OpenExpandedModal()
    {
        var p = ThemeManager.Current;
        var expanded = new ObsidianGraphView(_model, isModal: true, onNavigate: _onNavigate);
        var win = new Window
        {
            Title = "Frog · Obsidian 2D 链路关系图谱",
            Width = 1020,
            Height = 700,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Owner = Window.GetWindow(this),
            Background = p.InspectorCanvasBrush,
            Content = expanded
        };
        Native.Win32Chrome.ApplyModernFrame(win, p.IsDark);
        win.Closed += (_, _) => expanded.Stop();
        win.Show();
    }
}
