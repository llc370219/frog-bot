using System.Diagnostics;
using System.IO;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;
using Microsoft.Win32;

namespace Frog.UI;

/// <summary>
/// 轻量级原生 Markdown 渲染器（支持标题、粗体、行内代码、代码块+一键复制、无序列表）。
/// </summary>
public static class MarkdownRenderer
{
    public static StackPanel Render(string text, bool isUserBubble = false)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel();
        if (string.IsNullOrEmpty(text)) return root;

        var fg = isUserBubble ? p.UserTextBrush : p.FgBrush;
        var lines = text.Replace("\r\n", "\n").Split('\n');
        bool inCode = false;
        var codeLang = "";
        var codeBuf = new List<string>();
        var paraBuf = new List<string>();

        void FlushParagraph()
        {
            if (paraBuf.Count == 0) return;
            var block = string.Join("\n", paraBuf);
            paraBuf.Clear();
            var rtb = new TextBlock
            {
                FontFamily = ThemeManager.UiFont,
                FontSize = 13.5,
                Foreground = fg,
                TextWrapping = TextWrapping.Wrap,
                LineHeight = 21,
                Margin = new Thickness(0, 1, 0, 4)
            };
            AppendInlines(rtb.Inlines, block, fg, isUserBubble);
            root.Children.Add(rtb);
        }

        void FlushCode()
        {
            var codeText = string.Join("\n", codeBuf);
            codeBuf.Clear();
            var hdr = new Grid { Margin = new Thickness(10, 5, 8, 5) };
            hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            hdr.Children.Add(Ui.Label(string.IsNullOrWhiteSpace(codeLang) ? "code" : codeLang, 10.5, FontWeights.Medium, p.Fg4Brush));
            var copyBtn = Ui.PillButton("复制", PillButtonKind.Ghost, () =>
            {
                try { Clipboard.SetText(codeText); } catch { }
            }, compact: true);
            Grid.SetColumn(copyBtn, 1);
            hdr.Children.Add(copyBtn);

            var codeTb = new TextBox
            {
                Text = codeText,
                IsReadOnly = true,
                FontFamily = ThemeManager.MonoFont,
                FontSize = 12,
                Foreground = p.FgBrush,
                Background = Brushes.Transparent,
                BorderThickness = new Thickness(0),
                Padding = new Thickness(10, 6, 10, 10),
                TextWrapping = TextWrapping.NoWrap,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto
            };

            var stack = new StackPanel();
            stack.Children.Add(hdr);
            stack.Children.Add(Ui.DividerH(p));
            stack.Children.Add(codeTb);

            root.Children.Add(new Border
            {
                Background = p.IsDark ? p.Brush(ThemePalette.Hex(0x111113)) : p.S1Brush,
                BorderBrush = p.LineBrush,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Margin = new Thickness(0, 4, 0, 6),
                Child = stack
            });
        }

        foreach (var raw in lines)
        {
            var trimmed = raw.TrimStart();
            if (trimmed.StartsWith("```", StringComparison.Ordinal))
            {
                if (!inCode)
                {
                    FlushParagraph();
                    inCode = true;
                    codeLang = trimmed[3..].Trim();
                }
                else
                {
                    inCode = false;
                    FlushCode();
                }
                continue;
            }
            if (inCode) { codeBuf.Add(raw); continue; }

            if (trimmed.StartsWith("### ", StringComparison.Ordinal))
            {
                FlushParagraph();
                root.Children.Add(Ui.Label(trimmed[4..], 14, FontWeights.SemiBold, fg, trim: false));
                continue;
            }
            if (trimmed.StartsWith("## ", StringComparison.Ordinal))
            {
                FlushParagraph();
                root.Children.Add(Ui.Label(trimmed[3..], 15, FontWeights.SemiBold, fg, trim: false));
                continue;
            }
            if (trimmed.StartsWith("# ", StringComparison.Ordinal))
            {
                FlushParagraph();
                root.Children.Add(Ui.Label(trimmed[2..], 16, FontWeights.Bold, fg, trim: false));
                continue;
            }
            if (string.IsNullOrWhiteSpace(raw))
            {
                FlushParagraph();
                continue;
            }
            paraBuf.Add(raw);
        }

        if (inCode) FlushCode();
        FlushParagraph();
        return root;
    }

    private static readonly Regex InlinePattern = new(@"(`[^`]+`|\*\*[^*]+\*\*)", RegexOptions.Compiled);

    private static void AppendInlines(InlineCollection inlines, string text, Brush fg, bool isUserBubble)
    {
        var p = ThemeManager.Current;
        int pos = 0;
        foreach (Match m in InlinePattern.Matches(text))
        {
            if (m.Index > pos) inlines.Add(new Run(text[pos..m.Index]) { Foreground = fg });
            var tok = m.Value;
            if (tok.StartsWith('`') && tok.EndsWith('`') && tok.Length >= 2)
            {
                inlines.Add(new Run(" " + tok[1..^1] + " ")
                {
                    FontFamily = ThemeManager.MonoFont,
                    FontSize = 12,
                    Background = isUserBubble ? p.Brush(ThemePalette.Hex(0xFFFFFF, 0x20)) : p.S2Brush,
                    Foreground = fg
                });
            }
            else if (tok.StartsWith("**", StringComparison.Ordinal) && tok.EndsWith("**", StringComparison.Ordinal) && tok.Length >= 4)
            {
                inlines.Add(new Run(tok[2..^2]) { FontWeight = FontWeights.SemiBold, Foreground = fg });
            }
            pos = m.Index + m.Length;
        }
        if (pos < text.Length) inlines.Add(new Run(text[pos..]) { Foreground = fg });
    }
}

/// <summary>
/// Bot 对话主工作台（同步 macOS 重构版）：
/// - 44px 顶栏：毛玻璃 Bot 标题胶囊、模型胶囊选择菜单、V2 总控盾牌、任务托盘（空态显示“暂无后台任务”）、右侧栏开关
/// - 干净空白空对话画布（已移除旧版 4 张提示卡）
/// - 实时时间线：消息、流式思考/回复、后台任务卡、审批卡、选项卡、密钥卡
/// - 底部多行输入框（Enter 发送、Shift+Enter 换行、拖拽/点击上传附件）
/// </summary>
public sealed class ChatView : Border
{
    private readonly AppModel _model;
    private readonly Func<UIElement?> _leadingChromeProvider;
    private readonly Func<UIElement?> _trailingChromeProvider;
    private readonly Action<ServerEntry> _onOpenV2Control;

    private readonly Grid _root = new();
    private readonly Border _topBar = new();
    private readonly ScrollViewer _scroller;
    private readonly StackPanel _timeline = new() { Margin = new Thickness(20, 14, 20, 14) };
    private readonly Border _composerHost = new();

    private TextBox? _inputBox;
    private string? _lastRenderedSessionKey;
    private readonly HashSet<string> _expandedTasks = new();
    private readonly HashSet<string> _expandedThinking = new();

    public ChatView(
        AppModel model,
        Func<UIElement?> leadingChromeProvider,
        Func<UIElement?> trailingChromeProvider,
        Action<ServerEntry> onOpenV2Control)
    {
        _model = model;
        _leadingChromeProvider = leadingChromeProvider;
        _trailingChromeProvider = trailingChromeProvider;
        _onOpenV2Control = onOpenV2Control;

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        Grid.SetRow(_topBar, 0);
        _scroller = Ui.MakeScrollViewer(_timeline);
        Grid.SetRow(_scroller, 1);
        Grid.SetRow(_composerHost, 2);

        _root.Children.Add(_topBar);
        _root.Children.Add(_scroller);
        _root.Children.Add(_composerHost);

        AllowDrop = true;
        Drop += OnFilesDropped;

        Child = _root;
        Refresh();
    }

    public void Refresh()
    {
        var p = ThemeManager.Current;
        Background = p.BgBrush;
        var session = _model.ActiveBotSession;
        bool sessionSwitched = _lastRenderedSessionKey != session?.Ref.Key;
        _lastRenderedSessionKey = session?.Ref.Key;

        RebuildTopBar(session);
        RebuildTimeline(session);
        if (sessionSwitched || _inputBox is null)
            RebuildComposer(session);
        else
            UpdateComposerActionState(session);

        if (sessionSwitched)
            Dispatcher.BeginInvoke(() => _scroller.ScrollToEnd());
    }

    private void RebuildTopBar(BotSession? session)
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(12, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (_leadingChromeProvider() is { } leadChrome)
        {
            left.Children.Add(leadChrome);
            left.Children.Add(new Border { Width = 8 });
        }

        if (session is not null)
        {
            // 毛玻璃气泡标题胶囊（匹配 iOS / macOS）
            var titleRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            titleRow.Children.Add(AvatarWidgets.BotAvatar(session.Profile, 22));
            titleRow.Children.Add(new Border { Width = 8 });
            titleRow.Children.Add(Ui.Label(session.Profile.Name, 13, FontWeights.SemiBold, p.FgBrush, trim: false));
            var sub = session.IsLocalDevice ? session.Server.Name : session.DeviceName;
            titleRow.Children.Add(new Border { Width = 6 });
            titleRow.Children.Add(Ui.Label(sub, 11, FontWeights.Normal, p.Fg4Brush, trim: false));
            left.Children.Add(Ui.FrostedCapsule(titleRow));
        }
        Grid.SetColumn(left, 0);
        grid.Children.Add(left);

        var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (session is not null)
        {
            // 模型胶囊菜单
            var modelLabel = string.IsNullOrWhiteSpace(session.Info?.ChatModel) ? "未选模型" : session.Info!.ChatModel!;
            Border? modelPill = null;
            var mRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            mRow.Children.Add(VectorIcons.Create(VectorIcons.Sparkles, 12, p.Fg3Brush));
            mRow.Children.Add(new Border { Width = 5 });
            mRow.Children.Add(Ui.Label(modelLabel, 11.5, FontWeights.Medium, p.Fg2Brush, trim: false));
            modelPill = new Border
            {
                Height = 28,
                CornerRadius = new CornerRadius(14),
                Background = p.S1Brush,
                BorderBrush = p.LineBrush,
                BorderThickness = new Thickness(1),
                Padding = new Thickness(10, 0, 10, 0),
                Cursor = Cursors.Hand,
                Child = mRow
            };
            modelPill.MouseLeftButtonUp += (_, e) => { e.Handled = true; ShowModelMenuPopup(modelPill, session); };
            modelPill.MouseEnter += (_, _) => modelPill.Background = p.CardHoverBrush;
            modelPill.MouseLeave += (_, _) => modelPill.Background = p.S1Brush;
            right.Children.Add(modelPill);
            right.Children.Add(new Border { Width = 6 });

            if (session.Busy)
            {
                right.Children.Add(Ui.PillButton("停止", PillButtonKind.Danger, () => _ = session.StopReplyAsync(), compact: true, icon: VectorIcons.StopSquare));
                right.Children.Add(new Border { Width = 6 });
            }

            // V2 总控盾牌
            var v2Att = session.Server.Gateway.AttentionCount;
            var shieldBtn = Ui.IconButton(VectorIcons.Shield, () => _onOpenV2Control(session.Server),
                v2Att > 0 ? $"V2 安全总控（{v2Att} 项待处理）" : "V2 安全总控中心", active: v2Att > 0);
            right.Children.Add(shieldBtn);
            right.Children.Add(new Border { Width = 4 });

            // 后台任务托盘按钮（空态显示“暂无后台任务”，永不塌陷）
            Border? trayBtn = null;
            trayBtn = Ui.IconButton(VectorIcons.TasksList, () =>
            {
                if (trayBtn is not null) ShowTaskTrayPopup(trayBtn, session);
            }, "后台任务", active: session.Working);
            right.Children.Add(trayBtn);
            right.Children.Add(new Border { Width = 4 });
        }

        if (_trailingChromeProvider() is { } trailChrome)
            right.Children.Add(trailChrome);

        Grid.SetColumn(right, 2);
        grid.Children.Add(right);

        _topBar.BorderBrush = p.LineBrush;
        _topBar.BorderThickness = new Thickness(0, 0, 0, 1);
        _topBar.Child = grid;
    }

    private void ShowModelMenuPopup(UIElement anchor, BotSession session)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 280 };
        root.Children.Add(Ui.Label("切换聊天模型", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        root.Children.Add(new Border { Height = 6 });
        var listHost = new StackPanel();
        listHost.Children.Add(Ui.Label("正在加载模型列表…", 11.5, FontWeights.Normal, p.Fg4Brush));
        root.Children.Add(listHost);

        var popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;

        _ = Task.Run(async () =>
        {
            try
            {
                var settings = await session.LoadSettingsAsync();
                Dispatcher.Invoke(() =>
                {
                    listHost.Children.Clear();
                    var enabledChannels = settings.Channels.Where(c => c.Enabled && c.VisibleModels.Count > 0).ToList();
                    if (enabledChannels.Count == 0)
                    {
                        listHost.Children.Add(Ui.Label("未配置可用渠道，请在「设置 › 服务器」中添加", 11.5, FontWeights.Normal, p.Fg4Brush, trim: false));
                        return;
                    }
                    foreach (var ch in enabledChannels)
                    {
                        listHost.Children.Add(Ui.Label(ch.Name, 10.5, FontWeights.SemiBold, p.Fg4Brush));
                        foreach (var m in ch.VisibleModels.Take(12))
                        {
                            bool active = ch.Id == settings.ChatChannelId && m == settings.ChatModel;
                            var row = new Grid { Margin = new Thickness(6, 4, 6, 4) };
                            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                            row.Children.Add(Ui.Label(m, 12, active ? FontWeights.SemiBold : FontWeights.Normal, p.FgBrush));
                            if (active)
                            {
                                var ck = VectorIcons.Create(VectorIcons.Check, 12, p.FgBrush);
                                Grid.SetColumn(ck, 1);
                                row.Children.Add(ck);
                            }
                            var btn = new Border
                            {
                                CornerRadius = new CornerRadius(6),
                                Background = active ? p.CardHoverBrush : Brushes.Transparent,
                                Cursor = Cursors.Hand,
                                Child = row
                            };
                            var chId = ch.Id;
                            var modelId = m;
                            btn.MouseLeftButtonUp += (_, e) =>
                            {
                                e.Handled = true;
                                popup.IsOpen = false;
                                _ = session.SaveRoutesAsync(chId, modelId, settings.AgentChannelId, settings.AgentModelId);
                            };
                            if (!active)
                            {
                                btn.MouseEnter += (_, _) => btn.Background = p.S1Brush;
                                btn.MouseLeave += (_, _) => btn.Background = Brushes.Transparent;
                            }
                            listHost.Children.Add(btn);
                        }
                    }
                });
            }
            catch (Exception ex)
            {
                Dispatcher.Invoke(() =>
                {
                    listHost.Children.Clear();
                    listHost.Children.Add(Ui.Label($"加载失败：{ex.Message}", 11.5, FontWeights.Normal, p.StatusDangerBrush, trim: false));
                });
            }
        });
    }

    private void ShowTaskTrayPopup(UIElement anchor, BotSession session)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 310 };
        var openTasks = session.TaskList.Where(t => t.IsOpen).OrderBy(t => t.Prio).ToList();

        if (openTasks.Count == 0)
        {
            // 明确的空态提示，杜绝细缝空框
            var empty = new StackPanel { Margin = new Thickness(12, 18, 12, 18), HorizontalAlignment = HorizontalAlignment.Center };
            empty.Children.Add(VectorIcons.Create(VectorIcons.TasksList, 22, p.Fg4Brush));
            empty.Children.Add(new Border { Height = 8 });
            var t1 = Ui.Label("暂无后台任务", 13, FontWeights.SemiBold, p.Fg2Brush, trim: false);
            t1.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(t1);
            empty.Children.Add(new Border { Height = 3 });
            var t2 = Ui.Label("派发复杂工作后，任务进度会显示在这里", 11, FontWeights.Normal, p.Fg4Brush, trim: false);
            t2.HorizontalAlignment = HorizontalAlignment.Center;
            empty.Children.Add(t2);
            root.Children.Add(empty);
        }
        else
        {
            root.Children.Add(Ui.Label($"进行中与排队任务（{openTasks.Count}）", 12, FontWeights.SemiBold, p.Fg2Brush));
            root.Children.Add(new Border { Height = 6 });
            foreach (var t in openTasks)
            {
                var card = new Border
                {
                    Background = p.S1Brush,
                    BorderBrush = p.LineBrush,
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(8),
                    Padding = new Thickness(9, 7, 9, 7),
                    Margin = new Thickness(0, 3, 0, 3)
                };
                var st = new StackPanel();
                st.Children.Add(Ui.Label(t.Title, 12, FontWeights.SemiBold, p.FgBrush));
                st.Children.Add(Ui.Label(t.Status == BotTaskStatus.Running ? Fmt.NowDoing(t) : t.Status.ToString(), 11, FontWeights.Normal, p.Fg3Brush));
                st.Children.Add(new Border { Height = 5 });
                var btns = new StackPanel { Orientation = Orientation.Horizontal };
                if (t.Status == BotTaskStatus.Running)
                    btns.Children.Add(Ui.PillButton("暂停", PillButtonKind.Secondary, () => _ = session.TaskActionAsync(t.Id, "pause"), compact: true));
                else if (t.Status == BotTaskStatus.Paused)
                    btns.Children.Add(Ui.PillButton("继续", PillButtonKind.Primary, () => _ = session.TaskActionAsync(t.Id, "resume"), compact: true));
                btns.Children.Add(new Border { Width = 5 });
                btns.Children.Add(Ui.PillButton("停止", PillButtonKind.Ghost, () => _ = session.TaskActionAsync(t.Id, "cancel"), compact: true));
                st.Children.Add(btns);
                card.Child = st;
                root.Children.Add(card);
            }
        }

        var popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }

    // MARK: - 时间线渲染

    private void RebuildTimeline(BotSession? session)
    {
        _timeline.Children.Clear();
        if (session is null)
        {
            var hint = Ui.Label("在左侧选择一个 Bot 开始对话", 13, FontWeights.Normal, ThemeManager.Current.Fg4Brush);
            hint.HorizontalAlignment = HorizontalAlignment.Center;
            hint.Margin = new Thickness(0, 120, 0, 0);
            _timeline.Children.Add(hint);
            return;
        }

        var (items, msgs, tasks, approvals) = session.Snapshot();
        var regenId = session.RegenerateId;

        // 空对话：保持极简留白（不渲染旧版 4 张提示卡）
        if (items.Count == 0 && !session.Busy && string.IsNullOrEmpty(session.Streaming))
            return;

        foreach (var it in items)
        {
            switch (it.Kind)
            {
                case TimelineItemKind.Msg when msgs.TryGetValue(it.Id, out var m):
                    _timeline.Children.Add(BuildMessageRow(session, m, isRegenerable: m.Id == regenId));
                    break;
                case TimelineItemKind.Task when tasks.TryGetValue(it.Id, out var t):
                    _timeline.Children.Add(BuildTaskCard(session, t));
                    break;
                case TimelineItemKind.Approval when approvals.TryGetValue(it.Id, out var a):
                    _timeline.Children.Add(BuildApprovalCard(session, a));
                    break;
            }
        }

        // 流式回复中的实时气泡
        if (session.Busy || !string.IsNullOrEmpty(session.Streaming) || !string.IsNullOrEmpty(session.Thinking))
        {
            _timeline.Children.Add(BuildStreamingTurn(session));
        }
    }

    private UIElement BuildMessageRow(BotSession session, Msg m, bool isRegenerable)
    {
        var p = ThemeManager.Current;
        if (m.Role == "user")
        {
            var bubbleContent = new StackPanel();
            if (!string.IsNullOrEmpty(m.Text))
                bubbleContent.Children.Add(MarkdownRenderer.Render(m.Text, isUserBubble: true));
            foreach (var f in m.Files)
            {
                bubbleContent.Children.Add(Ui.Label($"📎 {f.Name} ({Fmt.Size(f.Size)})", 11.5, FontWeights.Normal, p.UserTextBrush));
            }
            return new Border
            {
                Background = p.UserBubbleBrush,
                CornerRadius = new CornerRadius(14, 14, 4, 14),
                Padding = new Thickness(13, 9, 13, 9),
                MaxWidth = 560,
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(60, 6, 0, 6),
                Child = bubbleContent
            };
        }

        // Assistant 行
        var row = new Grid { Margin = new Thickness(0, 8, 40, 8) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var av = AvatarWidgets.BotAvatar(session.Profile, 26);
        av.VerticalAlignment = VerticalAlignment.Top;
        av.Margin = new Thickness(0, 2, 0, 0);
        Grid.SetColumn(av, 0);
        row.Children.Add(av);

        var body = new StackPanel();

        // 思考折叠块
        if (!string.IsNullOrWhiteSpace(m.Thinking))
        {
            bool open = _expandedThinking.Contains(m.Id);
            var hdrText = m.ThinkingMs is > 0 ? $"已思考 {Fmt.Dur(m.ThinkingMs.Value)}" : "思考过程";
            var toggle = Ui.AppleFilterChip(open ? $"▾ {hdrText}" : $"▸ {hdrText}", open, () =>
            {
                if (!_expandedThinking.Add(m.Id)) _expandedThinking.Remove(m.Id);
                RebuildTimeline(session);
            }, compact: true);
            toggle.HorizontalAlignment = HorizontalAlignment.Left;
            toggle.Margin = new Thickness(0, 0, 0, 4);
            body.Children.Add(toggle);
            if (open)
            {
                body.Children.Add(new Border
                {
                    Background = p.S1Brush,
                    BorderBrush = p.LineBrush,
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(8),
                    Padding = new Thickness(10, 8, 10, 8),
                    Margin = new Thickness(0, 0, 0, 6),
                    Child = Ui.Label(m.Thinking!, 12, FontWeights.Normal, p.Fg3Brush, trim: false)
                });
            }
        }

        // 工具标签
        if (m.Tools.Count > 0)
        {
            var tWrap = new WrapPanel { Margin = new Thickness(0, 0, 0, 4) };
            foreach (var tl in m.Tools)
            {
                tWrap.Children.Add(new Border
                {
                    Background = p.S1Brush,
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(6, 2, 6, 2),
                    Margin = new Thickness(0, 0, 4, 3),
                    Child = Ui.Label(tl, 10.5, FontWeights.Normal, p.Fg3Brush, trim: false)
                });
            }
            body.Children.Add(tWrap);
        }

        if (!string.IsNullOrEmpty(m.Text))
            body.Children.Add(MarkdownRenderer.Render(m.Text));

        // 选项卡片
        if (m.Card is { } card)
            body.Children.Add(BuildOptionCard(session, card));

        // 密钥请求卡片
        if (m.Secret is { } sec)
            body.Children.Add(BuildSecretCard(session, sec));

        // 底部元信息与操作
        var meta = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 0) };
        if (m.Created > 0)
            meta.Children.Add(Ui.Label(Fmt.LocalTime(m.Created), 10.5, FontWeights.Normal, p.Fg4Brush, trim: false));
        if (!string.IsNullOrEmpty(m.Text))
        {
            meta.Children.Add(new Border { Width = 8 });
            meta.Children.Add(Ui.PillButton("复制", PillButtonKind.Ghost, () => { try { Clipboard.SetText(m.Text); } catch { } }, compact: true));
        }
        if (isRegenerable)
        {
            meta.Children.Add(new Border { Width = 4 });
            meta.Children.Add(Ui.PillButton("重新生成", PillButtonKind.Ghost, () => _ = session.RegenerateAsync(), compact: true));
        }
        body.Children.Add(meta);

        Grid.SetColumn(body, 2);
        row.Children.Add(body);
        return row;
    }

    private UIElement BuildStreamingTurn(BotSession session)
    {
        var p = ThemeManager.Current;
        var row = new Grid { Margin = new Thickness(0, 8, 40, 8) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var av = AvatarWidgets.BotAvatar(session.Profile, 26);
        av.VerticalAlignment = VerticalAlignment.Top;
        Grid.SetColumn(av, 0);
        row.Children.Add(av);

        var body = new StackPanel();
        if (!string.IsNullOrEmpty(session.Thinking))
        {
            body.Children.Add(new Border
            {
                Background = p.S1Brush,
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(10, 7, 10, 7),
                Margin = new Thickness(0, 0, 0, 6),
                Child = Ui.Label("思考中：" + (session.Thinking.Length > 260 ? session.Thinking[^260..] : session.Thinking),
                    11.5, FontWeights.Normal, p.Fg3Brush, trim: false)
            });
        }
        if (!string.IsNullOrEmpty(session.ToolLabel))
        {
            body.Children.Add(Ui.Label(Fmt.LiveToolLabel(session.ToolLabel), 11.5, FontWeights.Medium, p.StatusBusyBrush, trim: false));
        }
        if (!string.IsNullOrEmpty(session.Streaming))
        {
            body.Children.Add(MarkdownRenderer.Render(session.Streaming));
        }
        else if (string.IsNullOrEmpty(session.ToolLabel) && string.IsNullOrEmpty(session.Thinking))
        {
            body.Children.Add(Ui.Label("正在回复…", 12.5, FontWeights.Normal, p.Fg4Brush, trim: false));
        }

        Grid.SetColumn(body, 2);
        row.Children.Add(body);
        return row;
    }

    private UIElement BuildTaskCard(BotSession session, BotTask t)
    {
        var p = ThemeManager.Current;
        bool open = _expandedTasks.Contains(t.Id);
        var statusBrush = t.Status switch
        {
            BotTaskStatus.Running => p.StatusBusyBrush,
            BotTaskStatus.Completed => p.StatusOnlineBrush,
            BotTaskStatus.Failed => p.StatusDangerBrush,
            BotTaskStatus.Paused => p.StatusWarnBrush,
            _ => p.Fg3Brush
        };

        var stack = new StackPanel();
        var hdr = new Grid { Cursor = Cursors.Hand, Background = Brushes.Transparent };
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        hdr.Children.Add(new Ellipse { Width = 8, Height = 8, Fill = statusBrush, VerticalAlignment = VerticalAlignment.Center });

        var titleCol = new StackPanel();
        titleCol.Children.Add(Ui.Label(t.Title, 12.5, FontWeights.SemiBold, p.FgBrush));
        var sub = t.Status == BotTaskStatus.Running ? Fmt.NowDoing(t) :
                  !string.IsNullOrEmpty(t.Summary) ? t.Summary! :
                  !string.IsNullOrEmpty(t.Error) ? t.Error! :
                  $"{t.Status} · {t.Steps.Count} 步";
        titleCol.Children.Add(Ui.Label(sub, 11.5, FontWeights.Normal, p.Fg3Brush));
        Grid.SetColumn(titleCol, 2);
        hdr.Children.Add(titleCol);

        var rightMeta = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (t.Elapsed(Stamp.Now) > 0)
            rightMeta.Children.Add(Ui.Label(Fmt.Clock(t.Elapsed(Stamp.Now)), 11, FontWeights.Normal, p.Fg4Brush, trim: false));
        rightMeta.Children.Add(new Border { Width = 6 });
        rightMeta.Children.Add(VectorIcons.Create(open ? VectorIcons.ChevronDown : VectorIcons.ChevronRight, 11, p.Fg4Brush));
        Grid.SetColumn(rightMeta, 3);
        hdr.Children.Add(rightMeta);

        hdr.MouseLeftButtonUp += (_, e) =>
        {
            e.Handled = true;
            if (!_expandedTasks.Add(t.Id)) _expandedTasks.Remove(t.Id);
            RebuildTimeline(session);
        };
        stack.Children.Add(hdr);

        if (open)
        {
            stack.Children.Add(new Border { Height = 8 });
            stack.Children.Add(Ui.DividerH(p));
            stack.Children.Add(new Border { Height = 6 });
            foreach (var step in t.Steps.TakeLast(12))
            {
                var stepRow = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 2, 0, 2) };
                stepRow.Children.Add(Ui.Label(step.Done ? (step.Error ? "✗" : "✓") : "●", 11, FontWeights.SemiBold,
                    step.Error ? p.StatusDangerBrush : step.Done ? p.StatusOnlineBrush : p.StatusBusyBrush, trim: false));
                stepRow.Children.Add(new Border { Width = 6 });
                stepRow.Children.Add(Ui.Label(Fmt.StepText(step), 11.5, FontWeights.Normal, p.Fg2Brush));
                stack.Children.Add(stepRow);
            }
            if (t.IsOpen)
            {
                var actions = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
                if (t.Status == BotTaskStatus.Running)
                    actions.Children.Add(Ui.PillButton("暂停", PillButtonKind.Secondary, () => _ = session.TaskActionAsync(t.Id, "pause"), compact: true));
                else if (t.Status == BotTaskStatus.Paused)
                    actions.Children.Add(Ui.PillButton("继续", PillButtonKind.Primary, () => _ = session.TaskActionAsync(t.Id, "resume"), compact: true));
                actions.Children.Add(new Border { Width = 6 });
                actions.Children.Add(Ui.PillButton("停止", PillButtonKind.Danger, () => _ = session.TaskActionAsync(t.Id, "cancel"), compact: true));
                stack.Children.Add(actions);
            }
        }

        return new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 9, 12, 9),
            Margin = new Thickness(36, 5, 40, 5),
            Child = stack
        };
    }

    private UIElement BuildApprovalCard(BotSession session, Approval a)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel();
        var (verb, target) = Fmt.Describe(a.ToolName, a.Args);
        st.Children.Add(Ui.Label($"需要确认：{verb} {target}", 12.5, FontWeights.SemiBold, a.Status == "pending" ? p.StatusWarnBrush : p.Fg2Brush));
        if (!string.IsNullOrEmpty(a.Reason))
            st.Children.Add(Ui.Label(a.Reason, 11.5, FontWeights.Normal, p.Fg3Brush, trim: false));

        st.Children.Add(new Border { Height = 8 });
        if (a.Status == "pending")
        {
            var btns = new StackPanel { Orientation = Orientation.Horizontal };
            btns.Children.Add(Ui.PillButton("允许一次", PillButtonKind.Primary, () => _ = session.DecideAsync(a.Id, "allow"), compact: true));
            btns.Children.Add(new Border { Width = 6 });
            btns.Children.Add(Ui.PillButton("本次会话放行", PillButtonKind.Secondary, () => _ = session.DecideAsync(a.Id, "allow_session"), compact: true));
            btns.Children.Add(new Border { Width = 6 });
            btns.Children.Add(Ui.PillButton("拒绝", PillButtonKind.Danger, () => _ = session.DecideAsync(a.Id, "deny"), compact: true));
            st.Children.Add(btns);
        }
        else
        {
            st.Children.Add(Ui.Label(a.Status == "allow" ? "已允许" : a.Status == "deny" ? "已拒绝" : a.Status, 11, FontWeights.Medium, p.Fg4Brush));
        }

        return new Border
        {
            Background = p.S1Brush,
            BorderBrush = a.Status == "pending" ? p.StatusWarnBrush : p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 10, 12, 10),
            Margin = new Thickness(36, 5, 40, 5),
            Child = st
        };
    }

    private UIElement BuildOptionCard(BotSession session, Card card)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel();
        st.Children.Add(Ui.Label(card.Question, 12.5, FontWeights.SemiBold, p.FgBrush, trim: false));
        st.Children.Add(new Border { Height = 6 });
        if (card.Status == "pending")
        {
            var wrap = new WrapPanel();
            foreach (var opt in card.Options)
            {
                var captured = opt;
                var b = Ui.PillButton(opt, PillButtonKind.Secondary, () => _ = session.AnswerCardAsync(card.Id, captured), compact: true);
                b.Margin = new Thickness(0, 0, 6, 6);
                wrap.Children.Add(b);
            }
            st.Children.Add(wrap);
        }
        else
        {
            st.Children.Add(Ui.Label($"已选择：{card.Answer ?? card.Status}", 11.5, FontWeights.Normal, p.Fg3Brush));
        }
        return new Border
        {
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 9, 12, 9),
            Margin = new Thickness(0, 6, 0, 4),
            Child = st
        };
    }

    private UIElement BuildSecretCard(BotSession session, SecretRequest req)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel();
        st.Children.Add(Ui.Label($"请求密钥：{req.Name}", 12.5, FontWeights.SemiBold, p.FgBrush));
        if (!string.IsNullOrEmpty(req.Description))
            st.Children.Add(Ui.Label(req.Description, 11.5, FontWeights.Normal, p.Fg3Brush, trim: false));
        st.Children.Add(new Border { Height = 6 });
        if (req.Status == "pending")
        {
            var pb = new PasswordBox { Height = 28, Margin = new Thickness(0, 0, 0, 6) };
            st.Children.Add(pb);
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            row.Children.Add(Ui.PillButton("安全保存", PillButtonKind.Primary, () => _ = session.SaveSecretAsync(req.Id, pb.Password), compact: true));
            row.Children.Add(new Border { Width = 6 });
            row.Children.Add(Ui.PillButton("取消", PillButtonKind.Ghost, () => _ = session.CancelSecretAsync(req.Id), compact: true));
            st.Children.Add(row);
        }
        else
        {
            st.Children.Add(Ui.Label(req.Status == "saved" ? "已安全保存到服务器密钥库" : "已取消", 11.5, FontWeights.Normal, p.Fg3Brush));
        }
        return new Border
        {
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 9, 12, 9),
            Margin = new Thickness(0, 6, 0, 4),
            Child = st
        };
    }

    // MARK: - 底部输入框

    private StackPanel? _attachmentsBar;
    private Border? _sendButtonHost;

    private void RebuildComposer(BotSession? session)
    {
        var p = ThemeManager.Current;
        _composerHost.Padding = new Thickness(18, 8, 18, 14);
        if (session is null)
        {
            _composerHost.Child = null;
            _inputBox = null;
            return;
        }

        var outer = new StackPanel();
        _attachmentsBar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 6) };
        RebuildAttachmentChips(session);
        outer.Children.Add(_attachmentsBar);

        var boxGrid = new Grid { Margin = new Thickness(8, 6, 8, 6) };
        boxGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        boxGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        boxGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var attachBtn = Ui.IconButton(VectorIcons.Paperclip, () => PickAndUploadFiles(session), "添加附件");
        attachBtn.VerticalAlignment = VerticalAlignment.Bottom;
        Grid.SetColumn(attachBtn, 0);
        boxGrid.Children.Add(attachBtn);

        _inputBox = new TextBox
        {
            Text = session.Draft,
            FontFamily = ThemeManager.UiFont,
            FontSize = 13.5,
            Foreground = p.FgBrush,
            CaretBrush = p.FgBrush,
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            MinHeight = 30,
            MaxHeight = 140,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Padding = new Thickness(8, 5, 8, 5)
        };
        _inputBox.TextChanged += (_, _) => session.Draft = _inputBox.Text;
        _inputBox.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter && (Keyboard.Modifiers & ModifierKeys.Shift) == 0)
            {
                e.Handled = true;
                SubmitMessage(session);
            }
        };
        Grid.SetColumn(_inputBox, 1);
        boxGrid.Children.Add(_inputBox);

        _sendButtonHost = new Border { VerticalAlignment = VerticalAlignment.Bottom };
        Grid.SetColumn(_sendButtonHost, 2);
        boxGrid.Children.Add(_sendButtonHost);
        UpdateComposerActionState(session);

        outer.Children.Add(new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(14),
            Child = boxGrid
        });

        _composerHost.Child = outer;
    }

    private void UpdateComposerActionState(BotSession? session)
    {
        if (_sendButtonHost is null || session is null) return;
        RebuildAttachmentChips(session);
        _sendButtonHost.Child = session.Busy
            ? Ui.IconButton(VectorIcons.StopSquare, () => _ = session.StopReplyAsync(), "停止回复", size: 30, iconSize: 13)
            : Ui.PillButton("发送", PillButtonKind.Primary, () => SubmitMessage(session), compact: true, icon: VectorIcons.Send);
    }

    private void RebuildAttachmentChips(BotSession session)
    {
        if (_attachmentsBar is null) return;
        _attachmentsBar.Children.Clear();
        var p = ThemeManager.Current;
        foreach (var up in session.Uploads.ToList())
        {
            var status = up.Error is not null ? "失败" : up.Uploaded is not null ? Fmt.Size(up.Size) : "上传中…";
            var chip = Ui.AppleFilterChip($"{up.Name} · {status} ×", false, () =>
            {
                session.Uploads.Remove(up);
                RebuildAttachmentChips(session);
            }, compact: true);
            chip.Margin = new Thickness(0, 0, 6, 0);
            _attachmentsBar.Children.Add(chip);
        }
    }

    private void SubmitMessage(BotSession session)
    {
        var text = (_inputBox?.Text ?? session.Draft).Trim();
        var readyFiles = session.Uploads.Where(u => u.Uploaded is not null).Select(u => u.Uploaded!).ToList();
        if (string.IsNullOrEmpty(text) && readyFiles.Count == 0) return;

        session.Draft = "";
        if (_inputBox is not null) _inputBox.Text = "";
        session.Uploads.Clear();
        RebuildAttachmentChips(session);

        _ = Task.Run(async () =>
        {
            try { await session.SendAsync(text, readyFiles); }
            catch { }
        });
    }

    private void PickAndUploadFiles(BotSession session)
    {
        var dlg = new OpenFileDialog { Multiselect = true, Title = "选择要发送的文件" };
        if (dlg.ShowDialog() != true) return;
        UploadLocalFiles(session, dlg.FileNames);
    }

    private void OnFilesDropped(object sender, DragEventArgs e)
    {
        var session = _model.ActiveBotSession;
        if (session is null || !e.Data.GetDataPresent(DataFormats.FileDrop)) return;
        if (e.Data.GetData(DataFormats.FileDrop) is string[] files && files.Length > 0)
            UploadLocalFiles(session, files);
    }

    private void UploadLocalFiles(BotSession session, string[] files)
    {
        foreach (var path in files)
        {
            if (!File.Exists(path)) continue;
            var fi = new FileInfo(path);
            var pending = new PendingUpload { Name = fi.Name, Size = fi.Length };
            session.Uploads.Add(pending);
            RebuildAttachmentChips(session);

            _ = Task.Run(async () =>
            {
                try { pending.Uploaded = await session.UploadFileAsync(path); }
                catch (Exception ex) { pending.Error = ex.Message; }
                Dispatcher.Invoke(() => RebuildAttachmentChips(session));
            });
        }
    }
}
