using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using Frog.Core;

namespace Frog.UI;

/// <summary>
/// Coding 模式右侧栏上半区：可切换「文件树 / 项目列表」（严格对齐重构后 macOS）：
/// - 顶栏：定高紧凑 `AppleSegmentedControl`（文件树 / 项目列表）+ 刷新 & 新建项目
/// - 文件树：项目选择器、Git 分支与改动角标、文件名搜索、懒加载递归目录树、Git 状态标（M/A/D）、点击弹出代码预览窗
/// - 项目列表：项目卡片、Git 信息、关联 Agent 图标、关联 Bot 弹窗切换
/// </summary>
public sealed class RightCodingPanel : Border
{
    private readonly AppModel _model;
    private readonly Action<ServerEntry> _onNewProject;

    private string _fileFilter = "";
    private readonly HashSet<string> _expandedDirs = new();
    private string? _lastAutoLoadedProjectId;

    private readonly Grid _root = new();
    private readonly Border _headerHost = new();
    private readonly StackPanel _body = new() { Margin = new Thickness(10, 8, 10, 12) };

    public RightCodingPanel(AppModel model, Action<ServerEntry> onNewProject)
    {
        _model = model;
        _onNewProject = onNewProject;

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(40) });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        Grid.SetRow(_headerHost, 0);
        var scroller = Ui.MakeScrollViewer(_body);
        Grid.SetRow(scroller, 1);

        _root.Children.Add(_headerHost);
        _root.Children.Add(scroller);
        Child = _root;
        Refresh();
    }

    public void Refresh()
    {
        var p = ThemeManager.Current;
        Background = p.InspectorCanvasBrush;
        RebuildHeader();
        RebuildBody();
    }

    private void RebuildHeader()
    {
        var p = ThemeManager.Current;
        var grid = new Grid { Margin = new Thickness(10, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var seg = Ui.AppleSegmentedControl(
            new (RightCodingTab, string, Geometry?)[]
            {
                (RightCodingTab.FileTree, "文件树", null),
                (RightCodingTab.Projects, "项目列表", null)
            },
            _model.CodingTab,
            tab => _model.SetRightCodingTab(tab),
            height: 26, fontSize: 11.5);
        grid.Children.Add(seg);

        var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        if (_model.ActiveServer is { } srv)
        {
            right.Children.Add(Ui.IconButton(VectorIcons.Refresh, () => _ = _model.Workspace(srv).RefreshWorkspaceAsync(), "刷新项目与文件", size: 24, iconSize: 12));
            right.Children.Add(Ui.IconButton(VectorIcons.Plus, () => _onNewProject(srv), "新建或关联项目", size: 24, iconSize: 12.5));
        }
        Grid.SetColumn(right, 1);
        grid.Children.Add(right);

        _headerHost.BorderBrush = p.LineBrush;
        _headerHost.BorderThickness = new Thickness(0, 0, 0, 1);
        _headerHost.Child = grid;
    }

    private void RebuildBody()
    {
        var p = ThemeManager.Current;
        _body.Children.Clear();
        var srv = _model.ActiveServer;
        if (srv is null)
        {
            _body.Children.Add(Ui.Label("连接主机后查看项目与文件树", 12, FontWeights.Normal, p.Fg4Brush));
            return;
        }
        var ws = _model.Workspace(srv);
        if (_model.CodingTab == RightCodingTab.FileTree)
            BuildFileTreeTab(srv, ws);
        else
            BuildProjectsTab(srv, ws);
    }

    private void BuildFileTreeTab(ServerEntry srv, HostWorkspaceStore ws)
    {
        var p = ThemeManager.Current;
        var proj = ws.Agy.DefaultTargetProject;
        if (proj is null)
        {
            _body.Children.Add(Ui.Label("暂无关联项目，点击右上角 + 新建", 12, FontWeights.Normal, p.Fg4Brush));
            return;
        }

        // 项目切换胶囊 + Git 分支角标
        var projRow = new Grid { Margin = new Thickness(0, 0, 0, 8) };
        projRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        projRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        Border? projBtn = null;
        var prStack = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        prStack.Children.Add(VectorIcons.Create(VectorIcons.Folder, 13, p.Fg2Brush));
        prStack.Children.Add(new Border { Width = 6 });
        prStack.Children.Add(Ui.Label(proj.Name, 12, FontWeights.SemiBold, p.FgBrush));
        projBtn = new Border
        {
            Height = 26,
            CornerRadius = new CornerRadius(7),
            Background = p.S1Brush,
            BorderBrush = p.LineBrush,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(8, 0, 8, 0),
            Cursor = Cursors.Hand,
            Child = prStack
        };
        projBtn.MouseLeftButtonUp += (_, e) => { e.Handled = true; ShowProjectPicker(projBtn, ws); };
        projRow.Children.Add(projBtn);

        if (!string.IsNullOrEmpty(proj.Branch))
        {
            var gitText = (proj.ChangedFiles ?? 0) > 0 ? $"{proj.Branch} · {proj.ChangedFiles}" : proj.Branch;
            var gitPill = new Border
            {
                Background = p.S1Brush,
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(6, 2, 6, 2),
                Margin = new Thickness(6, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Child = Ui.Label(gitText, 10.5, FontWeights.Medium, p.Fg3Brush, trim: false)
            };
            Grid.SetColumn(gitPill, 1);
            projRow.Children.Add(gitPill);
        }
        _body.Children.Add(projRow);

        var (searchBorder, _) = Ui.MakeSearchBox("过滤文件名…", _fileFilter, txt => { _fileFilter = txt; RebuildBody(); });
        searchBorder.Margin = new Thickness(0, 0, 0, 8);
        _body.Children.Add(searchBorder);

        var rootFiles = ws.CachedFiles(proj.Id, "");
        if (rootFiles is null)
        {
            _body.Children.Add(Ui.Label("正在读取文件树…", 11.5, FontWeights.Normal, p.Fg4Brush));
            if (_lastAutoLoadedProjectId != proj.Id)
            {
                _lastAutoLoadedProjectId = proj.Id;
                _ = LoadDirSafeAsync(ws, proj.Id, "");
            }
            return;
        }

        RenderDirectoryEntries(ws, proj, "", rootFiles, depth: 0);
    }

    private void RenderDirectoryEntries(HostWorkspaceStore ws, AgyProject proj, string dir, List<AgyFileEntry> entries, int depth)
    {
        var p = ThemeManager.Current;
        var filter = _fileFilter.Trim();
        var sorted = entries.OrderByDescending(e => e.IsDir).ThenBy(e => e.Name, StringComparer.OrdinalIgnoreCase).ToList();

        foreach (var entry in sorted)
        {
            if (!string.IsNullOrEmpty(filter) && !entry.IsDir &&
                !entry.Name.Contains(filter, StringComparison.OrdinalIgnoreCase))
                continue;

            var relPath = !string.IsNullOrEmpty(entry.Path)
                ? entry.Path!
                : (string.IsNullOrEmpty(dir) ? entry.Name : $"{dir}/{entry.Name}");
            var dirKey = $"{proj.Id}|{relPath}";
            bool expanded = _expandedDirs.Contains(dirKey);

            var row = new Grid { Margin = new Thickness(6 + depth * 14, 3, 6, 3) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(5) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(6) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            if (entry.IsDir)
                row.Children.Add(VectorIcons.Create(expanded ? VectorIcons.ChevronDown : VectorIcons.ChevronRight, 9, p.Fg4Brush));
            else
                row.Children.Add(new Border { Width = 9 });

            var ic = VectorIcons.Create(entry.IsDir ? VectorIcons.Folder : VectorIcons.FileDoc, 12.5, entry.IsDir ? p.Fg3Brush : p.Fg4Brush);
            Grid.SetColumn(ic, 2);
            row.Children.Add(ic);

            var nameLbl = Ui.Label(entry.Name, 12, entry.IsDir ? FontWeights.Medium : FontWeights.Normal, p.FgBrush);
            Grid.SetColumn(nameLbl, 4);
            row.Children.Add(nameLbl);

            if (!string.IsNullOrWhiteSpace(entry.GitStatus))
            {
                var st = entry.GitStatus.Trim().ToUpperInvariant();
                var stBrush = st.Contains('D') ? p.StatusDangerBrush :
                              st.Contains('A') || st.Contains('?') ? p.StatusOnlineBrush : p.StatusWarnBrush;
                var stLbl = Ui.Label(st, 10, FontWeights.SemiBold, stBrush, trim: false);
                Grid.SetColumn(stLbl, 5);
                row.Children.Add(stLbl);
            }

            var itemBorder = new Border
            {
                CornerRadius = new CornerRadius(6),
                Background = Brushes.Transparent,
                Cursor = Cursors.Hand,
                Child = row
            };
            itemBorder.MouseEnter += (_, _) => itemBorder.Background = p.S1Brush;
            itemBorder.MouseLeave += (_, _) => itemBorder.Background = Brushes.Transparent;
            itemBorder.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                if (entry.IsDir)
                {
                    if (_expandedDirs.Add(dirKey))
                    {
                        if (ws.CachedFiles(proj.Id, relPath) is null)
                            _ = LoadDirSafeAsync(ws, proj.Id, relPath);
                    }
                    else
                    {
                        _expandedDirs.Remove(dirKey);
                    }
                    RebuildBody();
                }
                else
                {
                    OpenFilePreview(ws, proj, relPath, entry.Name);
                }
            };
            _body.Children.Add(itemBorder);

            if (entry.IsDir && expanded)
            {
                var children = ws.CachedFiles(proj.Id, relPath);
                if (children is not null)
                    RenderDirectoryEntries(ws, proj, relPath, children, depth + 1);
            }
        }
    }

    private async Task LoadDirSafeAsync(HostWorkspaceStore ws, string projectId, string dir)
    {
        try { await ws.LoadAndCacheFilesAsync(projectId, dir); }
        catch { }
    }

    private void OpenFilePreview(HostWorkspaceStore ws, AgyProject proj, string relPath, string fileName)
    {
        var p = ThemeManager.Current;
        var win = new Window
        {
            Title = $"{proj.Name} / {relPath}",
            Width = 760,
            Height = 560,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Owner = Window.GetWindow(this),
            Background = p.BgBrush
        };
        Native.Win32Chrome.ApplyModernFrame(win, p.IsDark);

        var tb = new TextBox
        {
            Text = "正在读取文件内容…",
            IsReadOnly = true,
            FontFamily = ThemeManager.MonoFont,
            FontSize = 12.5,
            Foreground = p.FgBrush,
            Background = p.BgBrush,
            BorderThickness = new Thickness(0),
            Padding = new Thickness(14),
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        win.Content = tb;
        win.Show();

        _ = Task.Run(async () =>
        {
            try
            {
                var bytes = await ws.Agy.ReadFileAsync(proj.Id, relPath);
                var text = Encoding.UTF8.GetString(bytes);
                Dispatcher.Invoke(() => tb.Text = text);
            }
            catch (Exception ex)
            {
                Dispatcher.Invoke(() => tb.Text = $"读取失败：{ex.Message}");
            }
        });
    }

    private void ShowProjectPicker(UIElement anchor, HostWorkspaceStore ws)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 230 };
        Popup? popup = null;
        foreach (var pr in ws.Agy.Projects)
        {
            bool active = pr.Id == ws.Agy.DefaultTargetProject?.Id;
            var btn = new Border
            {
                CornerRadius = new CornerRadius(7),
                Background = active ? p.CardHoverBrush : Brushes.Transparent,
                Padding = new Thickness(8, 5, 8, 5),
                Cursor = Cursors.Hand,
                Child = Ui.Label(pr.Name, 12, active ? FontWeights.SemiBold : FontWeights.Normal, p.FgBrush)
            };
            var pid = pr.Id;
            btn.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                popup?.SetCurrentValue(Popup.IsOpenProperty, false);
                ws.Agy.SelectProject(pid);
                _lastAutoLoadedProjectId = null;
                Refresh();
            };
            root.Children.Add(btn);
        }
        popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }

    private void BuildProjectsTab(ServerEntry srv, HostWorkspaceStore ws)
    {
        var p = ThemeManager.Current;
        if (ws.Agy.Projects.Count == 0)
        {
            _body.Children.Add(Ui.Label("暂无项目，点击右上角 + 添加本地文件夹", 12, FontWeights.Normal, p.Fg4Brush, trim: false));
            return;
        }

        foreach (var proj in ws.Agy.Projects)
        {
            var st = new StackPanel();
            var top = new Grid();
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var titleStack = new StackPanel { Orientation = Orientation.Horizontal };
            titleStack.Children.Add(VectorIcons.Create(VectorIcons.Folder, 13.5, p.Fg2Brush));
            titleStack.Children.Add(new Border { Width = 6 });
            titleStack.Children.Add(Ui.Label(proj.Name, 12.5, FontWeights.SemiBold, p.FgBrush));
            top.Children.Add(titleStack);

            if (!string.IsNullOrEmpty(proj.Branch))
            {
                var g = Ui.Label(proj.Branch + ((proj.ChangedFiles ?? 0) > 0 ? $" · {proj.ChangedFiles}" : ""), 10.5, FontWeights.Medium, p.Fg4Brush, trim: false);
                Grid.SetColumn(g, 1);
                top.Children.Add(g);
            }
            st.Children.Add(top);
            st.Children.Add(new Border { Height = 3 });
            st.Children.Add(Ui.Label(proj.Path, 10.5, FontWeights.Normal, p.Fg4Brush));
            st.Children.Add(new Border { Height = 7 });

            var bottomRow = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
            var linked = ws.LinkedBots(proj.Id);
            foreach (var (bot, _) in linked)
            {
                var bRow = new StackPanel { Orientation = Orientation.Horizontal };
                bRow.Children.Add(AvatarWidgets.BotAvatar(bot, 14, forceCircleBacking: true));
                bRow.Children.Add(new Border { Width = 4 });
                bRow.Children.Add(Ui.Label(bot.Name, 10.5, FontWeights.Medium, p.Fg2Brush, trim: false));
                bottomRow.Children.Add(new Border
                {
                    Background = p.S1Brush,
                    CornerRadius = new CornerRadius(8),
                    Padding = new Thickness(4, 2, 6, 2),
                    Margin = new Thickness(0, 0, 4, 4),
                    Child = bRow
                });
            }

            Border? linkBtn = null;
            linkBtn = Ui.AppleFilterChip("关联 Bot", false, () =>
            {
                if (linkBtn is not null) ShowLinkBotsPopup(linkBtn, ws, proj);
            }, compact: true);
            linkBtn.Margin = new Thickness(0, 0, 4, 4);
            bottomRow.Children.Add(linkBtn);

            if (srv.Config.IsLocalHost && Directory.Exists(proj.Path))
            {
                var openExp = Ui.AppleFilterChip("资源管理器", false, () =>
                {
                    try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{proj.Path}\"") { UseShellExecute = true }); } catch { }
                }, compact: true);
                openExp.Margin = new Thickness(0, 0, 4, 4);
                bottomRow.Children.Add(openExp);
            }
            st.Children.Add(bottomRow);

            var card = new Border
            {
                Background = p.CardBrush,
                BorderBrush = proj.Id == ws.Agy.SelectedProjectId ? p.LineStrongBrush : p.LineBrush,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(10, 8, 10, 8),
                Margin = new Thickness(0, 0, 0, 8),
                Cursor = Cursors.Hand,
                Child = st
            };
            card.MouseLeftButtonUp += (_, e) =>
            {
                e.Handled = true;
                ws.Agy.SelectProject(proj.Id);
                _model.SetRightCodingTab(RightCodingTab.FileTree);
            };
            _body.Children.Add(card);
        }
    }

    private void ShowLinkBotsPopup(UIElement anchor, HostWorkspaceStore ws, AgyProject proj)
    {
        var p = ThemeManager.Current;
        var root = new StackPanel { Width = 230 };
        root.Children.Add(Ui.Label($"关联到「{proj.Name}」的 Bot", 11.5, FontWeights.SemiBold, p.Fg2Brush));
        root.Children.Add(new Border { Height = 6 });
        foreach (var bot in ws.LocalBots)
        {
            bool linked = ws.IsBotLinked(bot.Id, proj.Id);
            var row = new Grid { Margin = new Thickness(4, 4, 4, 4) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            row.Children.Add(AvatarWidgets.BotAvatar(bot, 20));
            var nm = Ui.Label(bot.Name, 12, FontWeights.Normal, p.FgBrush);
            Grid.SetColumn(nm, 2);
            row.Children.Add(nm);
            var bid = bot.Id;
            var sw = Ui.MonochromeSwitch(linked, next => _ = ws.SetBotProjectLinkAsync(bid, proj.Id, next));
            Grid.SetColumn(sw, 3);
            row.Children.Add(sw);
            root.Children.Add(row);
        }
        var popup = Ui.CreatePopup(anchor, root, PlacementMode.Bottom);
        popup.IsOpen = true;
    }
}
