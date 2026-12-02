using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// Coding 编程工作台视图（同步重构后 macOS / iOS）：
/// - 44px 顶栏：毛玻璃 Agent+项目/标题胶囊、模式与模型胶囊菜单、Token 用量徽章、停止按钮
/// - 空会话背景：居中克制的官方 Agent Logo 水印（移除冗余欢迎卡片）
/// - 对话流：无气泡极简用户提示块、Markdown 回复、思考过程折叠、实时/历史工具调用卡片、内联权限确认卡
/// - 底部输入框：支持忙碌态排队 Follow-up / Steer 队列展示与取消
/// </summary>
public sealed class CodingWorkspaceView : Border
{
    private readonly AppModel _model;
    private readonly Func<UIElement?> _leadingChromeProvider;
    private readonly Func<UIElement?> _trailingChromeProvider;

    private readonly Grid _root = new();
    private readonly Border _topBar = new();
    private readonly Grid _centerHost = new();
    private readonly ScrollViewer _scroller;
    private readonly StackPanel _stream = new() { Margin = new Thickness(24, 14, 24, 14) };
    private readonly Border _emptyBackdrop = new() { IsHitTestVisible = false };
    private readonly Border _composerHost = new();

    private TextBox? _inputBox;
    private string? _lastSessionId;

    public CodingWorkspaceView(
        AppModel model,
        Func<UIElement?> leadingChromeProvider,
        Func<UIElement?> trailingChromeProvider)
    {
        _model = model;
        _leadingChromeProvider = leadingChromeProvider;
        _trailingChromeProvider = trailingChromeProvider;

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        Grid.SetRow(_topBar, 0);
        _scroller = Ui.MakeScrollViewer(_stream);
        _centerHost.Children.Add(_emptyBackdrop);
        _centerHost.Children.Add(_scroller);
        Grid.SetRow(_centerHost, 1);
        Grid.SetRow(_composerHost, 2);

        _root.Children.Add(_topBar);
        _root.Children.Add(_centerHost);
        _root.Children.Add(_composerHost);

        Child = _root;
        Refresh();
    }

    public void Refresh()
    {
        var p = ThemeManager.Current;
        Background = p.BgBrush;
        var chat = _model.ActiveCodingSession;
        bool switched = _lastSessionId != chat?.SessionId;
        _lastSessionId = chat?.SessionId;

        RebuildTopBar(chat);
        RebuildStream(chat);
        if (switched || _inputBox is null) RebuildComposer(chat);
        else UpdateQueueAndSendBar(chat);

        if (switched) Dispatcher.BeginInvoke(() => _scroller.ScrollToEnd());
    }

    private void RebuildTopBar(AgyChatSession? chat)
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(12, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (_leadingChromeProvider() is { } lead)
        {
            left.Children.Add(lead);
            left.Children.Add(new Border { Width = 8 });
        }

        var activeSrv = _model.ActiveServer;
        var agyStore = activeSrv is not null ? _model.Agy(activeSrv) : null;
        var agentId = !string.IsNullOrEmpty(chat?.Agent) ? chat!.Agent : (agyStore?.ActiveAgentId ?? "agy");

        // 透明毛玻璃标题气泡（同步 iOS / macOS）
        var capRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        capRow.Children.Add(AvatarWidgets.AgentIcon(agentId, 20));
        capRow.Children.Add(new Border { Width = 7 });
        var titleText = chat is not null
            ? (string.IsNullOrEmpty(chat.Title) ? "新对话" : chat.Title)
            : CodingAgentMeta.DisplayName(agentId);
        capRow.Children.Add(Ui.Label(titleText, 12.5, FontWeights.SemiBold, p.FgBrush, trim: false));
        if (chat is not null && !string.IsNullOrEmpty(chat.Cwd))
        {
            capRow.Children.Add(new Border { Width = 6 });
            capRow.Children.Add(Ui.Label(Fmt.Base(chat.Cwd), 11, FontWeights.Normal, p.Fg4Brush, trim: false));
        }
        left.Children.Add(Ui.FrostedCapsule(capRow));
        Grid.SetColumn(left, 0);
        grid.Children.Add(left);

        var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (chat is not null)
        {
            // 模式胶囊
            Border? modePill = null;
            modePill = Ui.AppleFilterChip($"模式：{chat.Mode}", false, () =>
            {
                if (modePill is not null) ShowModePopup(modePill, chat);
            });
            right.Children.Add(modePill);
            right.Children.Add(new Border { Width = 5 });

            // 模型胶囊
            var modelDisp = string.IsNullOrEmpty(chat.Model) ? "默认模型" : chat.Model;
            Border? modelPill = null;
            modelPill = Ui.AppleFilterChip(modelDisp, false, () =>
            {
                if (modelPill is not null) ShowModelPopup(modelPill, chat);
            });
            right.Children.Add(modelPill);
            right.Children.Add(new Border { Width = 6 });

            if (chat.UsedTokens > 0)
            {
                var tok = chat.MaxTokens > 0
                    ? $"{chat.UsedTokens / 1000.0:0.0}k / {chat.MaxTokens / 1000.0:0}k"
                    : $"{chat.UsedTokens / 1000.0:0.0}k";
                right.Children.Add(Ui.Label(tok, 10.5, FontWeights.Normal, p.Fg4Brush, trim: false));
                right.Children.Add(new Border { Width = 6 });
            }

            if (chat.Busy)
            {
                right.Children.Add(Ui.PillButton("停止", PillButtonKind.Danger, () => _ = chat.StopPromptAsync(), compact: true, icon: VectorIcons.StopSquare));
                right.Children.Add(new Border { Width = 6 });
            }
        }

        if (_trailingChromeProvider() is { } trail) right.Children.Add(trail);
        Grid.SetColumn(right, 2);
        grid.Children.Add(right);

        _topBar.BorderBrush = p.LineBrush;
        _topBar.BorderThickness = new Thickness(0, 0, 0, 1);
        _topBar.Child = grid;
    }

    private void ShowModePopup(UIElement anchor, AgyChatSession chat)
    {
        var p = ThemeManager.Current;
        var list = chat.Modes.Count > 0 ? chat.Modes : _model.Agy(chat.Server).Status?.Modes ?? new();
        var root = new StackPanel { Width = 220 };
        Popup? popup = null;
        root.Children.Add(Ui.Label("切换执行模式", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        root.Children.Add(new Border { Height = 6 });
        foreach (var m in list)
        {
            bool active = m.Id == chat.Mode;
            var st = new StackPanel { Margin = new Thickness(7, 5, 7, 5) };
            st.Children.Add(Ui.Label(string.IsNullOrEmpty(m.Name) ? m.Id : m.Name, 12, active ? FontWeights.SemiBold : FontWeights.Normal, p.FgBrush));
            if (!string.IsNullOrEmpty(m.Description))
                st.Children.Add(Ui.Label(m.Description, 10.5, FontWeights.Normal, p.Fg4Brush, trim: false));
            var btn = new Border { CornerRadius = new CornerRadius(7), Background = active ? p.CardHoverBrush : Brushes.Transparent, Cursor = Cursors.Hand, Child = st };
            var mid = m.Id;
            btn.MouseLeftButtonUp += (_, e) => { e.Handled = true; popup?.SetCurrentValue(Popup.IsOpenProperty, false); _ = chat.SetConfigAsync(mode: mid); };
            root.Children.Add(btn);
        }
        popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }

    private void ShowModelPopup(UIElement anchor, AgyChatSession chat)
    {
        var p = ThemeManager.Current;
        var list = chat.Models.Count > 0 ? chat.Models : _model.Agy(chat.Server).Status?.Models ?? new();
        var root = new StackPanel { Width = 240 };
        Popup? popup = null;
        root.Children.Add(Ui.Label("切换 Coding 模型", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        root.Children.Add(new Border { Height = 6 });
        if (list.Count == 0)
        {
            root.Children.Add(Ui.Label("当前 CLI 由官方账号自动管理模型", 11.5, FontWeights.Normal, p.Fg4Brush, trim: false));
        }
        else
        {
            foreach (var m in list)
            {
                bool active = m.Id == chat.Model;
                var btn = new Border
                {
                    CornerRadius = new CornerRadius(7),
                    Background = active ? p.CardHoverBrush : Brushes.Transparent,
                    Padding = new Thickness(8, 5, 8, 5),
                    Cursor = Cursors.Hand,
                    Child = Ui.Label(string.IsNullOrEmpty(m.Name) ? m.Id : m.Name, 12, active ? FontWeights.SemiBold : FontWeights.Normal, p.FgBrush)
                };
                var mid = m.Id;
                btn.MouseLeftButtonUp += (_, e) => { e.Handled = true; popup?.SetCurrentValue(Popup.IsOpenProperty, false); _ = chat.SetConfigAsync(model: mid); };
                root.Children.Add(btn);
            }
        }
        popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }

    // MARK: - 主内容区

    private void RebuildStream(AgyChatSession? chat)
    {
        _stream.Children.Clear();
        var activeSrv = _model.ActiveServer;
        var agyStore = activeSrv is not null ? _model.Agy(activeSrv) : null;
        var agentId = !string.IsNullOrEmpty(chat?.Agent) ? chat!.Agent : (agyStore?.ActiveAgentId ?? "agy");

        bool isEmpty = chat is null || (chat.Messages.Count == 0 && !chat.Busy && string.IsNullOrEmpty(chat.Streaming) && chat.LiveTools.Count == 0);
        if (isEmpty)
        {
            // 居中克制的官方 Agent Logo（对齐 iOS / macOS 重构版）
            var logo = AvatarWidgets.AgentIcon(agentId, 60);
            logo.Opacity = 0.24;
            logo.HorizontalAlignment = HorizontalAlignment.Center;
            logo.VerticalAlignment = VerticalAlignment.Center;
            _emptyBackdrop.Child = logo;
            _emptyBackdrop.Visibility = Visibility.Visible;
            return;
        }
        _emptyBackdrop.Visibility = Visibility.Collapsed;

        foreach (var msg in chat!.Messages)
        {
            if (msg.Role == "user")
            {
                _stream.Children.Add(BuildUserPromptBlock(msg.Text));
            }
            else
            {
                _stream.Children.Add(BuildAssistantBlock(msg.Text, msg.Thinking, msg.ThinkingMs, msg.Tools, msg.Error));
            }
        }

        // 内联待确认权限
        foreach (var perm in chat.PendingPermissions)
        {
            _stream.Children.Add(BuildPermissionCard(chat, perm));
        }

        // 流式输出中
        if (chat.Busy || !string.IsNullOrEmpty(chat.Streaming) || !string.IsNullOrEmpty(chat.Thinking) || chat.LiveTools.Count > 0)
        {
            _stream.Children.Add(BuildAssistantBlock(
                string.IsNullOrEmpty(chat.Streaming) && chat.LiveTools.Count == 0 && string.IsNullOrEmpty(chat.Thinking) ? "正在执行…" : chat.Streaming,
                chat.Thinking,
                chat.ThinkStart > 0 && chat.ThinkEnd > chat.ThinkStart ? chat.ThinkEnd - chat.ThinkStart : null,
                chat.LiveTools,
                null));
        }
    }

    private UIElement BuildUserPromptBlock(string text)
    {
        var p = ThemeManager.Current;
        return new Border
        {
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(13, 9, 13, 9),
            Margin = new Thickness(0, 8, 0, 8),
            Child = Ui.Label(text, 13.5, FontWeights.Medium, p.FgBrush, trim: false)
        };
    }

    private UIElement BuildAssistantBlock(string text, string? thinking, double? thinkingMs, List<AgyToolCall> tools, string? error)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel { Margin = new Thickness(0, 4, 0, 10) };

        if (!string.IsNullOrWhiteSpace(thinking))
        {
            var dur = thinkingMs is > 0 ? $" · {Fmt.Dur(thinkingMs.Value)}" : "";
            st.Children.Add(new Border
            {
                Background = p.S1Brush,
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(10, 6, 10, 6),
                Margin = new Thickness(0, 0, 0, 6),
                Child = Ui.Label($"思考{dur}：{(thinking.Length > 240 ? thinking[^240..] : thinking)}", 11.5, FontWeights.Normal, p.Fg3Brush, trim: false)
            });
        }

        foreach (var tc in tools)
        {
            var isDone = tc.Status is "completed" or "done" or "success";
            var isErr = tc.Status is "failed" or "error";
            var iconColor = isErr ? p.StatusDangerBrush : isDone ? p.StatusOnlineBrush : p.StatusBusyBrush;
            var tcRow = new StackPanel { Orientation = Orientation.Horizontal };
            tcRow.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = iconColor, Margin = new Thickness(0, 0, 7, 0) });
            tcRow.Children.Add(Ui.Label(string.IsNullOrEmpty(tc.Title) ? tc.Name : tc.Title, 12, FontWeights.Medium, p.Fg2Brush));
            if (!string.IsNullOrEmpty(tc.Detail))
            {
                tcRow.Children.Add(new Border { Width = 8 });
                tcRow.Children.Add(Ui.Label(tc.Detail, 11, FontWeights.Normal, p.Fg4Brush));
            }
            st.Children.Add(new Border
            {
                Background = p.CardBrush,
                BorderBrush = p.LineBrush,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(7),
                Padding = new Thickness(9, 5, 9, 5),
                Margin = new Thickness(0, 2, 0, 3),
                Child = tcRow
            });
        }

        if (!string.IsNullOrEmpty(text))
            st.Children.Add(MarkdownRenderer.Render(text));

        if (!string.IsNullOrEmpty(error))
            st.Children.Add(Ui.Label($"错误：{error}", 12, FontWeights.Medium, p.StatusDangerBrush, trim: false));

        return st;
    }

    private UIElement BuildPermissionCard(AgyChatSession chat, AgyPermission perm)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel();
        st.Children.Add(Ui.Label($"CLI 权限请求：{(string.IsNullOrEmpty(perm.Title) ? perm.ToolName : perm.Title)}", 12.5, FontWeights.SemiBold, p.StatusWarnBrush));
        if (!string.IsNullOrEmpty(perm.Detail))
            st.Children.Add(Ui.Label(perm.Detail, 11.5, FontWeights.Normal, p.Fg3Brush, trim: false));
        st.Children.Add(new Border { Height = 8 });
        var row = new WrapPanel();
        foreach (var opt in perm.Options)
        {
            var oid = opt.OptionId;
            var kind = opt.Kind.Contains("allow", StringComparison.OrdinalIgnoreCase) ? PillButtonKind.Primary : PillButtonKind.Secondary;
            var btn = Ui.PillButton(opt.Name, kind, () => _ = chat.DecideAsync(perm.Id, oid), compact: true);
            btn.Margin = new Thickness(0, 0, 6, 4);
            row.Children.Add(btn);
        }
        st.Children.Add(row);
        return new Border
        {
            Background = p.S1Brush,
            BorderBrush = p.StatusWarnBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 10, 12, 10),
            Margin = new Thickness(0, 6, 0, 8),
            Child = st
        };
    }

    // MARK: - 底部输入与队列

    private StackPanel? _queueHost;
    private Border? _actionHost;

    private void RebuildComposer(AgyChatSession? chat)
    {
        var p = ThemeManager.Current;
        _composerHost.Padding = new Thickness(18, 8, 18, 14);
        var outer = new StackPanel();

        _queueHost = new StackPanel();
        outer.Children.Add(_queueHost);

        var grid = new Grid { Margin = new Thickness(10, 6, 8, 6) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        _inputBox = new TextBox
        {
            Text = chat?.Draft ?? "",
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
            Padding = new Thickness(4, 5, 8, 5)
        };
        _inputBox.TextChanged += (_, _) => { if (chat is not null) chat.Draft = _inputBox.Text; };
        _inputBox.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter && (Keyboard.Modifiers & ModifierKeys.Shift) == 0)
            {
                e.Handled = true;
                SubmitPrompt();
            }
        };
        Grid.SetColumn(_inputBox, 0);
        grid.Children.Add(_inputBox);

        _actionHost = new Border { VerticalAlignment = VerticalAlignment.Bottom };
        Grid.SetColumn(_actionHost, 1);
        grid.Children.Add(_actionHost);
        UpdateQueueAndSendBar(chat);

        outer.Children.Add(new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(14),
            Child = grid
        });
        _composerHost.Child = outer;
    }

    private void UpdateQueueAndSendBar(AgyChatSession? chat)
    {
        if (_queueHost is not null)
        {
            _queueHost.Children.Clear();
            if (chat is not null && chat.Queue.Count > 0)
            {
                var p = ThemeManager.Current;
                foreach (var q in chat.Queue)
                {
                    var chip = Ui.AppleFilterChip($"排队({q.Behavior})：{q.Text}  ×", false, () => _ = chat.CancelQueuedAsync(q.Id), compact: true);
                    chip.Margin = new Thickness(0, 0, 0, 5);
                    chip.HorizontalAlignment = HorizontalAlignment.Left;
                    _queueHost.Children.Add(chip);
                }
            }
        }
        if (_actionHost is not null)
        {
            bool busy = chat?.Busy == true;
            _actionHost.Child = Ui.PillButton(busy ? "排队发送" : "发送", PillButtonKind.Primary, SubmitPrompt, compact: true, icon: VectorIcons.Send);
        }
    }

    private void SubmitPrompt()
    {
        var text = (_inputBox?.Text ?? "").Trim();
        if (string.IsNullOrEmpty(text)) return;

        var chat = _model.ActiveCodingSession;
        if (chat is not null)
        {
            chat.Draft = "";
            if (_inputBox is not null) _inputBox.Text = "";
            _ = chat.SendAsync(text, chat.Busy ? "follow_up" : null);
            return;
        }

        // 未选中会话时自动在默认项目新建会话并发送
        var srv = _model.ActiveServer;
        if (srv is null) return;
        var agy = _model.Agy(srv);
        if (_inputBox is not null) _inputBox.Text = "";
        _ = Task.Run(async () =>
        {
            try
            {
                var created = await agy.CreateSessionAsync();
                var newChat = _model.AgyChat(srv, created.ProjectId, created.Id, created.Title, created.Agent, created.AgentName);
                Dispatcher.Invoke(() => _model.SelectCodingSession(srv.Id, created));
                await newChat.SendAsync(text);
            }
            catch { }
        });
    }
}
