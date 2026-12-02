using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Frog.Core;

public enum ServerStatus { Connecting, Online, NeedsLogin, Offline }

public enum WorkspaceMode { Bot, Coding }

public enum RightCodingTab { FileTree, Projects }

public enum ThemePreference { System, Light, Dark }

public sealed record NavHistoryEntry(WorkspaceMode Mode, BotRef? Bot, CodingSelection? Coding);

public sealed class ServerEntry
{
    public Guid Id => Config.Id;
    public ServerConfig Config { get; private set; }
    public ServerClient Client { get; }
    public GatewayClient Gateway { get; } = new();

    public ServerStatus Status { get; set; } = ServerStatus.Connecting;
    public string? ErrorMessage { get; set; }
    public List<DeviceGroup> Devices { get; set; } = new();
    public bool AuthEnabled { get; set; }

    public string Name => string.IsNullOrWhiteSpace(Config.Name) ? (Config.BaseUri?.Host ?? Config.Url) : Config.Name;
    public bool IsOnline => Status == ServerStatus.Online;

    public event Action? Changed;

    public ServerEntry(ServerConfig config)
    {
        Config = config;
        Client = new ServerClient(config);
        Gateway.Changed += () => Changed?.Invoke();
    }

    public void UpdateConfig(ServerConfig next)
    {
        Config = next;
        Client.UpdateConfig(next);
        Changed?.Invoke();
    }

    public void MarkNeedsLogin()
    {
        Status = ServerStatus.NeedsLogin;
        Changed?.Invoke();
    }

    public void NotifyChanged() => Changed?.Invoke();
}

internal sealed class PersistedConfig
{
    [JsonPropertyName("servers")] public List<ServerConfig> Servers { get; set; } = new();
    [JsonPropertyName("selectedBot")] public string? SelectedBot { get; set; }
    [JsonPropertyName("activeServerId")] public Guid? ActiveServerId { get; set; }
    [JsonPropertyName("pinnedBots")] public List<string> PinnedBots { get; set; } = new();
    [JsonPropertyName("workspaceMode")] public string WorkspaceMode { get; set; } = "bot";
    [JsonPropertyName("rightCodingTab")] public string RightCodingTab { get; set; } = "fileTree";
    [JsonPropertyName("leftSidebarVisible")] public bool LeftSidebarVisible { get; set; } = true;
    [JsonPropertyName("rightSidebarVisible")] public bool RightSidebarVisible { get; set; } = true;
    [JsonPropertyName("theme")] public string Theme { get; set; } = "system";
    [JsonPropertyName("notifyReply")] public bool NotifyReply { get; set; } = true;
    [JsonPropertyName("notifyTask")] public bool NotifyTask { get; set; } = true;
    [JsonPropertyName("notifyApproval")] public bool NotifyApproval { get; set; } = true;
    [JsonPropertyName("relayEnabled")] public bool RelayEnabled { get; set; }
    [JsonPropertyName("relayOffServers")] public List<string> RelayOffServers { get; set; } = new();
    [JsonPropertyName("relayOffBots")] public List<string> RelayOffBots { get; set; } = new();
    [JsonPropertyName("relayClientId")] public string? RelayClientId { get; set; }
}

/// <summary>
/// Windows 原生客户端全局状态中心：
/// 托管服务器列表、本机 127.0.0.1:8080-8089 自动发现、Bot/Coding 实时会话、
/// 工作台日程/项目/文件树、前进后退导航历史、置顶与未读数。
/// </summary>
public sealed class AppModel
{
    public List<ServerEntry> Servers { get; } = new();
    public Guid? ActiveServerId { get; private set; }
    public WorkspaceMode Mode { get; private set; } = WorkspaceMode.Bot;
    public RightCodingTab CodingTab { get; private set; } = RightCodingTab.FileTree;
    public BotRef? BotSelection { get; private set; }
    public CodingSelection? CodingSelection { get; private set; }

    public bool LeftSidebarVisible { get; set; } = true;
    public bool RightSidebarVisible { get; set; } = true;
    public ThemePreference Theme { get; set; } = ThemePreference.System;
    public bool NotifyReply { get; set; } = true;
    public bool NotifyTask { get; set; } = true;
    public bool NotifyApproval { get; set; } = true;

    public HashSet<string> PinnedBots { get; } = new();
    public Dictionary<string, int> UnreadCounts { get; } = new();
    public RelayManager Relay { get; }

    public event Action? StateChanged;
    public event Action<string, string>? ToastRequested;

    private readonly Dictionary<string, BotSession> _botSessions = new();
    private readonly Dictionary<Guid, AgyStore> _agyStores = new();
    private readonly Dictionary<string, AgyChatSession> _agyChatSessions = new();
    private readonly Dictionary<Guid, HostWorkspaceStore> _workspaces = new();
    private readonly Dictionary<Guid, CancellationTokenSource> _pollLoops = new();

    private readonly List<NavHistoryEntry> _navHistory = new();
    private int _navIndex = -1;
    private bool _navigatingHistory;

    private CancellationTokenSource? _discoveryCts;
    private static string ConfigPath => Path.Combine(FrogDataPaths.AppDataDir, "config.json");

    public AppModel()
    {
        var saved = LoadPersistedConfig();
        Theme = saved.Theme switch
        {
            "light" => ThemePreference.Light,
            "dark" => ThemePreference.Dark,
            _ => ThemePreference.System
        };
        Mode = saved.WorkspaceMode == "coding" ? WorkspaceMode.Coding : WorkspaceMode.Bot;
        CodingTab = saved.RightCodingTab == "projects" ? RightCodingTab.Projects : RightCodingTab.FileTree;
        LeftSidebarVisible = saved.LeftSidebarVisible;
        RightSidebarVisible = saved.RightSidebarVisible;
        NotifyReply = saved.NotifyReply;
        NotifyTask = saved.NotifyTask;
        NotifyApproval = saved.NotifyApproval;
        ActiveServerId = saved.ActiveServerId;
        BotSelection = BotRef.FromKey(saved.SelectedBot);
        foreach (var p in saved.PinnedBots) PinnedBots.Add(p);

        Relay = new RelayManager(saved.RelayEnabled, saved.RelayOffServers, saved.RelayOffBots, saved.RelayClientId);
        Relay.Changed += RaiseChanged;

        foreach (var sc in saved.Servers)
        {
            AddServerEntryInternal(sc, startPolling: false);
        }
        if (ActiveServerId is null && Servers.Count > 0)
            ActiveServerId = Servers[0].Id;

        Relay.Attach(this);
    }

    public ServerEntry? ActiveServer =>
        Servers.FirstOrDefault(s => s.Id == ActiveServerId)
        ?? Servers.FirstOrDefault(s => s.IsOnline)
        ?? Servers.FirstOrDefault();

    public bool CanGoBack => _navIndex > 0;
    public bool CanGoForward => _navIndex >= 0 && _navIndex < _navHistory.Count - 1;

    public void Start()
    {
        foreach (var s in Servers) StartPolling(s);
        StartLocalDiscovery();
    }

    public async Task ShutdownAsync()
    {
        _discoveryCts?.Cancel();
        foreach (var cts in _pollLoops.Values) { try { cts.Cancel(); } catch { } }
        foreach (var s in _botSessions.Values) s.Stop();
        foreach (var a in _agyChatSessions.Values) a.Stop();
        foreach (var srv in Servers) srv.Gateway.Disconnect();
        await Relay.ShutdownAsync();
        SaveConfig();
    }

    // MARK: - 导航与模式切换

    public void SetMode(WorkspaceMode mode)
    {
        if (Mode == mode) return;
        Mode = mode;
        if (mode == WorkspaceMode.Coding && ActiveServer is { } srv)
            _ = Workspace(srv).RefreshWorkspaceAsync();
        RecordHistory();
        SaveConfig();
        RaiseChanged();
    }

    public void SetRightCodingTab(RightCodingTab tab)
    {
        if (CodingTab == tab) return;
        CodingTab = tab;
        SaveConfig();
        RaiseChanged();
    }

    public void SelectServer(Guid serverId)
    {
        var srv = Servers.FirstOrDefault(s => s.Id == serverId);
        if (srv is null) return;
        ActiveServerId = srv.Id;
        if (BotSelection?.ServerId != srv.Id)
        {
            var firstBot = srv.Devices.SelectMany(d => d.Bots.Select(b => new BotRef(srv.Id, d.Id, b.Id))).FirstOrDefault();
            if (firstBot is not null) SelectBot(firstBot);
        }
        _ = Workspace(srv).RefreshAllAsync();
        SaveConfig();
        RaiseChanged();
    }

    public void SelectBot(BotRef botRef)
    {
        BotSelection = botRef;
        ActiveServerId = botRef.ServerId;
        Mode = WorkspaceMode.Bot;
        UnreadCounts.Remove(botRef.Key);
        Session(botRef)?.Start();
        RecordHistory();
        SaveConfig();
        RaiseChanged();
    }

    public void SelectCodingSession(Guid serverId, AgySessionSummary summary)
    {
        ActiveServerId = serverId;
        Mode = WorkspaceMode.Coding;
        CodingSelection = new CodingSelection(serverId, summary.ProjectId, summary.Id);
        var srv = Servers.FirstOrDefault(s => s.Id == serverId);
        if (srv is not null)
        {
            var chat = AgyChat(srv, summary.ProjectId, summary.Id, summary.Title, summary.Agent, summary.AgentName);
            chat.Start();
            Workspace(srv).Agy.SelectProject(summary.ProjectId);
        }
        RecordHistory();
        SaveConfig();
        RaiseChanged();
    }

    public void GoBack()
    {
        if (!CanGoBack) return;
        _navigatingHistory = true;
        try
        {
            _navIndex--;
            ApplyHistoryEntry(_navHistory[_navIndex]);
        }
        finally { _navigatingHistory = false; }
    }

    public void GoForward()
    {
        if (!CanGoForward) return;
        _navigatingHistory = true;
        try
        {
            _navIndex++;
            ApplyHistoryEntry(_navHistory[_navIndex]);
        }
        finally { _navigatingHistory = false; }
    }

    private void RecordHistory()
    {
        if (_navigatingHistory) return;
        var entry = new NavHistoryEntry(Mode, BotSelection, CodingSelection);
        if (_navIndex >= 0 && _navIndex < _navHistory.Count && _navHistory[_navIndex] == entry) return;
        if (_navIndex < _navHistory.Count - 1)
            _navHistory.RemoveRange(_navIndex + 1, _navHistory.Count - _navIndex - 1);
        _navHistory.Add(entry);
        if (_navHistory.Count > 50) _navHistory.RemoveAt(0);
        _navIndex = _navHistory.Count - 1;
    }

    private void ApplyHistoryEntry(NavHistoryEntry e)
    {
        Mode = e.Mode;
        if (e.Mode == WorkspaceMode.Bot && e.Bot is not null)
        {
            BotSelection = e.Bot;
            ActiveServerId = e.Bot.ServerId;
            UnreadCounts.Remove(e.Bot.Key);
            Session(e.Bot)?.Start();
        }
        else if (e.Mode == WorkspaceMode.Coding && e.Coding is not null)
        {
            CodingSelection = e.Coding;
            ActiveServerId = e.Coding.ServerId;
        }
        RaiseChanged();
    }

    public bool IsPinned(BotRef botRef) => PinnedBots.Contains(botRef.Key);

    public void TogglePin(BotRef botRef)
    {
        if (!PinnedBots.Add(botRef.Key)) PinnedBots.Remove(botRef.Key);
        SaveConfig();
        RaiseChanged();
    }

    // MARK: - Stores & Sessions

    public BotSession? Session(BotRef? botRef) =>
        botRef is null ? null : _botSessions.GetValueOrDefault(botRef.Key);

    public BotSession? ActiveBotSession => Session(BotSelection);

    public AgyStore Agy(ServerEntry server)
    {
        if (!_agyStores.TryGetValue(server.Id, out var store))
        {
            store = new AgyStore(server);
            store.Changed += RaiseChanged;
            _agyStores[server.Id] = store;
        }
        return store;
    }

    public HostWorkspaceStore Workspace(ServerEntry server)
    {
        if (!_workspaces.TryGetValue(server.Id, out var ws))
        {
            ws = new HostWorkspaceStore(server, Agy(server));
            ws.Changed += RaiseChanged;
            _workspaces[server.Id] = ws;
        }
        return ws;
    }

    public AgyChatSession AgyChat(ServerEntry server, string projectId, string sessionId, string initialTitle = "新对话", string? agent = null, string? agentName = null)
    {
        var key = $"{server.Id:D}|{sessionId}";
        if (!_agyChatSessions.TryGetValue(key, out var chat))
        {
            chat = new AgyChatSession(server, sessionId, projectId, initialTitle, agent, agentName);
            chat.Changed += RaiseChanged;
            _agyChatSessions[key] = chat;
        }
        return chat;
    }

    public AgyChatSession? ActiveCodingSession
    {
        get
        {
            if (CodingSelection is null) return null;
            var srv = Servers.FirstOrDefault(s => s.Id == CodingSelection.ServerId);
            if (srv is null) return null;
            return AgyChat(srv, CodingSelection.ProjectId, CodingSelection.SessionId);
        }
    }

    // MARK: - 服务器增删改与轮询

    public ServerEntry AddServer(ServerConfig config)
    {
        var entry = AddServerEntryInternal(config, startPolling: true);
        ActiveServerId = entry.Id;
        SaveConfig();
        RaiseChanged();
        return entry;
    }

    public void RemoveServer(ServerEntry entry)
    {
        Relay.Forget(entry);
        if (_pollLoops.Remove(entry.Id, out var cts)) { try { cts.Cancel(); } catch { } cts.Dispose(); }
        entry.Gateway.Disconnect();
        entry.Client.Dispose();

        foreach (var k in _botSessions.Keys.Where(k => k.StartsWith(entry.Id.ToString("D") + "|", StringComparison.Ordinal)).ToList())
        {
            _botSessions[k].Stop();
            _botSessions.Remove(k);
        }
        foreach (var k in _agyChatSessions.Keys.Where(k => k.StartsWith(entry.Id.ToString("D") + "|", StringComparison.Ordinal)).ToList())
        {
            _agyChatSessions[k].Stop();
            _agyChatSessions.Remove(k);
        }
        _agyStores.Remove(entry.Id);
        _workspaces.Remove(entry.Id);
        Servers.Remove(entry);
        SessionVault.Set(entry.Id, null);

        if (BotSelection?.ServerId == entry.Id) BotSelection = null;
        if (CodingSelection?.ServerId == entry.Id) CodingSelection = null;
        if (ActiveServerId == entry.Id) ActiveServerId = Servers.FirstOrDefault()?.Id;

        SaveConfig();
        RaiseChanged();
    }

    private ServerEntry AddServerEntryInternal(ServerConfig config, bool startPolling)
    {
        var entry = new ServerEntry(config);
        entry.Changed += RaiseChanged;
        Servers.Add(entry);
        if (startPolling) StartPolling(entry);
        return entry;
    }

    private void StartPolling(ServerEntry entry)
    {
        if (_pollLoops.ContainsKey(entry.Id)) return;
        var cts = new CancellationTokenSource();
        _pollLoops[entry.Id] = cts;
        _ = Task.Run(() => PollLoopAsync(entry, cts.Token));
    }

    private async Task PollLoopAsync(ServerEntry entry, CancellationToken ct)
    {
        bool didInitialWorkspace = false;
        while (!ct.IsCancellationRequested)
        {
            await RefreshServerAsync(entry, ct);
            if (entry.IsOnline && !didInitialWorkspace)
            {
                didInitialWorkspace = true;
                entry.Gateway.Attach(entry);
                _ = Workspace(entry).RefreshAllAsync();
            }
            try { await Task.Delay(10_000, ct); } catch { return; }
        }
    }

    public async Task RefreshServerAsync(ServerEntry entry, CancellationToken ct = default)
    {
        try
        {
            var auth = await entry.Client.AuthMeAsync(ct);
            entry.AuthEnabled = auth.Enabled;
            if (auth.Enabled && auth.Authenticated != true)
            {
                entry.Status = ServerStatus.NeedsLogin;
                entry.ErrorMessage = "需要登录";
                RaiseChanged();
                return;
            }

            List<DeviceGroup> groups;
            try
            {
                groups = await entry.Client.GetAsync<List<DeviceGroup>>("/api/devices", timeout: TimeSpan.FromSeconds(10), ct: ct) ?? new();
            }
            catch (ApiException ex) when (ex.StatusCode == 404)
            {
                var bots = await entry.Client.GetAsync<List<BotProfile>>("/api/bots", timeout: TimeSpan.FromSeconds(10), ct: ct) ?? new();
                groups = [new DeviceGroup { Id = "local", Name = entry.Name, Online = true, Bots = bots }];
            }

            entry.Devices = groups;
            entry.Status = ServerStatus.Online;
            entry.ErrorMessage = null;

            SyncBotSessions(entry);
            Relay.Apply();
            RaiseChanged();
        }
        catch (ApiException ex) when (ex.Kind == ApiErrorKind.Unauthorized)
        {
            entry.Status = ServerStatus.NeedsLogin;
            entry.ErrorMessage = ex.Message;
            RaiseChanged();
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            entry.Status = ServerStatus.Offline;
            entry.ErrorMessage = ex.Message;
            RaiseChanged();
        }
    }

    private void SyncBotSessions(ServerEntry entry)
    {
        var seen = new HashSet<string>();
        foreach (var group in entry.Devices)
        {
            foreach (var bot in group.Bots)
            {
                var bref = new BotRef(entry.Id, group.Id, bot.Id);
                seen.Add(bref.Key);
                if (!_botSessions.TryGetValue(bref.Key, out var sess))
                {
                    sess = new BotSession(bref, bot, group.Name, entry);
                    sess.Changed += RaiseChanged;
                    sess.NewsArrived += OnBotNews;
                    _botSessions[bref.Key] = sess;
                    sess.Start();
                }
                else
                {
                    sess.Profile = bot;
                    sess.DeviceName = group.Name;
                    sess.Start();
                }

                if (BotSelection is null && Mode == WorkspaceMode.Bot)
                {
                    BotSelection = bref;
                    ActiveServerId ??= entry.Id;
                }
            }
        }

        // 清理已删除的 Bot 会话
        var prefix = entry.Id.ToString("D") + "|";
        foreach (var k in _botSessions.Keys.Where(k => k.StartsWith(prefix, StringComparison.Ordinal) && !seen.Contains(k)).ToList())
        {
            _botSessions[k].Stop();
            _botSessions.Remove(k);
        }
    }

    private void OnBotNews(BotSession session, string text, NewsKind kind)
    {
        if (BotSelection != session.Ref || Mode != WorkspaceMode.Bot)
        {
            UnreadCounts[session.Ref.Key] = UnreadCounts.GetValueOrDefault(session.Ref.Key) + 1;
        }
        bool shouldNotify = kind switch
        {
            NewsKind.Reply => NotifyReply,
            NewsKind.Task => NotifyTask,
            NewsKind.Approval => NotifyApproval,
            _ => false
        };
        if (shouldNotify)
            ToastRequested?.Invoke(session.Profile.Name, text);
        RaiseChanged();
    }

    // MARK: - 本机 127.0.0.1:8080-8089 自动发现

    private void StartLocalDiscovery()
    {
        _discoveryCts = new CancellationTokenSource();
        var ct = _discoveryCts.Token;
        _ = Task.Run(async () =>
        {
            await DiscoverLocalOnceAsync(ct);
            while (!ct.IsCancellationRequested)
            {
                try { await Task.Delay(15_000, ct); } catch { return; }
                await DiscoverLocalOnceAsync(ct);
            }
        });
    }

    public async Task<bool> DiscoverLocalOnceAsync(CancellationToken ct = default)
    {
        bool foundAny = false;
        for (int port = 8080; port <= 8089; port++)
        {
            if (ct.IsCancellationRequested) return foundAny;
            var url = $"http://127.0.0.1:{port}";
            if (Servers.Any(s => !s.Config.IsTunneled &&
                                 string.Equals(s.Config.Url.TrimEnd('/'), url, StringComparison.OrdinalIgnoreCase)))
                continue;

            var probeCfg = new ServerConfig { Id = Guid.NewGuid(), Name = "本机", Url = url, IsLocalHost = true };
            using var probe = new ServerClient(probeCfg);
            if (await probe.HealthAsync(ct))
            {
                AddServer(probeCfg);
                foundAny = true;
                break;
            }
        }
        return foundAny;
    }

    // MARK: - Bot CRUD

    public async Task<BotProfile> CreateBotAsync(ServerEntry server, string name, string instructions, int? avatarSlot = null)
    {
        var body = new Dictionary<string, object?> { ["name"] = name, ["instructions"] = instructions };
        if (avatarSlot.HasValue) body["avatarSlot"] = avatarSlot.Value;
        var created = await server.Client.SendAsync<BotProfile>("POST", "/api/bots", body);
        await RefreshServerAsync(server);
        SelectBot(new BotRef(server.Id, "local", created.Id));
        return created;
    }

    public async Task UpdateBotAsync(ServerEntry server, string botId, string name, string instructions, int? avatarSlot = null)
    {
        var body = new Dictionary<string, object?> { ["name"] = name, ["instructions"] = instructions };
        if (avatarSlot.HasValue) body["avatarSlot"] = avatarSlot.Value;
        await server.Client.PostJsonAsync($"/api/bots/{Uri.EscapeDataString(botId)}", body, method: "PATCH");
        await RefreshServerAsync(server);
    }

    public async Task DeleteBotAsync(ServerEntry server, string botId)
    {
        await server.Client.PostJsonAsync($"/api/bots/{Uri.EscapeDataString(botId)}", method: "DELETE");
        await RefreshServerAsync(server);
    }

    // MARK: - 持久化

    private static PersistedConfig LoadPersistedConfig()
    {
        try
        {
            if (!File.Exists(ConfigPath)) return new PersistedConfig();
            var raw = File.ReadAllText(ConfigPath, Encoding.UTF8);
            return JsonSerializer.Deserialize<PersistedConfig>(raw, FrogJson.Options) ?? new PersistedConfig();
        }
        catch { return new PersistedConfig(); }
    }

    public void SaveConfig()
    {
        try
        {
            var cfg = new PersistedConfig
            {
                Servers = Servers.Select(s => s.Config).ToList(),
                SelectedBot = BotSelection?.Key,
                ActiveServerId = ActiveServerId,
                PinnedBots = PinnedBots.ToList(),
                WorkspaceMode = Mode == WorkspaceMode.Coding ? "coding" : "bot",
                RightCodingTab = CodingTab == RightCodingTab.Projects ? "projects" : "fileTree",
                LeftSidebarVisible = LeftSidebarVisible,
                RightSidebarVisible = RightSidebarVisible,
                Theme = Theme switch
                {
                    ThemePreference.Light => "light",
                    ThemePreference.Dark => "dark",
                    _ => "system"
                },
                NotifyReply = NotifyReply,
                NotifyTask = NotifyTask,
                NotifyApproval = NotifyApproval,
                RelayEnabled = Relay.Enabled,
                RelayOffServers = Relay.OffServers.ToList(),
                RelayOffBots = Relay.OffBots.ToList(),
                RelayClientId = Relay.ClientId
            };
            var tmp = ConfigPath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(cfg, new JsonSerializerOptions(FrogJson.Options) { WriteIndented = true }), Encoding.UTF8);
            File.Move(tmp, ConfigPath, overwrite: true);
        }
        catch { }
    }

    public void RaiseChanged() => StateChanged?.Invoke();
}
