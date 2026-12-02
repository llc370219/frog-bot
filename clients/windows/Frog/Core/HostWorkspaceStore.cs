namespace Frog.Core;

/// <summary>
/// 单台 frog 主机的 Windows 工作台数据层：
/// 统一托管日程（Bot 自动化 + 个人日历）、Bot 工作区关联（项目 / Agent / Bot 互联）、
/// 用量额度以及项目目录树缓存，为右侧栏与 Obsidian 2D 链路图谱提供实时数据。
/// </summary>
public sealed class HostWorkspaceStore
{
    public ServerEntry Server { get; }
    public AgyStore Agy { get; }

    public List<AggregatedSchedule> BotSchedules { get; private set; } = new();
    public List<PersonalCalendarEvent> PersonalEvents { get; private set; } = new();
    public Dictionary<string, BotWorkspaceConfig> WorkspaceConfigs { get; private set; } = new();
    public List<UsageSummaryItem> UsageItems { get; private set; } = new();
    public Dictionary<string, List<AgyFileEntry>> FileTrees { get; } = new();

    public bool LoadingSchedules { get; private set; }
    public bool LoadingUsage { get; private set; }
    public string? LastError { get; private set; }

    public event Action? Changed;

    public HostWorkspaceStore(ServerEntry server, AgyStore agy)
    {
        Server = server;
        Agy = agy;
        Agy.Changed += () => Changed?.Invoke();
    }

    public ServerClient Client => Server.Client;

    public List<BotProfile> LocalBots =>
        Server.Devices.FirstOrDefault(d => d.Id == "local")?.Bots
        ?? Server.Devices.FirstOrDefault()?.Bots
        ?? new List<BotProfile>();

    public async Task RefreshAllAsync()
    {
        if (!Server.IsOnline) return;
        await Task.WhenAll(
            Agy.LoadAllAsync(),
            RefreshSchedulesAsync(),
            RefreshWorkspaceConfigsAsync(),
            RefreshUsageAsync()
        );
    }

    public async Task RefreshWorkspaceAsync()
    {
        if (!Server.IsOnline) return;
        await Task.WhenAll(Agy.LoadAllAsync(), RefreshWorkspaceConfigsAsync());
    }

    // MARK: - 目录树缓存

    public List<AgyFileEntry>? CachedFiles(string projectId, string dir = "") =>
        FileTrees.GetValueOrDefault($"{projectId}|{dir}");

    public async Task<List<AgyFileEntry>> LoadAndCacheFilesAsync(string projectId, string dir = "")
    {
        var fresh = await Agy.LoadFilesAsync(projectId, dir);
        FileTrees[$"{projectId}|{dir}"] = fresh;
        Changed?.Invoke();
        return fresh;
    }

    // MARK: - 用量与额度

    public async Task RefreshUsageAsync()
    {
        LoadingUsage = true;
        Changed?.Invoke();
        try
        {
            var resp = await Client.GetAsync<UsageSummaryResponse>("/api/usage/summary");
            UsageItems = (resp?.Items ?? new()).Where(i => !i.IsPlaceholderUnavailable).ToList();
        }
        catch { }
        finally
        {
            LoadingUsage = false;
            Changed?.Invoke();
        }
    }

    // MARK: - Bot 工作区关联

    public async Task RefreshWorkspaceConfigsAsync()
    {
        try
        {
            var map = await Client.GetAsync<Dictionary<string, BotWorkspaceConfig>>("/api/workspace-configs");
            if (map is not null) WorkspaceConfigs = map;
            Changed?.Invoke();
        }
        catch { }
    }

    public List<(BotProfile Profile, bool Writable)> LinkedBots(string projectId)
    {
        var outList = new List<(BotProfile, bool)>();
        foreach (var bot in LocalBots)
        {
            if (WorkspaceConfigs.TryGetValue(bot.Id, out var cfg))
            {
                var link = cfg.LinkedProjects.FirstOrDefault(l => l.ProjectId == projectId);
                if (link is not null) outList.Add((bot, link.Writable));
            }
        }
        return outList;
    }

    public bool IsBotLinked(string botId, string projectId) =>
        WorkspaceConfigs.TryGetValue(botId, out var cfg) && cfg.LinkedProjects.Any(l => l.ProjectId == projectId);

    public async Task<BotWorkspaceConfig> SaveWorkspaceConfigAsync(string botId, BotWorkspaceConfig cfg)
    {
        WorkspaceConfigs.TryGetValue(botId, out var prev);
        WorkspaceConfigs[botId] = cfg;
        Changed?.Invoke();
        try
        {
            var saved = await Client.SendAsync<BotWorkspaceConfig>("POST", $"/api/bots/{Uri.EscapeDataString(botId)}/workspace-config", cfg);
            WorkspaceConfigs[botId] = saved;
            Changed?.Invoke();
            return saved;
        }
        catch
        {
            if (prev is not null) WorkspaceConfigs[botId] = prev;
            Changed?.Invoke();
            throw;
        }
    }

    public Task SetBotProjectLinkAsync(string botId, string projectId, bool linked, bool writable = true)
    {
        var cfg = WorkspaceConfigs.TryGetValue(botId, out var existing) ? existing.Clone() : new BotWorkspaceConfig();
        cfg.LinkedProjects.RemoveAll(l => l.ProjectId == projectId);
        if (linked) cfg.LinkedProjects.Add(new BotProjectLink { ProjectId = projectId, Writable = writable });
        return SaveWorkspaceConfigAsync(botId, cfg);
    }

    // MARK: - 日程（Bot 自动化 + 个人日历）

    public async Task RefreshSchedulesAsync()
    {
        LoadingSchedules = true;
        LastError = null;
        Changed?.Invoke();
        try
        {
            var bTask = FetchAllBotSchedulesAsync();
            var pTask = FetchPersonalEventsAsync();
            await Task.WhenAll(bTask, pTask);
            BotSchedules = bTask.Result;
            PersonalEvents = pTask.Result;
        }
        finally
        {
            LoadingSchedules = false;
            Changed?.Invoke();
        }
    }

    private async Task<List<AggregatedSchedule>> FetchAllBotSchedulesAsync()
    {
        try
        {
            return await Client.GetAsync<List<AggregatedSchedule>>("/api/schedules/all") ?? new();
        }
        catch (ApiException ex) when (ex.StatusCode == 404)
        {
            var merged = new List<AggregatedSchedule>();
            foreach (var bot in LocalBots)
            {
                try
                {
                    var list = await Client.GetAsync<List<Schedule>>($"/api/bots/{Uri.EscapeDataString(bot.Id)}/schedules") ?? new();
                    foreach (var s in list)
                    {
                        merged.Add(new AggregatedSchedule
                        {
                            Id = s.Id, BotId = bot.Id, BotName = bot.Name, BotAvatarSlot = bot.AvatarSlot,
                            Title = s.Title, Prompt = s.Prompt, Enabled = s.Enabled, Kind = s.Kind,
                            Timezone = s.Timezone, Hour = s.Hour, Minute = s.Minute, Weekdays = s.Weekdays,
                            NextRunLocal = s.NextRunLocal, LastRunLocal = s.LastRunLocal,
                            LastStatus = s.LastStatus, AtLocal = s.AtLocal
                        });
                    }
                }
                catch { }
            }
            return merged;
        }
        catch (Exception ex)
        {
            LastError = ex.Message;
            return BotSchedules;
        }
    }

    private async Task<List<PersonalCalendarEvent>> FetchPersonalEventsAsync()
    {
        try { return await Client.GetAsync<List<PersonalCalendarEvent>>("/api/calendar/events") ?? new(); }
        catch (ApiException ex) when (ex.StatusCode == 404) { return new(); }
        catch { return PersonalEvents; }
    }

    public async Task ToggleBotScheduleAsync(string botId, string scheduleId, bool enabled)
    {
        var item = BotSchedules.FirstOrDefault(s => s.Id == scheduleId && s.BotId == botId);
        if (item is not null) item.Enabled = enabled;
        Changed?.Invoke();
        var action = enabled ? "resume" : "pause";
        try
        {
            await Client.PostJsonAsync($"/api/bots/{Uri.EscapeDataString(botId)}/schedules/{Uri.EscapeDataString(scheduleId)}/{action}");
            await RefreshSchedulesAsync();
        }
        catch
        {
            if (item is not null) item.Enabled = !enabled;
            Changed?.Invoke();
            throw;
        }
    }

    public async Task RunBotScheduleNowAsync(string botId, string scheduleId)
    {
        await Client.PostJsonAsync($"/api/bots/{Uri.EscapeDataString(botId)}/schedules/{Uri.EscapeDataString(scheduleId)}/run");
        await RefreshSchedulesAsync();
    }

    public async Task CreateBotScheduleAsync(string botId, ScheduleDraftPayload draft)
    {
        await Client.SendAsync<Schedule>("POST", $"/api/bots/{Uri.EscapeDataString(botId)}/schedules", draft);
        await RefreshSchedulesAsync();
    }

    public async Task UpdateBotScheduleAsync(string botId, string scheduleId, ScheduleDraftPayload draft)
    {
        await Client.SendAsync<Schedule>("PUT", $"/api/bots/{Uri.EscapeDataString(botId)}/schedules/{Uri.EscapeDataString(scheduleId)}", draft);
        await RefreshSchedulesAsync();
    }

    public async Task DeleteBotScheduleAsync(string botId, string scheduleId)
    {
        await Client.PostJsonAsync($"/api/bots/{Uri.EscapeDataString(botId)}/schedules/{Uri.EscapeDataString(scheduleId)}/delete");
        BotSchedules.RemoveAll(s => s.Id == scheduleId && s.BotId == botId);
        Changed?.Invoke();
    }

    public async Task CreatePersonalEventAsync(PersonalCalendarEvent ev)
    {
        var created = await Client.SendAsync<PersonalCalendarEvent>("POST", "/api/calendar/events", ev);
        PersonalEvents.Add(created);
        await RefreshSchedulesAsync();
    }

    public async Task UpdatePersonalEventAsync(PersonalCalendarEvent ev)
    {
        var updated = await Client.SendAsync<PersonalCalendarEvent>("PUT", $"/api/calendar/events/{Uri.EscapeDataString(ev.Id)}", ev);
        int idx = PersonalEvents.FindIndex(e => e.Id == updated.Id);
        if (idx >= 0) PersonalEvents[idx] = updated;
        await RefreshSchedulesAsync();
    }

    public async Task DeletePersonalEventAsync(string id)
    {
        await Client.PostJsonAsync($"/api/calendar/events/{Uri.EscapeDataString(id)}", method: "DELETE");
        PersonalEvents.RemoveAll(e => e.Id == id);
        Changed?.Invoke();
    }
}
