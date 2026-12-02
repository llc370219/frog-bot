using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// 添加/登录/编辑主机对话框（支持标准 HTTP/HTTPS、本机自动扫描与 `froge2ee://` 零配置端到端加密配对码）。
/// </summary>
public sealed class ServerDialog : Window
{
    public ServerDialog(AppModel model, ServerEntry? existing = null, Window? owner = null)
    {
        var p = ThemeManager.Current;
        Title = existing is null ? "添加主机" : $"管理主机 · {existing.Name}";
        Width = 440;
        Height = 420;
        WindowStartupLocation = owner is not null ? WindowStartupLocation.CenterOwner : WindowStartupLocation.CenterScreen;
        Owner = owner;
        Background = p.BgBrush;
        ResizeMode = ResizeMode.NoResize;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);

        var nameBox = Ui.MakeInput(existing?.Config.Name ?? "");
        var addrBox = Ui.MakeInput(existing?.Config.IsTunneled == true ? existing.Config.TunnelUri! : (existing?.Config.Url ?? "http://127.0.0.1:8080"));
        var userBox = Ui.MakeInput(existing?.Config.Username ?? "");
        var passBox = new PasswordBox
        {
            Height = 32,
            Background = p.S1Brush,
            Foreground = p.FgBrush,
            BorderBrush = p.LineStrongBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(6, 5, 6, 5)
        };
        var statusLbl = Ui.Label("", 11.5, FontWeights.Normal, p.StatusDangerBrush, trim: false);

        var root = new StackPanel { Margin = new Thickness(20) };
        root.Children.Add(Ui.Label(existing is null ? "连接 Frog 服务器或粘贴 E2EE 配对码" : "更新连接或重新登录", 14, FontWeights.SemiBold, p.FgBrush));
        root.Children.Add(new Border { Height = 4 });
        root.Children.Add(Ui.Label("支持 http(s):// 地址，或直接粘贴 froge2ee:// 零配置加密连接码", 11.5, FontWeights.Normal, p.Fg4Brush, trim: false));
        root.Children.Add(new Border { Height = 12 });

        root.Children.Add(Ui.Label("显示名称（可选）", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(nameBox);
        root.Children.Add(new Border { Height = 8 });

        root.Children.Add(Ui.Label("服务器地址 / froge2ee:// 配对码", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(addrBox);
        root.Children.Add(new Border { Height = 8 });

        root.Children.Add(Ui.Label("登录用户名（无密码保护可留空）", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(userBox);
        root.Children.Add(new Border { Height = 8 });

        root.Children.Add(Ui.Label("登录密码", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(passBox);
        root.Children.Add(new Border { Height = 8 });
        root.Children.Add(statusLbl);
        root.Children.Add(new Border { Height = 12 });

        var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        btns.Children.Add(Ui.PillButton("扫描本机", PillButtonKind.Secondary, () =>
        {
            statusLbl.Foreground = p.Fg3Brush;
            statusLbl.Text = "正在扫描 127.0.0.1:8080-8089…";
            _ = Task.Run(async () =>
            {
                bool ok = await model.DiscoverLocalOnceAsync();
                Dispatcher.Invoke(() =>
                {
                    if (ok) Close();
                    else { statusLbl.Foreground = p.StatusWarnBrush; statusLbl.Text = "未检测到本机运行的 frogbot 服务"; }
                });
            });
        }, compact: true));
        btns.Children.Add(new Border { Width = 6 });
        btns.Children.Add(Ui.PillButton("取消", PillButtonKind.Ghost, Close, compact: true));
        btns.Children.Add(new Border { Width = 6 });
        btns.Children.Add(Ui.PillButton("连接并保存", PillButtonKind.Primary, () =>
        {
            var rawAddr = addrBox.Text.Trim();
            if (string.IsNullOrEmpty(rawAddr)) { statusLbl.Text = "请输入服务器地址或配对码"; return; }

            ServerConfig cfg;
            var tunnel = ServerConfig.ExtractTunnelUri(rawAddr);
            if (tunnel.HasValue)
            {
                try { _ = E2EEConfig.Parse(tunnel.Value.Uri); }
                catch (Exception ex) { statusLbl.Text = ex.Message; return; }
                cfg = new ServerConfig
                {
                    Id = existing?.Id ?? Guid.NewGuid(),
                    Name = string.IsNullOrWhiteSpace(nameBox.Text) ? (tunnel.Value.ServerName ?? "加密主机") : nameBox.Text.Trim(),
                    Url = "https://frog.internal",
                    Username = userBox.Text.Trim(),
                    TunnelUri = tunnel.Value.Uri,
                    IsLocalHost = false
                };
            }
            else
            {
                var uri = ServerConfig.Normalize(rawAddr);
                if (uri is null) { statusLbl.Text = "无效的 HTTP/HTTPS 地址格式"; return; }
                cfg = new ServerConfig
                {
                    Id = existing?.Id ?? Guid.NewGuid(),
                    Name = string.IsNullOrWhiteSpace(nameBox.Text) ? (ServerConfig.IsLoopback(uri.Host) ? "本机" : uri.Host) : nameBox.Text.Trim(),
                    Url = uri.ToString().TrimEnd('/'),
                    Username = userBox.Text.Trim(),
                    IsLocalHost = ServerConfig.IsLoopback(uri.Host)
                };
            }

            var pwd = passBox.Password;
            statusLbl.Foreground = p.Fg3Brush;
            statusLbl.Text = "正在验证连接…";

            _ = Task.Run(async () =>
            {
                try
                {
                    var entry = existing ?? model.AddServer(cfg);
                    if (existing is not null) { existing.UpdateConfig(cfg); model.SaveConfig(); }
                    if (!string.IsNullOrEmpty(pwd))
                        await entry.Client.LoginAsync(cfg.Username, pwd);
                    await model.RefreshServerAsync(entry);
                    Dispatcher.Invoke(Close);
                }
                catch (Exception ex)
                {
                    Dispatcher.Invoke(() =>
                    {
                        statusLbl.Foreground = p.StatusDangerBrush;
                        statusLbl.Text = ex.Message;
                    });
                }
            });
        }, compact: true));
        root.Children.Add(btns);
        Content = root;
    }
}

/// <summary>
/// 新建 / 编辑 Bot 对话框（含 224 张涂鸦头像随机/挑选）。
/// </summary>
public sealed class BotEditorDialog : Window
{
    public BotEditorDialog(AppModel model, ServerEntry server, BotProfile? existing, Window? owner)
    {
        var p = ThemeManager.Current;
        Title = existing is null ? "新建 Bot" : $"编辑 Bot · {existing.Name}";
        Width = 420;
        Height = 360;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Owner = owner;
        Background = p.BgBrush;
        ResizeMode = ResizeMode.NoResize;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);

        int selectedSlot = existing?.AvatarSlot ?? Random.Shared.Next(0, 224);
        var nameBox = Ui.MakeInput(existing?.Name ?? "");
        var instrBox = Ui.MakeInput(existing?.Instructions ?? "", multiLine: true, minHeight: 84);

        var root = new StackPanel { Margin = new Thickness(20) };
        var avRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var avHost = new Border();
        void RenderAvatar()
        {
            avHost.Child = AvatarWidgets.BotAvatar(new BotProfile { Id = existing?.Id ?? "new", Name = nameBox.Text, AvatarSlot = selectedSlot }, 44, forceCircleBacking: true);
        }
        RenderAvatar();
        avRow.Children.Add(avHost);
        avRow.Children.Add(new Border { Width = 12 });
        avRow.Children.Add(Ui.PillButton("换一个头像", PillButtonKind.Secondary, () =>
        {
            selectedSlot = Random.Shared.Next(0, 224);
            RenderAvatar();
        }, compact: true));
        root.Children.Add(avRow);
        root.Children.Add(new Border { Height = 12 });

        root.Children.Add(Ui.Label("Bot 名称", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(nameBox);
        root.Children.Add(new Border { Height = 10 });

        root.Children.Add(Ui.Label("角色设定与指令（可选）", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(instrBox);
        root.Children.Add(new Border { Height = 16 });

        var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        btns.Children.Add(Ui.PillButton("取消", PillButtonKind.Ghost, Close, compact: true));
        btns.Children.Add(new Border { Width = 6 });
        btns.Children.Add(Ui.PillButton("保存", PillButtonKind.Primary, () =>
        {
            var nm = nameBox.Text.Trim();
            if (string.IsNullOrEmpty(nm)) return;
            var ins = instrBox.Text.Trim();
            _ = Task.Run(async () =>
            {
                try
                {
                    if (existing is null) await model.CreateBotAsync(server, nm, ins, selectedSlot);
                    else await model.UpdateBotAsync(server, existing.Id, nm, ins, selectedSlot);
                    Dispatcher.Invoke(Close);
                }
                catch { }
            });
        }, compact: true));
        root.Children.Add(btns);
        Content = root;
    }
}

/// <summary>
/// 新建 / 关联 Coding 项目对话框。
/// </summary>
public sealed class NewProjectDialog : Window
{
    public NewProjectDialog(AppModel model, ServerEntry server, Window? owner)
    {
        var p = ThemeManager.Current;
        Title = "新建或关联 Coding 项目";
        Width = 420;
        Height = 250;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Owner = owner;
        Background = p.BgBrush;
        ResizeMode = ResizeMode.NoResize;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);

        var nameBox = Ui.MakeInput("");
        var pathBox = Ui.MakeInput("");
        var errLbl = Ui.Label("", 11.5, FontWeights.Normal, p.StatusDangerBrush);

        var root = new StackPanel { Margin = new Thickness(20) };
        root.Children.Add(Ui.Label("项目名称", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(nameBox);
        root.Children.Add(new Border { Height = 10 });
        root.Children.Add(Ui.Label("目录绝对路径（留空则在服务器默认工作区创建）", 11.5, FontWeights.Medium, p.Fg3Brush));
        root.Children.Add(pathBox);
        root.Children.Add(new Border { Height = 8 });
        root.Children.Add(errLbl);
        root.Children.Add(new Border { Height = 12 });

        var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        btns.Children.Add(Ui.PillButton("取消", PillButtonKind.Ghost, Close, compact: true));
        btns.Children.Add(new Border { Width = 6 });
        btns.Children.Add(Ui.PillButton("创建", PillButtonKind.Primary, () =>
        {
            var nm = nameBox.Text.Trim();
            var pt = pathBox.Text.Trim();
            if (string.IsNullOrEmpty(nm) && !string.IsNullOrEmpty(pt)) nm = Fmt.Base(pt);
            if (string.IsNullOrEmpty(nm)) { errLbl.Text = "请输入项目名称或路径"; return; }
            _ = Task.Run(async () =>
            {
                try
                {
                    await model.Agy(server).CreateProjectAsync(nm, pt);
                    Dispatcher.Invoke(Close);
                }
                catch (Exception ex) { Dispatcher.Invoke(() => errLbl.Text = ex.Message); }
            });
        }, compact: true));
        root.Children.Add(btns);
        Content = root;
    }
}

/// <summary>
/// Frog Bot V2 安全总控窗口（审批卡 / Ready-to-Verify 验证流 / Coding CLI 日志 / Mesh 节点）。
/// </summary>
public sealed class V2ControlWindow : Window
{
    private readonly ServerEntry _server;
    private readonly StackPanel _body = new() { Margin = new Thickness(18) };

    public V2ControlWindow(ServerEntry server, Window? owner)
    {
        _server = server;
        var p = ThemeManager.Current;
        Title = $"V2 安全总控 · {server.Name}";
        Width = 680;
        Height = 540;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Owner = owner;
        Background = p.BgBrush;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);

        Content = Ui.MakeScrollViewer(_body);
        _server.Gateway.Changed += OnChanged;
        Closed += (_, _) => _server.Gateway.Changed -= OnChanged;
        _ = _server.Gateway.RefreshStatusRestAsync(_server);
        Rebuild();
    }

    private void OnChanged() => Dispatcher.BeginInvoke(Rebuild);

    private void Rebuild()
    {
        var p = ThemeManager.Current;
        var gw = _server.Gateway;
        _body.Children.Clear();

        var hdr = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
        hdr.Children.Add(new Ellipse { Width = 8, Height = 8, Fill = gw.Connected ? p.StatusOnlineBrush : p.Fg4Brush, Margin = new Thickness(0, 0, 8, 0) });
        hdr.Children.Add(Ui.Label(gw.Connected ? $"V2 网关已连接 · Node {gw.NodeId}" : "V2 网关离线或当前通过 E2EE 隧道连接", 12.5, FontWeights.SemiBold, p.FgBrush));
        _body.Children.Add(hdr);

        // 待处理安全审批
        _body.Children.Add(Ui.Label($"安全审批（{gw.PendingApprovals.Count}）", 13, FontWeights.SemiBold, p.Fg2Brush));
        _body.Children.Add(new Border { Height = 6 });
        if (gw.PendingApprovals.Count == 0)
        {
            _body.Children.Add(Ui.Label("暂无待处理的安全审批", 12, FontWeights.Normal, p.Fg4Brush));
        }
        else
        {
            foreach (var c in gw.PendingApprovals)
            {
                var st = new StackPanel();
                st.Children.Add(Ui.Label($"{c.Action} · {c.Summary}", 12.5, FontWeights.SemiBold, p.StatusWarnBrush, trim: false));
                if (!string.IsNullOrEmpty(c.Reason)) st.Children.Add(Ui.Label(c.Reason, 11.5, FontWeights.Normal, p.Fg3Brush, trim: false));
                st.Children.Add(new Border { Height = 8 });
                var btns = new StackPanel { Orientation = Orientation.Horizontal };
                btns.Children.Add(Ui.PillButton("允许", PillButtonKind.Primary, () => _ = gw.DecideApprovalAsync(c.Id, "allow"), compact: true));
                if (c.CanWhitelist)
                {
                    btns.Children.Add(new Border { Width = 6 });
                    btns.Children.Add(Ui.PillButton("允许并加入白名单", PillButtonKind.Secondary, () => _ = gw.DecideApprovalAsync(c.Id, "allow", whitelist: true), compact: true));
                }
                btns.Children.Add(new Border { Width = 6 });
                btns.Children.Add(Ui.PillButton("拒绝", PillButtonKind.Danger, () => _ = gw.DecideApprovalAsync(c.Id, "deny"), compact: true));
                st.Children.Add(btns);
                _body.Children.Add(new Border { Background = p.CardBrush, BorderBrush = p.LineBrush, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 10, 12, 10), Margin = new Thickness(0, 0, 0, 8), Child = st });
            }
        }

        _body.Children.Add(new Border { Height = 14 });
        _body.Children.Add(Ui.Label($"Mesh 互联节点（{gw.MeshPeers.Count}）", 13, FontWeights.SemiBold, p.Fg2Brush));
        _body.Children.Add(new Border { Height = 6 });
        if (gw.MeshPeers.Count == 0)
        {
            _body.Children.Add(Ui.Label("暂无 Mesh 互联节点", 12, FontWeights.Normal, p.Fg4Brush));
        }
        else
        {
            foreach (var peer in gw.MeshPeers)
            {
                var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 3, 0, 3) };
                row.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = peer.Online ? p.StatusOnlineBrush : p.Fg4Brush, Margin = new Thickness(0, 0, 8, 0) });
                row.Children.Add(Ui.Label(string.IsNullOrEmpty(peer.Name) ? peer.NodeId : peer.Name, 12.5, FontWeights.Medium, p.FgBrush));
                row.Children.Add(new Border { Width = 8 });
                row.Children.Add(Ui.Label(peer.ConnectedVia ?? (peer.Online ? "在线" : "离线"), 11, FontWeights.Normal, p.Fg4Brush));
                _body.Children.Add(row);
            }
        }

        if (gw.LatestVerifyFrameBytes is { Length: > 0 } frameBytes && AssetLoader.DecodeBytes(frameBytes) is { } bmp)
        {
            _body.Children.Add(new Border { Height = 14 });
            _body.Children.Add(Ui.Label("人工验证实时画面", 13, FontWeights.SemiBold, p.Fg2Brush));
            _body.Children.Add(new Border { Height = 6 });
            _body.Children.Add(new Image { Source = bmp, MaxHeight = 260, Stretch = Stretch.Uniform });
        }
    }
}

/// <summary>
/// Windows 原生设置窗口（通用 + 始终可用的客户端版本检查更新 / 外观 / 通知 / 服务器与 API 渠道 / 多服务器互联）：
/// 严格去除旧版所有“在浏览器中打开”按钮。
/// </summary>
public sealed class SettingsWindow : Window
{
    private enum SettingsTab { General, Notifications, Servers, Relay }

    private readonly AppModel _model;
    private readonly Action<ServerEntry?> _onOpenServerDialog;
    private SettingsTab _tab = SettingsTab.General;
    private readonly StackPanel _navHost = new();
    private readonly StackPanel _contentHost = new() { Margin = new Thickness(22, 18, 22, 18) };

    public SettingsWindow(AppModel model, Action<ServerEntry?> onOpenServerDialog, Window? owner)
    {
        _model = model;
        _onOpenServerDialog = onOpenServerDialog;

        var p = ThemeManager.Current;
        Title = "Frog 设置";
        Width = 720;
        Height = 520;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        Owner = owner;
        Background = p.BgBrush;
        Native.Win32Chrome.ApplyModernFrame(this, p.IsDark);

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(168) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var navBorder = new Border { Background = p.SidebarBrush, Padding = new Thickness(10, 14, 10, 14), Child = _navHost };
        Grid.SetColumn(navBorder, 0);
        grid.Children.Add(navBorder);

        var div = Ui.DividerV(p);
        Grid.SetColumn(div, 1);
        grid.Children.Add(div);

        var scroller = Ui.MakeScrollViewer(_contentHost);
        Grid.SetColumn(scroller, 2);
        grid.Children.Add(scroller);

        Content = grid;

        ClientReleaseChecker.Shared.Changed += OnExternalChanged;
        _model.StateChanged += OnExternalChanged;
        ThemeManager.ThemeChanged += OnThemeChanged;
        Closed += (_, _) =>
        {
            ClientReleaseChecker.Shared.Changed -= OnExternalChanged;
            _model.StateChanged -= OnExternalChanged;
            ThemeManager.ThemeChanged -= OnThemeChanged;
        };

        Rebuild();
    }

    private void OnExternalChanged() => Dispatcher.BeginInvoke(Rebuild);
    private void OnThemeChanged() => Dispatcher.BeginInvoke(() =>
    {
        Background = ThemeManager.Current.BgBrush;
        Native.Win32Chrome.ApplyModernFrame(this, ThemeManager.Current.IsDark);
        Rebuild();
    });

    private void Rebuild()
    {
        RebuildNav();
        _contentHost.Children.Clear();
        switch (_tab)
        {
            case SettingsTab.General: BuildGeneralTab(); break;
            case SettingsTab.Notifications: BuildNotificationsTab(); break;
            case SettingsTab.Servers: BuildServersTab(); break;
            case SettingsTab.Relay: BuildRelayTab(); break;
        }
    }

    private void RebuildNav()
    {
        var p = ThemeManager.Current;
        _navHost.Children.Clear();
        (SettingsTab Tab, string Label)[] items =
        [
            (SettingsTab.General, "通用与更新"),
            (SettingsTab.Notifications, "通知"),
            (SettingsTab.Servers, "服务器与版本"),
            (SettingsTab.Relay, "多服务器互联")
        ];
        foreach (var (tab, label) in items)
        {
            bool active = _tab == tab;
            var btn = new Border
            {
                CornerRadius = new CornerRadius(8),
                Background = active ? p.CardHoverBrush : Brushes.Transparent,
                Padding = new Thickness(10, 7, 10, 7),
                Margin = new Thickness(0, 0, 0, 4),
                Cursor = Cursors.Hand,
                Child = Ui.Label(label, 12.5, active ? FontWeights.SemiBold : FontWeights.Normal, active ? p.FgBrush : p.Fg2Brush)
            };
            var captured = tab;
            btn.MouseLeftButtonUp += (_, e) => { e.Handled = true; _tab = captured; Rebuild(); };
            _navHost.Children.Add(btn);
        }
    }

    private Border MakeSectionCard(params UIElement[] rows)
    {
        var p = ThemeManager.Current;
        var st = new StackPanel();
        for (int i = 0; i < rows.Length; i++)
        {
            st.Children.Add(rows[i]);
            if (i < rows.Length - 1) st.Children.Add(Ui.DividerH(p));
        }
        return new Border
        {
            Background = p.CardBrush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10),
            Margin = new Thickness(0, 6, 0, 14),
            Child = st
        };
    }

    private static Grid MakeFormRow(string title, UIElement right, string? subtitle = null)
    {
        var p = ThemeManager.Current;
        var g = new Grid { Margin = new Thickness(14, 10, 14, 10) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(Ui.Label(title, 12.5, FontWeights.Medium, p.FgBrush));
        if (!string.IsNullOrEmpty(subtitle))
            left.Children.Add(Ui.Label(subtitle, 11, FontWeights.Normal, p.Fg4Brush, trim: false));
        g.Children.Add(left);

        Grid.SetColumn(right, 1);
        g.Children.Add(right);
        return g;
    }

    private void BuildGeneralTab()
    {
        var p = ThemeManager.Current;
        _contentHost.Children.Add(Ui.Label("外观", 13, FontWeights.SemiBold, p.Fg2Brush));
        var themeSeg = Ui.AppleSegmentedControl(
            new (ThemePreference, string, Geometry?)[]
            {
                (ThemePreference.System, "跟随系统", null),
                (ThemePreference.Light, "浅色", null),
                (ThemePreference.Dark, "深色", null)
            },
            _model.Theme,
            pref =>
            {
                _model.Theme = pref;
                _model.SaveConfig();
                ThemeManager.SetPreference(pref);
            });
        _contentHost.Children.Add(MakeSectionCard(MakeFormRow("主题外观", themeSeg)));

        // 客户端版本与检查更新（始终显示！）
        _contentHost.Children.Add(Ui.Label("Windows 客户端更新", 13, FontWeights.SemiBold, p.Fg2Brush));
        var checker = ClientReleaseChecker.Shared;
        var updControls = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        updControls.Children.Add(Ui.Label($"frog {checker.CurrentVersion}", 12, FontWeights.Normal, p.Fg3Brush, trim: false));
        updControls.Children.Add(new Border { Width = 8 });
        if (checker.HasUpdate && !string.IsNullOrEmpty(checker.ReleaseUrl))
        {
            updControls.Children.Add(Ui.PillButton("前往下载", PillButtonKind.Primary, () =>
            {
                try { Process.Start(new ProcessStartInfo(checker.ReleaseUrl!) { UseShellExecute = true }); } catch { }
            }, compact: true));
            updControls.Children.Add(new Border { Width = 6 });
        }
        updControls.Children.Add(Ui.PillButton(checker.Checking ? "检查中…" : "检查更新", PillButtonKind.Secondary, () =>
        {
            _ = checker.CheckGitHubReleaseAsync();
        }, compact: true, icon: VectorIcons.Refresh, enabled: !checker.Checking));

        var updateRows = new List<UIElement> { MakeFormRow("客户端版本", updControls, checker.StatusText ?? "原生 C# WPF 客户端 · 直连 GitHub Releases 检查") };
        _contentHost.Children.Add(MakeSectionCard(updateRows.ToArray()));
    }

    private void BuildNotificationsTab()
    {
        var p = ThemeManager.Current;
        _contentHost.Children.Add(Ui.Label("消息与任务提醒", 13, FontWeights.SemiBold, p.Fg2Brush));
        _contentHost.Children.Add(MakeSectionCard(
            MakeFormRow("Bot 新回复提醒", Ui.MonochromeSwitch(_model.NotifyReply, v => { _model.NotifyReply = v; _model.SaveConfig(); Rebuild(); })),
            MakeFormRow("后台任务完成/失败提醒", Ui.MonochromeSwitch(_model.NotifyTask, v => { _model.NotifyTask = v; _model.SaveConfig(); Rebuild(); })),
            MakeFormRow("敏感操作审批提醒", Ui.MonochromeSwitch(_model.NotifyApproval, v => { _model.NotifyApproval = v; _model.SaveConfig(); Rebuild(); }))
        ));
    }

    private void BuildServersTab()
    {
        var p = ThemeManager.Current;
        var hdr = new Grid();
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        hdr.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hdr.Children.Add(Ui.Label("已配置的 Frog 主机", 13, FontWeights.SemiBold, p.Fg2Brush));
        var addBtn = Ui.PillButton("添加主机", PillButtonKind.Primary, () => _onOpenServerDialog(null), compact: true, icon: VectorIcons.Plus);
        Grid.SetColumn(addBtn, 1);
        hdr.Children.Add(addBtn);
        _contentHost.Children.Add(hdr);
        _contentHost.Children.Add(new Border { Height = 8 });

        if (_model.Servers.Count == 0)
        {
            _contentHost.Children.Add(Ui.Label("尚未添加任何服务器", 12, FontWeights.Normal, p.Fg4Brush));
            return;
        }

        foreach (var srv in _model.Servers)
        {
            var captured = srv;
            var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            right.Children.Add(Ui.PillButton("服务端更新", PillButtonKind.Secondary, () => CheckServerUpdate(captured), compact: true));
            right.Children.Add(new Border { Width = 5 });
            right.Children.Add(Ui.PillButton("编辑/登录", PillButtonKind.Secondary, () => _onOpenServerDialog(captured), compact: true));
            right.Children.Add(new Border { Width = 5 });
            right.Children.Add(Ui.PillButton("移除", PillButtonKind.Danger, () =>
            {
                if (MessageBox.Show($"确定要移除主机「{captured.Name}」吗？", "移除主机", MessageBoxButton.YesNo, MessageBoxImage.Warning) == MessageBoxResult.Yes)
                    _model.RemoveServer(captured);
            }, compact: true));

            var sub = srv.Config.IsTunneled ? $"{srv.Config.TunnelBadge} · {srv.Status}" : $"{srv.Config.Url} · {srv.Status}";
            _contentHost.Children.Add(MakeSectionCard(MakeFormRow(srv.Name, right, sub)));
        }
    }

    private void CheckServerUpdate(ServerEntry srv)
    {
        _ = Task.Run(async () =>
        {
            try
            {
                var st = await srv.Client.GetAsync<UpdateStatus>("/api/update", [("check", "1")]);
                Dispatcher.Invoke(() =>
                {
                    var msg = $"当前版本：{st.Current ?? "未知"}\n最新版本：{st.Latest ?? "未知"}\n状态：{st.State ?? "正常"}";
                    if (st.CanApply == true && st.Latest != st.Current)
                    {
                        if (MessageBox.Show(msg + "\n\n是否立即触发服务端升级？", $"服务端版本 · {srv.Name}", MessageBoxButton.YesNo) == MessageBoxResult.Yes)
                            _ = srv.Client.PostJsonAsync("/api/update/apply", new { tag = st.Latest });
                    }
                    else
                    {
                        MessageBox.Show(msg, $"服务端版本 · {srv.Name}", MessageBoxButton.OK, MessageBoxImage.Information);
                    }
                });
            }
            catch (Exception ex)
            {
                Dispatcher.Invoke(() => MessageBox.Show($"检查服务端更新失败：{ex.Message}", srv.Name, MessageBoxButton.OK, MessageBoxImage.Warning));
            }
        });
    }

    private void BuildRelayTab()
    {
        var p = ThemeManager.Current;
        _contentHost.Children.Add(Ui.Label("多服务器 Bot 互联", 13, FontWeights.SemiBold, p.Fg2Brush));
        _contentHost.Children.Add(MakeSectionCard(
            MakeFormRow("启用客户端互联中继",
                Ui.MonochromeSwitch(_model.Relay.Enabled, v => _model.Relay.SetEnabled(v)),
                "开启后，本客户端已登录的多台机器上的 Bot 可互相转发文字消息")
        ));

        foreach (var srv in _model.Servers)
        {
            var captured = srv;
            var state = _model.Relay.States.GetValueOrDefault(srv.Id, new RelayServerState(RelayServerStateKind.Off));
            var stateText = state.Kind switch
            {
                RelayServerStateKind.Active => "互联运行中",
                RelayServerStateKind.Waiting => "等待至少 2 台主机参与",
                RelayServerStateKind.Connecting => "连接中…",
                RelayServerStateKind.Unsupported => "服务端版本不支持",
                RelayServerStateKind.Failed => $"失败：{state.Error}",
                _ => "已关闭"
            };
            var rows = new List<UIElement>
            {
                MakeFormRow(srv.Name, Ui.MonochromeSwitch(_model.Relay.IsOn(srv), on => _model.Relay.SetServer(captured, on)), stateText)
            };
            foreach (var bot in _model.Relay.LocalBots(srv))
            {
                var bid = bot.Id;
                rows.Add(MakeFormRow($"  ↳ {bot.Name}", Ui.MonochromeSwitch(_model.Relay.IsOn(srv, bid), on => _model.Relay.SetBot(captured, bid, on))));
            }
            _contentHost.Children.Add(MakeSectionCard(rows.ToArray()));
        }
    }
}
