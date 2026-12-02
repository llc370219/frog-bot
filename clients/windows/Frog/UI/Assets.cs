using System.Collections.Concurrent;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Frog.Core;
using SkiaSharp;

namespace Frog.UI;

/// <summary>
/// 基于 SkiaSharp 原生解码并缓存全部 WebP 涂鸦头像（224 张）与 Agent 官方 PNG 图标，
/// 保证在全新 Windows 10/11 系统上无需额外商店编解码器即可 100% 离线清晰渲染。
/// </summary>
public static class AssetLoader
{
    private static readonly ConcurrentDictionary<string, BitmapSource?> Cache = new(StringComparer.OrdinalIgnoreCase);
    private static readonly string[] SearchRoots = DiscoverRoots();

    private static string[] DiscoverRoots()
    {
        var list = new List<string>();
        var baseDir = AppContext.BaseDirectory;
        if (!string.IsNullOrEmpty(baseDir))
        {
            list.Add(System.IO.Path.Combine(baseDir, "assets"));
            var cur = new DirectoryInfo(baseDir);
            for (int i = 0; i < 6 && cur is not null; i++)
            {
                var cand = System.IO.Path.Combine(cur.FullName, "assets");
                if (Directory.Exists(cand) && !list.Contains(cand)) list.Add(cand);
                cur = cur.Parent;
            }
        }
        var cwd = System.IO.Path.Combine(Directory.GetCurrentDirectory(), "assets");
        if (Directory.Exists(cwd) && !list.Contains(cwd)) list.Add(cwd);
        return list.ToArray();
    }

    public static BitmapSource? LoadRelative(string relativePath)
    {
        return Cache.GetOrAdd(relativePath, rel =>
        {
            var normalized = rel.Replace('/', System.IO.Path.DirectorySeparatorChar);
            foreach (var root in SearchRoots)
            {
                var full = System.IO.Path.Combine(root, normalized);
                if (!File.Exists(full)) continue;
                var bmp = DecodeWithSkia(full);
                if (bmp is not null) return bmp;
            }
            return null;
        });
    }

    public static BitmapSource? DecodeBytes(byte[] bytes)
    {
        try
        {
            using var skBmp = SKBitmap.Decode(bytes);
            return skBmp is null ? null : ToWpfBitmap(skBmp);
        }
        catch { return null; }
    }

    private static BitmapSource? DecodeWithSkia(string fullPath)
    {
        try
        {
            using var skBmp = SKBitmap.Decode(fullPath);
            return skBmp is null ? null : ToWpfBitmap(skBmp);
        }
        catch { return null; }
    }

    private static BitmapSource? ToWpfBitmap(SKBitmap src)
    {
        using var rgba = new SKBitmap(new SKImageInfo(src.Width, src.Height, SKColorType.Bgra8888, SKAlphaType.Premul));
        if (!src.CopyTo(rgba, SKColorType.Bgra8888))
        {
            using var canvas = new SKCanvas(rgba);
            canvas.DrawBitmap(src, 0, 0);
        }
        var wb = new WriteableBitmap(rgba.Width, rgba.Height, 96, 96, PixelFormats.Pbgra32, null);
        wb.WritePixels(new Int32Rect(0, 0, rgba.Width, rgba.Height), rgba.GetPixels(), rgba.ByteCount, rgba.RowBytes);
        wb.Freeze();
        return wb;
    }

    public static BitmapSource? LoadBotAvatar(BotProfile profile) =>
        LoadRelative("bot-avatars/" + profile.ResolveAvatarFile());

    public static BitmapSource? LoadBotAvatarFile(string file) =>
        LoadRelative("bot-avatars/" + file);

    public static BitmapSource? LoadAgentIcon(string? agentId) =>
        LoadRelative("agent-icons/" + CodingAgentMeta.IconFileName(agentId));
}

public static class AvatarWidgets
{
    /// <summary>
    /// 圆形极简 Bot 头像（深色模式下附带柔和浅灰圆底确保线条清晰锐利，同步 macOS / iOS）。
    /// </summary>
    public static Grid BotAvatar(BotProfile profile, double size = 30, bool forceCircleBacking = false)
    {
        var p = ThemeManager.Current;
        var img = AssetLoader.LoadBotAvatar(profile);
        bool needsBacking = p.IsDark || forceCircleBacking;
        var fill = needsBacking
            ? p.Brush(ThemePalette.Hex(p.IsDark ? 0xEDEDF0u : 0xFFFFFFu))
            : (img is not null ? p.Brush(ThemePalette.Hex(0xF3F3F5u)) : p.S2Brush);

        var root = new Grid { Width = size, Height = size };
        root.Children.Add(new Ellipse { Fill = fill });

        if (img is not null)
        {
            var pad = needsBacking ? size * 0.08 : size * 0.05;
            var view = new Image
            {
                Source = img,
                Stretch = Stretch.Uniform,
                Margin = new Thickness(pad),
                Clip = new EllipseGeometry(new Point((size - pad * 2) / 2, (size - pad * 2) / 2), (size - pad * 2) / 2, (size - pad * 2) / 2)
            };
            RenderOptions.SetBitmapScalingMode(view, BitmapScalingMode.HighQuality);
            root.Children.Add(view);
        }
        else
        {
            var ch = string.IsNullOrEmpty(profile.Name) ? "F" : profile.Name[..1];
            var tb = Ui.Label(ch, size * 0.42, FontWeights.SemiBold,
                p.Brush(ThemePalette.Hex(0x222226)), trim: false);
            tb.HorizontalAlignment = HorizontalAlignment.Center;
            tb.VerticalAlignment = VerticalAlignment.Center;
            root.Children.Add(tb);
        }

        root.Clip = new EllipseGeometry(new Point(size / 2, size / 2), size / 2, size / 2);
        return root;
    }

    public static Border AgentIcon(string? agentId, double size = 20)
    {
        var p = ThemeManager.Current;
        var img = AssetLoader.LoadAgentIcon(agentId);
        var radius = size * 0.22;
        var container = new Border
        {
            Width = size,
            Height = size,
            CornerRadius = new CornerRadius(radius),
            ClipToBounds = true,
            VerticalAlignment = VerticalAlignment.Center
        };
        if (img is not null)
        {
            var view = new Image { Source = img, Stretch = Stretch.Uniform };
            RenderOptions.SetBitmapScalingMode(view, BitmapScalingMode.HighQuality);
            container.Child = view;
        }
        else
        {
            container.Background = p.S2Brush;
            var glyph = VectorIcons.Create(VectorIcons.CodingBraces, size * 0.58, p.Fg3Brush);
            container.Child = glyph;
        }
        return container;
    }
}

/// <summary>
/// 纯矢量 WPF Path 图标集（跨 Win10 / Win11 零缺字、高 DPI 锐利渲染）。
/// </summary>
public static class VectorIcons
{
    public static readonly Geometry SidebarLeft = Parse("M3,4 H21 V20 H3 Z M9,4 V20");
    public static readonly Geometry SidebarRight = Parse("M3,4 H21 V20 H3 Z M15,4 V20");
    public static readonly Geometry ChevronLeft = Parse("M15,6 L9,12 L15,18");
    public static readonly Geometry ChevronRight = Parse("M9,6 L15,12 L9,18");
    public static readonly Geometry ChevronDown = Parse("M6,9 L12,15 L18,9");
    public static readonly Geometry BotChat = Parse("M4,6 C4,4.8 4.9,4 6,4 H18 C19.1,4 20,4.8 20,6 V14 C20,15.1 19.1,16 18,16 H9 L5,20 V16 H6 C4.9,16 4,15.1 4,14 Z");
    public static readonly Geometry CodingBraces = Parse("M8,7 L3,12 L8,17 M16,7 L21,12 L16,17 M13.5,5 L10.5,19");
    public static readonly Geometry Search = Parse("M11,4 A7,7 0 1 0 11,18 A7,7 0 1 0 11,4 Z M16.2,16.2 L20.5,20.5");
    public static readonly Geometry Sliders = Parse("M4,7 H20 M4,12 H20 M4,17 H20 M8,5 V9 M15,10 V14 M10,15 V19");
    public static readonly Geometry Plus = Parse("M12,5 V19 M5,12 H19");
    public static readonly Geometry Minus = Parse("M5,12 H19");
    public static readonly Geometry Refresh = Parse("M19.5,12 A7.5,7.5 0 1 1 17.3,6.7 M19.5,4.5 V8.5 H15.5");
    public static readonly Geometry Settings = Parse("M12,8.5 A3.5,3.5 0 1 0 12,15.5 A3.5,3.5 0 1 0 12,8.5 Z M12,3 V5.5 M12,18.5 V21 M3,12 H5.5 M18.5,12 H21 M5.6,5.6 L7.4,7.4 M16.6,16.6 L18.4,18.4 M18.4,5.6 L16.6,7.4 M7.4,16.6 L5.6,18.4");
    public static readonly Geometry Server = Parse("M4,5 H20 V10 H4 Z M4,14 H20 V19 H4 Z M7.5,7.5 H7.6 M7.5,16.5 H7.6");
    public static readonly Geometry Calendar = Parse("M4,6 H20 V20 H4 Z M4,10 H20 M8,3 V7 M16,3 V7");
    public static readonly Geometry Folder = Parse("M3,6 H9.5 L11.5,8.5 H21 V19 H3 Z");
    public static readonly Geometry FileDoc = Parse("M6,3 H14 L19,8 V21 H6 Z M14,3 V8 H19");
    public static readonly Geometry GraphNetwork = Parse("M6,6 A2.2,2.2 0 1 0 6,10.4 A2.2,2.2 0 1 0 6,6 M18,6 A2.2,2.2 0 1 0 18,10.4 A2.2,2.2 0 1 0 18,6 M12,15.5 A2.2,2.2 0 1 0 12,19.9 A2.2,2.2 0 1 0 12,15.5 M8,8.8 L16,8.8 M7.2,10.2 L11,15.8 M16.8,10.2 L13,15.8");
    public static readonly Geometry Expand = Parse("M14,4 H20 V10 M20,4 L13,11 M10,20 H4 V14 M4,20 L11,13");
    public static readonly Geometry CenterFocus = Parse("M12,3 V6 M12,18 V21 M3,12 H6 M18,12 H21 M12,8.5 A3.5,3.5 0 1 0 12,15.5 A3.5,3.5 0 1 0 12,8.5");
    public static readonly Geometry TasksList = Parse("M8,6 H20 M8,12 H20 M8,18 H20 M4,6 H4.2 M4,12 H4.2 M4,18 H4.2");
    public static readonly Geometry Shield = Parse("M12,3 L19,6 V12 C19,16.5 16,19.5 12,21 C8,19.5 5,16.5 5,12 V6 Z");
    public static readonly Geometry Sparkles = Parse("M12,3 L14,9 L20,11 L14,13 L12,19 L10,13 L4,11 L10,9 Z");
    public static readonly Geometry Send = Parse("M4,12 L20,4 L15,20 L11.5,13.5 Z M11.5,13.5 L20,4");
    public static readonly Geometry StopSquare = Parse("M6.5,6.5 H17.5 V17.5 H6.5 Z");
    public static readonly Geometry Paperclip = Parse("M16.5,6.5 L8.5,14.5 C7.1,15.9 7.1,18.1 8.5,19.5 C9.9,20.9 12.1,20.9 13.5,19.5 L20.5,12.5 C22.5,10.5 22.5,7.2 20.5,5.2 C18.5,3.2 15.2,3.2 13.2,5.2 L5.5,12.9");
    public static readonly Geometry Pin = Parse("M9,4 H15 L14,11 L17,14 H7 L10,11 Z M12,14 V20");
    public static readonly Geometry Trash = Parse("M5,7 H19 M9,7 V4 H15 V7 M7,7 L8,20 H16 L17,7");
    public static readonly Geometry Edit = Parse("M4,20 H8 L19,9 L15,5 L4,16 Z");
    public static readonly Geometry Minimize = Parse("M5,12 H19");
    public static readonly Geometry Maximize = Parse("M5,5 H19 V19 H5 Z");
    public static readonly Geometry Close = Parse("M6,6 L18,18 M18,6 L6,18");
    public static readonly Geometry Check = Parse("M5,12.5 L10,17.5 L19,7");
    public static readonly Geometry Play = Parse("M7,5 L19,12 L7,19 Z");

    private static Geometry Parse(string data)
    {
        var g = Geometry.Parse(data);
        g.Freeze();
        return g;
    }

    public static Viewbox Create(Geometry geom, double size, Brush stroke, double strokeThickness = 1.75) => new()
    {
        Width = size,
        Height = size,
        Stretch = Stretch.Uniform,
        VerticalAlignment = VerticalAlignment.Center,
        HorizontalAlignment = HorizontalAlignment.Center,
        Child = new Canvas
        {
            Width = 24,
            Height = 24,
            Children =
            {
                new System.Windows.Shapes.Path
                {
                    Data = geom,
                    Stroke = stroke,
                    StrokeThickness = strokeThickness,
                    StrokeStartLineCap = PenLineCap.Round,
                    StrokeEndLineCap = PenLineCap.Round,
                    StrokeLineJoin = PenLineJoin.Round
                }
            }
        }
    };
}
