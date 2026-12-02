using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;
using Microsoft.Win32;

namespace Frog.UI;

/// <summary>
/// 极简单色调主题色板（严格对齐 macOS / iOS 端视觉系统），支持浅色、深色与跟随 Windows 系统深浅色。
/// </summary>
public sealed class ThemePalette
{
    public bool IsDark { get; init; }
    public Color Bg { get; init; }
    public Color Sidebar { get; init; }
    public Color InspectorCanvas { get; init; }
    public Color Card { get; init; }
    public Color CardHover { get; init; }
    public Color S1 { get; init; }
    public Color S2 { get; init; }
    public Color Line { get; init; }
    public Color LineStrong { get; init; }
    public Color Fg { get; init; }
    public Color Fg2 { get; init; }
    public Color Fg3 { get; init; }
    public Color Fg4 { get; init; }
    public Color Accent { get; init; }
    public Color AccentFg { get; init; }
    public Color AccentSoft { get; init; }
    public Color UserBubble { get; init; }
    public Color UserText { get; init; }
    public Color FrostedBg { get; init; }
    public Color FrostedBorder { get; init; }
    public Color StatusOnline { get; init; }
    public Color StatusBusy { get; init; }
    public Color StatusWarn { get; init; }
    public Color StatusDanger { get; init; }
    public Color CalendarToday { get; init; }
    public Color UnreadBadge { get; init; }

    public SolidColorBrush Brush(Color c)
    {
        var b = new SolidColorBrush(c);
        b.Freeze();
        return b;
    }

    public SolidColorBrush BgBrush => Brush(Bg);
    public SolidColorBrush SidebarBrush => Brush(Sidebar);
    public SolidColorBrush InspectorCanvasBrush => Brush(InspectorCanvas);
    public SolidColorBrush CardBrush => Brush(Card);
    public SolidColorBrush CardHoverBrush => Brush(CardHover);
    public SolidColorBrush S1Brush => Brush(S1);
    public SolidColorBrush S2Brush => Brush(S2);
    public SolidColorBrush LineBrush => Brush(Line);
    public SolidColorBrush LineStrongBrush => Brush(LineStrong);
    public SolidColorBrush FgBrush => Brush(Fg);
    public SolidColorBrush Fg2Brush => Brush(Fg2);
    public SolidColorBrush Fg3Brush => Brush(Fg3);
    public SolidColorBrush Fg4Brush => Brush(Fg4);
    public SolidColorBrush AccentBrush => Brush(Accent);
    public SolidColorBrush AccentFgBrush => Brush(AccentFg);
    public SolidColorBrush AccentSoftBrush => Brush(AccentSoft);
    public SolidColorBrush UserBubbleBrush => Brush(UserBubble);
    public SolidColorBrush UserTextBrush => Brush(UserText);
    public SolidColorBrush FrostedBgBrush => Brush(FrostedBg);
    public SolidColorBrush FrostedBorderBrush => Brush(FrostedBorder);
    public SolidColorBrush StatusOnlineBrush => Brush(StatusOnline);
    public SolidColorBrush StatusBusyBrush => Brush(StatusBusy);
    public SolidColorBrush StatusWarnBrush => Brush(StatusWarn);
    public SolidColorBrush StatusDangerBrush => Brush(StatusDanger);
    public SolidColorBrush CalendarTodayBrush => Brush(CalendarToday);
    public SolidColorBrush UnreadBadgeBrush => Brush(UnreadBadge);

    public static Color Hex(uint rgb, byte alpha = 0xFF) =>
        Color.FromArgb(alpha, (byte)((rgb >> 16) & 0xFF), (byte)((rgb >> 8) & 0xFF), (byte)(rgb & 0xFF));

    public static readonly ThemePalette Light = new()
    {
        IsDark = false,
        Bg = Hex(0xFFFFFF),
        Sidebar = Hex(0xF6F6F7),
        InspectorCanvas = Hex(0xF7F7F8),
        Card = Hex(0xFFFFFF),
        CardHover = Hex(0xEFEFF2),
        S1 = Hex(0xF1F1F3),
        S2 = Hex(0xE6E6EA),
        Line = Hex(0x000000, 0x16),
        LineStrong = Hex(0x000000, 0x26),
        Fg = Hex(0x141416),
        Fg2 = Hex(0x3A3A40),
        Fg3 = Hex(0x6E6E76),
        Fg4 = Hex(0x9A9AA3),
        Accent = Hex(0x18181B),
        AccentFg = Hex(0xFFFFFF),
        AccentSoft = Hex(0x18181B, 0x14),
        UserBubble = Hex(0x18181B),
        UserText = Hex(0xFFFFFF),
        FrostedBg = Hex(0xFFFFFF, 0xCC),
        FrostedBorder = Hex(0x000000, 0x18),
        StatusOnline = Hex(0x22995D),
        StatusBusy = Hex(0x3672E8),
        StatusWarn = Hex(0xD1861D),
        StatusDanger = Hex(0xD93838),
        CalendarToday = Hex(0xE85A4F),
        UnreadBadge = Hex(0x2574F5)
    };

    public static readonly ThemePalette Dark = new()
    {
        IsDark = true,
        Bg = Hex(0x161618),
        Sidebar = Hex(0x1D1D20),
        InspectorCanvas = Hex(0x19191C),
        Card = Hex(0x222226),
        CardHover = Hex(0x2B2B30),
        S1 = Hex(0x252529),
        S2 = Hex(0x313137),
        Line = Hex(0xFFFFFF, 0x16),
        LineStrong = Hex(0xFFFFFF, 0x28),
        Fg = Hex(0xF2F2F5),
        Fg2 = Hex(0xC8C8D0),
        Fg3 = Hex(0x8E8E98),
        Fg4 = Hex(0x666670),
        Accent = Hex(0xF2F2F5),
        AccentFg = Hex(0x141416),
        AccentSoft = Hex(0xFFFFFF, 0x18),
        UserBubble = Hex(0x2E2E34),
        UserText = Hex(0xF2F2F5),
        FrostedBg = Hex(0x252529, 0xCC),
        FrostedBorder = Hex(0xFFFFFF, 0x1E),
        StatusOnline = Hex(0x45D68C),
        StatusBusy = Hex(0x5EA1FF),
        StatusWarn = Hex(0xF2B355),
        StatusDanger = Hex(0xF26868),
        CalendarToday = Hex(0xEC6256),
        UnreadBadge = Hex(0x3B82F6)
    };
}

public static class ThemeManager
{
    public static ThemePreference Preference { get; private set; } = ThemePreference.System;
    public static ThemePalette Current { get; private set; } = Resolve(ThemePreference.System);
    public static event Action? ThemeChanged;

    public static FontFamily UiFont { get; } = new("Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI");
    public static FontFamily MonoFont { get; } = new("Cascadia Code, Consolas, Courier New");

    public static void SetPreference(ThemePreference pref)
    {
        Preference = pref;
        var next = Resolve(pref);
        bool changed = next.IsDark != Current.IsDark;
        Current = next;
        if (changed) ThemeChanged?.Invoke();
    }

    public static ThemePalette Resolve(ThemePreference pref) => pref switch
    {
        ThemePreference.Light => ThemePalette.Light,
        ThemePreference.Dark => ThemePalette.Dark,
        _ => DetectSystemDark() ? ThemePalette.Dark : ThemePalette.Light
    };

    private static bool DetectSystemDark()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            var val = key?.GetValue("AppsUseLightTheme");
            if (val is int i) return i == 0;
        }
        catch { }
        return true; // 默认深色以契合现代桌面工作台
    }
}

public enum PillButtonKind { Primary, Secondary, Danger, Ghost }

/// <summary>
/// 声明式极简 WPF 原生控件构建器（零 XAML 依赖，macOS/Windows 均能零错误编译，交互细腻平滑）。
/// </summary>
public static class Ui
{
    public static TextBlock Label(string text, double size = 12.5, FontWeight? weight = null, Brush? color = null, bool trim = true) => new()
    {
        Text = text,
        FontFamily = ThemeManager.UiFont,
        FontSize = size,
        FontWeight = weight ?? FontWeights.Normal,
        Foreground = color ?? ThemeManager.Current.FgBrush,
        TextTrimming = trim ? TextTrimming.CharacterEllipsis : TextTrimming.None,
        VerticalAlignment = VerticalAlignment.Center
    };

    public static Border DividerH(ThemePalette? p = null)
    {
        p ??= ThemeManager.Current;
        return new Border { Height = 1, Background = p.LineBrush, SnapsToDevicePixels = true };
    }

    public static Border DividerV(ThemePalette? p = null)
    {
        p ??= ThemeManager.Current;
        return new Border { Width = 1, Background = p.LineBrush, SnapsToDevicePixels = true };
    }

    /// <summary>
    /// 紧凑定高分段切换控件（修复椭圆拉伸问题：严格定高 26px，胶囊底槽 + 选中胶囊块）。
    /// </summary>
    public static Border AppleSegmentedControl<T>(
        IEnumerable<(T Value, string Text, Geometry? Icon)> items,
        T selected,
        Action<T> onSelect,
        double height = 26,
        double fontSize = 11.5)
    {
        var p = ThemeManager.Current;
        var panel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };

        foreach (var item in items)
        {
            bool active = EqualityComparer<T>.Default.Equals(item.Value, selected);
            var cell = new Border
            {
                Height = height - 4,
                CornerRadius = new CornerRadius((height - 4) / 2.0),
                Padding = new Thickness(string.IsNullOrEmpty(item.Text) ? 10 : 10, 0, string.IsNullOrEmpty(item.Text) ? 10 : 10, 0),
                Background = active ? (p.IsDark ? p.Brush(ThemePalette.Hex(0x46464D)) : p.CardBrush) : Brushes.Transparent,
                BorderThickness = active ? new Thickness(0.5) : new Thickness(0),
                BorderBrush = active ? p.LineStrongBrush : Brushes.Transparent,
                Cursor = Cursors.Hand,
                VerticalAlignment = VerticalAlignment.Center
            };

            var inner = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center
            };
            if (item.Icon is not null)
            {
                inner.Children.Add(VectorIcons.Create(item.Icon, 13, active ? p.FgBrush : p.Fg3Brush));
            }
            if (!string.IsNullOrEmpty(item.Text))
            {
                if (item.Icon is not null) inner.Children.Add(new Border { Width = 4 });
                inner.Children.Add(Label(item.Text, fontSize, active ? FontWeights.SemiBold : FontWeights.Medium,
                    active ? p.FgBrush : p.Fg3Brush, trim: false));
            }
            cell.Child = inner;
            var val = item.Value;
            cell.MouseLeftButtonUp += (_, e) => { e.Handled = true; onSelect(val); };
            if (!active)
            {
                cell.MouseEnter += (_, _) => cell.Background = p.Brush(p.IsDark ? ThemePalette.Hex(0xFFFFFF, 0x0C) : ThemePalette.Hex(0x000000, 0x08));
                cell.MouseLeave += (_, _) => cell.Background = Brushes.Transparent;
            }
            panel.Children.Add(cell);
        }

        return new Border
        {
            Height = height,
            CornerRadius = new CornerRadius(height / 2.0),
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(2),
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            Child = panel
        };
    }

    public static Border AppleFilterChip(string text, bool active, Action onClick, UIElement? leading = null, bool compact = false)
    {
        var p = ThemeManager.Current;
        var h = compact ? 22.0 : 26.0;
        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (leading is not null)
        {
            row.Children.Add(leading);
            row.Children.Add(new Border { Width = 5 });
        }
        row.Children.Add(Label(text, compact ? 11 : 11.5, active ? FontWeights.SemiBold : FontWeights.Medium,
            active ? p.FgBrush : p.Fg3Brush, trim: false));

        var bg = active ? (p.IsDark ? p.Brush(ThemePalette.Hex(0x46464D)) : p.S2Brush) : p.S1Brush;
        var b = new Border
        {
            Height = h,
            CornerRadius = new CornerRadius(h / 2.0),
            Padding = new Thickness(compact ? 8 : 10, 0, compact ? 8 : 10, 0),
            Background = bg,
            BorderBrush = active ? p.LineStrongBrush : p.LineBrush,
            BorderThickness = new Thickness(1),
            Cursor = Cursors.Hand,
            Child = row
        };
        b.MouseLeftButtonUp += (_, e) => { e.Handled = true; onClick(); };
        if (!active)
        {
            b.MouseEnter += (_, _) => b.Background = p.CardHoverBrush;
            b.MouseLeave += (_, _) => b.Background = bg;
        }
        return b;
    }

    /// <summary>
    /// 极简单色开关（匹配 macOS / iOS MonochromeSwitch）。
    /// </summary>
    public static Border MonochromeSwitch(bool isOn, Action<bool> onToggle)
    {
        var p = ThemeManager.Current;
        var track = new Border
        {
            Width = 32,
            Height = 18,
            CornerRadius = new CornerRadius(9),
            Background = isOn ? p.AccentBrush : p.S2Brush,
            Cursor = Cursors.Hand,
            Padding = new Thickness(2),
            VerticalAlignment = VerticalAlignment.Center
        };
        var knob = new Ellipse
        {
            Width = 14,
            Height = 14,
            Fill = isOn ? p.AccentFgBrush : p.Fg3Brush,
            HorizontalAlignment = isOn ? HorizontalAlignment.Right : HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center
        };
        track.Child = knob;
        track.MouseLeftButtonUp += (_, e) => { e.Handled = true; onToggle(!isOn); };
        return track;
    }

    /// <summary>
    /// 半透明毛玻璃顶栏标题胶囊（同步 iOS / macOS 气泡标题设计）。
    /// </summary>
    public static Border FrostedCapsule(UIElement content, Action? onClick = null)
    {
        var p = ThemeManager.Current;
        var b = new Border
        {
            Height = 30,
            CornerRadius = new CornerRadius(15),
            Background = p.FrostedBgBrush,
            BorderBrush = p.FrostedBorderBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(6, 0, 12, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Child = content,
            Cursor = onClick is not null ? Cursors.Hand : Cursors.Arrow
        };
        if (onClick is not null)
        {
            b.MouseLeftButtonUp += (_, e) => { e.Handled = true; onClick(); };
            b.MouseEnter += (_, _) => b.Background = p.CardHoverBrush;
            b.MouseLeave += (_, _) => b.Background = p.FrostedBgBrush;
        }
        return b;
    }

    public static Border PillButton(string text, PillButtonKind kind, Action onClick, bool compact = false, Geometry? icon = null, bool enabled = true)
    {
        var p = ThemeManager.Current;
        var (bg, fg, border) = kind switch
        {
            PillButtonKind.Primary => (p.AccentBrush, p.AccentFgBrush, p.AccentBrush),
            PillButtonKind.Danger => (p.StatusDangerBrush, p.Brush(Colors.White), p.StatusDangerBrush),
            PillButtonKind.Ghost => (Brushes.Transparent, p.Fg2Brush, Brushes.Transparent),
            _ => (p.S1Brush, p.FgBrush, p.LineBrush)
        };

        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center
        };
        if (icon is not null)
        {
            row.Children.Add(VectorIcons.Create(icon, compact ? 11.5 : 13, fg));
            if (!string.IsNullOrEmpty(text)) row.Children.Add(new Border { Width = 5 });
        }
        if (!string.IsNullOrEmpty(text))
        {
            row.Children.Add(Label(text, compact ? 11.5 : 12.5, FontWeights.Medium, fg, trim: false));
        }

        double h = compact ? 26 : 30;
        var b = new Border
        {
            Height = h,
            CornerRadius = new CornerRadius(h / 2.0),
            Padding = new Thickness(compact ? 10 : 14, 0, compact ? 10 : 14, 0),
            Background = bg,
            BorderBrush = border,
            BorderThickness = new Thickness(kind == PillButtonKind.Ghost ? 0 : 1),
            Cursor = enabled ? Cursors.Hand : Cursors.Arrow,
            Opacity = enabled ? 1.0 : 0.45,
            Child = row
        };
        if (enabled)
        {
            b.MouseLeftButtonUp += (_, e) => { e.Handled = true; onClick(); };
            b.MouseEnter += (_, _) => b.Opacity = 0.85;
            b.MouseLeave += (_, _) => b.Opacity = 1.0;
        }
        return b;
    }

    public static Border IconButton(Geometry icon, Action onClick, string? tooltip = null, double size = 28, double iconSize = 14, bool active = false, bool enabled = true)
    {
        var p = ThemeManager.Current;
        var baseBg = active ? p.AccentSoftBrush : Brushes.Transparent;
        var b = new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new CornerRadius(7),
            Background = baseBg,
            Cursor = enabled ? Cursors.Hand : Cursors.Arrow,
            Opacity = enabled ? 1.0 : 0.38,
            ToolTip = tooltip,
            Child = VectorIcons.Create(icon, iconSize, active ? p.FgBrush : p.Fg2Brush)
        };
        if (enabled)
        {
            b.MouseLeftButtonUp += (_, e) => { e.Handled = true; onClick(); };
            b.MouseEnter += (_, _) => b.Background = p.CardHoverBrush;
            b.MouseLeave += (_, _) => b.Background = baseBg;
        }
        return b;
    }

    public static ScrollViewer MakeScrollViewer(UIElement content) => new()
    {
        Content = content,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        CanContentScroll = false,
        PanningMode = PanningMode.VerticalOnly
    };

    public static (Border Container, TextBox Box) MakeSearchBox(string placeholder, string initial, Action<string> onChanged)
    {
        var p = ThemeManager.Current;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var icon = VectorIcons.Create(VectorIcons.Search, 12.5, p.Fg4Brush);
        icon.Margin = new Thickness(8, 0, 5, 0);
        Grid.SetColumn(icon, 0);
        grid.Children.Add(icon);

        var placeholderBlock = Label(placeholder, 12, FontWeights.Normal, p.Fg4Brush);
        placeholderBlock.IsHitTestVisible = false;
        placeholderBlock.Visibility = string.IsNullOrEmpty(initial) ? Visibility.Visible : Visibility.Collapsed;
        Grid.SetColumn(placeholderBlock, 1);
        grid.Children.Add(placeholderBlock);

        var tb = new TextBox
        {
            Text = initial,
            FontFamily = ThemeManager.UiFont,
            FontSize = 12,
            Foreground = p.FgBrush,
            CaretBrush = p.FgBrush,
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            VerticalContentAlignment = VerticalAlignment.Center,
            Padding = new Thickness(0, 0, 6, 0)
        };
        tb.TextChanged += (_, _) =>
        {
            placeholderBlock.Visibility = string.IsNullOrEmpty(tb.Text) ? Visibility.Visible : Visibility.Collapsed;
            onChanged(tb.Text);
        };
        Grid.SetColumn(tb, 1);
        grid.Children.Add(tb);

        var container = new Border
        {
            Height = 28,
            CornerRadius = new CornerRadius(8),
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Child = grid
        };
        return (container, tb);
    }

    public static TextBox MakeInput(string initial = "", bool multiLine = false, double minHeight = 32)
    {
        var p = ThemeManager.Current;
        return new TextBox
        {
            Text = initial,
            FontFamily = ThemeManager.UiFont,
            FontSize = 12.5,
            Foreground = p.FgBrush,
            CaretBrush = p.FgBrush,
            Background = p.S1Brush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(8, 6, 8, 6),
            AcceptsReturn = multiLine,
            TextWrapping = multiLine ? TextWrapping.Wrap : TextWrapping.NoWrap,
            MinHeight = minHeight,
            VerticalContentAlignment = multiLine ? VerticalAlignment.Top : VerticalAlignment.Center
        };
    }

    public static Popup CreatePopup(UIElement target, UIElement content, PlacementMode placement = PlacementMode.Bottom)
    {
        var p = ThemeManager.Current;
        var card = new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(8),
            Margin = new Thickness(6),
            Child = content
        };
        return new Popup
        {
            PlacementTarget = target,
            Placement = placement,
            StaysOpen = false,
            AllowsTransparency = true,
            PopupAnimation = PopupAnimation.Fade,
            Child = card
        };
    }
}
