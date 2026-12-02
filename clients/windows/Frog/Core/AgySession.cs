using System.Text.Json;

namespace Frog.Core;

/// <summary>
/// 单台服务器的 Coding 项目与会话仓库（直连 Antigravity / Claude Code / Codex / Gemini / OpenCode / Grok / Pi）。
/// </summary>
public sealed class AgyStore
{
    public const string AllProjectsId = "all";
    public const string AllAgentsId = "all";

    public ServerEntry Server { get; }
    public AgyStatus? Status { get; private set; }
    public List<AgyProject> Projects { get; private set; } = new();
    public string SelectedProjectId { get; private set; } = AllProjectsId;
    public string SelectedAgentFilter { get; private set; } = "";
    public List<AgySessionSummary> Sessions { get; private set; } = new();
    public bool Loading { get; private set; }
    public string? Error { get; private set; }

    public event Action? Changed;

    public AgyStore(ServerEntry server)
    {
        Server = server;
    }

    public ServerClient Client => Server.Client;
    public bool IsAllProjects => string.IsNullOrEmpty(SelectedProjectId) || SelectedProjectId == AllProjectsId;
    public AgyProject? ActiveProject => IsAllProjects ? null : Projects.FirstOrDefault(p => p.Id == SelectedProjectId);
    public AgyProject? DefaultTargetProject => ActiveProject ?? Projects.FirstOrDefault();
    public List<AgyAgentCli> InstalledAgents => (Status?.Agents ?? new List<AgyAgentCli>()).Where(a => a.Installed).ToList();
    public string ActiveAgentId => Status?.DefaultAgent ?? InstalledAgents.FirstOrDefault()?.Id ?? "agy";

    public string EffectiveAgentFilter
    {
        get
        {
            if (SelectedAgentFilter == AllAgentsId) return AllAgentsId;
            if (!string.IsNullOrEmpty(SelectedAgentFilter)) return SelectedAgentFilter;
            return ActiveAgentId;
        }
    }

    public List<AgySessionSummary> FilteredSessions
    {
        get
        {
            var filter = EffectiveAgentFilter.ToLowerInvariant();
            if (filter == AllAgentsId) return Sessions;
            return Sessions.Where(s =>
            {
                var ag = (string.IsNullOrEmpty(s.Agent) ? "agy" : s.Agent).ToLowerInvariant();
                return ag == filter;
            }).ToList();
        }
    }

    public void SetAgentFilter(string id)
    {
        SelectedAgentFilter = id;
        Changed?.Invoke();
    }

    public void SelectProject(string id)
    {
        SelectedProjectId = string.IsNullOrEmpty(id) ? AllProjectsId : id;
        Changed?.Invoke();
    }

    public async Task SelectAgentAsync(string agentId)
    {
        SetAgentFilter(agentId);
        try
        {
            Status = await Client.SendAsync<AgyStatus>("POST", "/api/agy/agent", new { agent = agentId });
            Error = null;
        }
        catch (OperationCanceledException) { return; }
        catch (Exception ex) { Error = ex.Message; }
        Changed?.Invoke();
    }

    public async Task LoadAllAsync()
    {
        Loading = true;
        Error = null;
        Changed?.Invoke();
        try
        {
            var stTask = Client.GetAsync<AgyStatus>("/api/agy/status");
            var prTask = Client.GetAsync<List<AgyProject>>("/api/agy/projects");
            await Task.WhenAll(stTask, prTask);
            Status = stTask.Result;
            Projects = prTask.Result ?? new();
            if (!IsAllProjects && Projects.All(p => p.Id != SelectedProjectId))
                SelectedProjectId = AllProjectsId;
            var pid = IsAllProjects ? AllProjectsId : (ActiveProject?.Id ?? AllProjectsId);
            try
            {
                Sessions = await Client.GetAsync<List<AgySessionSummary>>("/api/agy/sessions", [("project_id", pid)]) ?? new();
            }
            catch { }
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { Error = ex.Message; }
        finally
        {
            Loading = false;
            Changed?.Invoke();
        }
    }

    public async Task RefreshSessionsAsync()
    {
        var pid = IsAllProjects ? AllProjectsId : (ActiveProject?.Id ?? AllProjectsId);
        try
        {
            Sessions = await Client.GetAsync<List<AgySessionSummary>>("/api/agy/sessions", [("project_id", pid)]) ?? new();
            Error = null;
        }
        catch (OperationCanceledException) { return; }
        catch (Exception ex) { Error = ex.Message; }
        Changed?.Invoke();
    }

    public async Task<AgyProject> CreateProjectAsync(string name, string path)
    {
        var p = await Client.SendAsync<AgyProject>("POST", "/api/agy/projects", new { name, path });
        if (Projects.All(x => x.Id != p.Id)) Projects.Add(p);
        SelectProject(p.Id);
        await RefreshSessionsAsync();
        return p;
    }

    public async Task DeleteProjectAsync(AgyProject p, bool deleteFiles)
    {
        var q = deleteFiles ? new[] { ("delete_files", "1") } : null;
        await Client.PostJsonAsync($"/api/agy/projects/{Uri.EscapeDataString(p.Id)}", method: "DELETE", query: q);
        Projects.RemoveAll(x => x.Id == p.Id);
        if (SelectedProjectId == p.Id) SelectProject(AllProjectsId);
        await RefreshSessionsAsync();
    }

    public async Task<AgySessionSummary> CreateSessionAsync(string? projectId = null, string mode = "", string model = "", string agent = "")
    {
        var pid = !string.IsNullOrEmpty(projectId) ? projectId : DefaultTargetProject?.Id;
        if (string.IsNullOrEmpty(pid))
            throw new ApiException(ApiErrorKind.Invalid, "请先新建或关联一个项目文件夹");

        var targetAgent = string.IsNullOrEmpty(agent) ? ActiveAgentId : agent;
        var res = await Client.PostJsonAsync("/api/agy/sessions", new
        {
            project_id = pid,
            agent = targetAgent,
            mode,
            model
        });
        var s = res.Prop("session");
        var summary = new AgySessionSummary
        {
            Id = s.Prop("id").Str(),
            ProjectId = s.Prop("project_id").Str(),
            Cwd = s.Prop("cwd").Str(),
            Agent = s.Prop("agent").StrOrNull(),
            AgentName = s.Prop("agent_name").StrOrNull(),
            Title = string.IsNullOrEmpty(s.Prop("title").Str()) ? "新对话" : s.Prop("title").Str(),
            Mode = string.IsNullOrEmpty(s.Prop("mode").Str()) ? "auto" : s.Prop("mode").Str(),
            Model = s.Prop("model").StrOrNull(),
            ThinkingDepth = s.Prop("thinking_depth").StrOrNull(),
            FastMode = s.Prop("fast_mode").ValueKind is JsonValueKind.True or JsonValueKind.False ? s.Prop("fast_mode").Bool() : null,
            Busy = s.Prop("busy").Bool(),
            PendingPermissions = s.Prop("pending_permissions").IntOrNull() ?? 0,
            QueuedCount = s.Prop("queued_count").IntOrNull(),
            UpdatedAt = s.Prop("updated_at").Str()
        };
        Sessions.RemoveAll(x => x.Id == summary.Id);
        Sessions.Insert(0, summary);
        Changed?.Invoke();
        return summary;
    }

    public async Task DeleteSessionAsync(string id)
    {
        await Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(id)}", method: "DELETE");
        Sessions.RemoveAll(x => x.Id == id);
        Changed?.Invoke();
    }

    public async Task<List<AgyFileEntry>> LoadFilesAsync(string projectId, string dir = "")
    {
        var q = string.IsNullOrEmpty(dir) ? null : new[] { ("dir", dir) };
        var list = await Client.GetAsync<List<AgyFileEntry>>($"/api/agy/projects/{Uri.EscapeDataString(projectId)}/files", q);
        return list ?? new();
    }

    public Task<byte[]> ReadFileAsync(string projectId, string path) =>
        Client.DataAsync($"/api/agy/projects/{Uri.EscapeDataString(projectId)}/files", [("path", path)]);
}

/// <summary>
/// 单个 Coding 对话的实时 SSE 会话。
/// </summary>
public sealed class AgyChatSession
{
    public ServerEntry Server { get; }
    public string SessionId { get; }
    public string ProjectId { get; }

    public string Title { get; private set; }
    public string Cwd { get; private set; } = "";
    public string Agent { get; private set; } = "";
    public string AgentName { get; private set; } = "";
    public string Mode { get; private set; } = "auto";
    public string Model { get; private set; } = "";
    public bool Busy { get; private set; }
    public bool Ready { get; private set; }
    public bool Connected { get; private set; }

    public List<AgyMessage> Messages { get; private set; } = new();
    public List<AgyPermission> Permissions { get; private set; } = new();
    public List<AgyQueuedPrompt> Queue { get; private set; } = new();
    public string Streaming { get; private set; } = "";
    public string Thinking { get; private set; } = "";
    public double ThinkStart { get; private set; }
    public double ThinkEnd { get; private set; }
    public List<AgyToolCall> LiveTools { get; private set; } = new();
    public int UsedTokens { get; private set; }
    public int MaxTokens { get; private set; }
    public List<AgyModeOption> Modes { get; private set; } = new();
    public List<AgyModelOption> Models { get; private set; } = new();
    public List<AgyCommandOption> Commands { get; private set; } = new();
    public string Draft { get; set; } = "";

    public event Action? Changed;
    private CancellationTokenSource? _streamCts;
    private readonly object _sync = new();

    public AgyChatSession(ServerEntry server, string sessionId, string projectId, string initialTitle, string? agent = null, string? agentName = null)
    {
        Server = server;
        SessionId = sessionId;
        ProjectId = projectId;
        Title = string.IsNullOrEmpty(initialTitle) ? "新对话" : initialTitle;
        Agent = agent ?? "";
        AgentName = agentName ?? "";
    }

    public ServerClient Client => Server.Client;
    public List<AgyPermission> PendingPermissions { get { lock (_sync) return Permissions.Where(p => p.Status == "pending").ToList(); } }

    public void Start()
    {
        if (_streamCts is not null) return;
        _streamCts = new CancellationTokenSource();
        var ct = _streamCts.Token;
        _ = Task.Run(() => RunLoopAsync(ct));
    }

    public void Stop()
    {
        var cts = Interlocked.Exchange(ref _streamCts, null);
        if (cts is not null)
        {
            try { cts.Cancel(); } catch { }
            cts.Dispose();
        }
        Connected = false;
        Changed?.Invoke();
    }

    private async Task RunLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            bool unauth = await StreamOnceAsync(ct);
            if (ct.IsCancellationRequested) return;
            Connected = false;
            Changed?.Invoke();
            if (unauth)
            {
                _streamCts = null;
                Server.MarkNeedsLogin();
                return;
            }
            try { await Task.Delay(2000, ct); } catch { return; }
        }
    }

    private async Task<bool> StreamOnceAsync(CancellationToken ct)
    {
        try
        {
            var path = $"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/stream";
            var (status, lines) = await Client.StreamLinesAsync(path, [("project_id", ProjectId)], ct);
            if (status == 401) return true;
            if (status != 200) return false;

            Connected = true;
            Changed?.Invoke();

            await foreach (var line in lines.WithCancellation(ct))
            {
                if (!line.StartsWith("data:", StringComparison.Ordinal)) continue;
                var payload = line.Length > 5 && line[5] == ' ' ? line[6..] : line[5..];
                var ev = FrogJson.TryParse(payload);
                if (!ev.HasValue) continue;
                lock (_sync) ApplyLocked(ev.Value);
                Changed?.Invoke();
            }
        }
        catch { }
        return false;
    }

    private void ApplyLocked(JsonElement ev)
    {
        var d = ev.Prop("data");
        switch (ev.Prop("kind").Str())
        {
            case "snapshot":
                Ready = true;
                Connected = true;
                var s = d.Prop("session");
                if (!string.IsNullOrEmpty(s.Prop("title").Str())) Title = s.Prop("title").Str();
                Cwd = s.Prop("cwd").Str();
                if (!string.IsNullOrEmpty(s.Prop("agent").Str())) Agent = s.Prop("agent").Str();
                if (!string.IsNullOrEmpty(s.Prop("agent_name").Str())) AgentName = s.Prop("agent_name").Str();
                if (!string.IsNullOrEmpty(s.Prop("mode").Str())) Mode = s.Prop("mode").Str();
                Model = s.Prop("model").Str();
                Busy = s.Prop("busy").Bool();
                Messages = d.Prop("messages").ArrayItems().Select(x => new AgyMessage(x)).ToList();
                Permissions = d.Prop("permissions").ArrayItems().Select(x => new AgyPermission(x)).ToList();
                Queue = d.Prop("queue").ArrayItems().Select(x => new AgyQueuedPrompt(x)).ToList();
                Streaming = d.Prop("streaming").Str();
                Thinking = d.Prop("thinking").Str();
                ThinkStart = d.Prop("think_start").DoubleOrNull() ?? 0;
                ThinkEnd = d.Prop("think_end").DoubleOrNull() ?? 0;
                LiveTools = d.Prop("live_tools").ArrayItems().Select(x => new AgyToolCall(x)).ToList();
                UsedTokens = d.Prop("used_tokens").IntOrNull() ?? 0;
                MaxTokens = d.Prop("max_tokens").IntOrNull() ?? 0;
                var mds = d.Prop("modes").ArrayItems().Select(x => new AgyModeOption
                {
                    Id = x.Prop("id").Str(),
                    Name = x.Prop("name").Str(),
                    Description = x.Prop("description").StrOrNull()
                }).ToList();
                if (mds.Count > 0) Modes = mds;
                var mls = d.Prop("models").ArrayItems().Select(x => new AgyModelOption
                {
                    Id = x.Prop("id").Str(),
                    Name = x.Prop("name").Str()
                }).ToList();
                if (mls.Count > 0) Models = mls;
                var cmds = d.Prop("commands").ArrayItems().Select(x => new AgyCommandOption
                {
                    Name = x.Prop("name").Str(),
                    Description = x.Prop("description").StrOrNull(),
                    InputHint = x.Prop("input_hint").StrOrNull()
                }).ToList();
                if (cmds.Count > 0) Commands = cmds;
                break;

            case "queue.update":
                Queue = d.ArrayItems().Select(x => new AgyQueuedPrompt(x)).ToList();
                break;

            case "commands":
                Commands = d.ArrayItems().Select(x => new AgyCommandOption
                {
                    Name = x.Prop("name").Str(),
                    Description = x.Prop("description").StrOrNull(),
                    InputHint = x.Prop("input_hint").StrOrNull()
                }).ToList();
                break;

            case "message":
                var m = new AgyMessage(d);
                if (Messages.All(x => x.Id != m.Id)) Messages.Add(m);
                if (m.Role == "assistant")
                {
                    Streaming = ""; Thinking = ""; ThinkStart = 0; ThinkEnd = 0; LiveTools.Clear();
                }
                break;

            case "thinking.delta":
                if (ThinkStart == 0) ThinkStart = Stamp.Now;
                ThinkEnd = 0;
                Thinking += d.Prop("text").Str();
                break;

            case "text.delta":
                if (ThinkStart > 0 && ThinkEnd == 0) ThinkEnd = Stamp.Now;
                Streaming += d.Prop("text").Str();
                break;

            case "tool.upsert":
                if (ThinkStart > 0 && ThinkEnd == 0) ThinkEnd = Stamp.Now;
                var tc = new AgyToolCall(d);
                int ti = LiveTools.FindIndex(x => x.Id == tc.Id);
                if (ti >= 0) LiveTools[ti] = tc;
                else LiveTools.Add(tc);
                break;

            case "permission.upsert":
                var pr = new AgyPermission(d);
                int pi = Permissions.FindIndex(x => x.Id == pr.Id);
                if (pi >= 0) Permissions[pi] = pr;
                else Permissions.Add(pr);
                break;

            case "status":
                Busy = d.Prop("busy").Bool();
                var nt = d.Prop("title").StrOrNull();
                if (!string.IsNullOrEmpty(nt)) Title = nt;
                break;

            case "session.meta":
                var sm = d.Prop("session");
                if (!string.IsNullOrEmpty(sm.Prop("title").Str())) Title = sm.Prop("title").Str();
                if (!string.IsNullOrEmpty(sm.Prop("mode").Str())) Mode = sm.Prop("mode").Str();
                if (!string.IsNullOrEmpty(sm.Prop("model").Str())) Model = sm.Prop("model").Str();
                if (d.Prop("used_tokens").IntOrNull() is > 0 and var ut) UsedTokens = ut;
                if (d.Prop("max_tokens").IntOrNull() is > 0 and var mt) MaxTokens = mt;
                break;

            case "turn.done":
                Busy = d.Prop("busy").Bool();
                Streaming = ""; Thinking = ""; ThinkStart = 0; ThinkEnd = 0; LiveTools.Clear();
                break;
        }
    }

    public Task SendAsync(string text, string? behavior = null)
    {
        var body = new Dictionary<string, object?> { ["project_id"] = ProjectId, ["text"] = text };
        if (!string.IsNullOrEmpty(behavior)) body["behavior"] = behavior;
        return Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/messages", body);
    }

    public Task CancelQueuedAsync(string queueId) =>
        Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/queue/{Uri.EscapeDataString(queueId)}", method: "DELETE");

    public Task StopPromptAsync() =>
        Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/stop");

    public Task DecideAsync(string permId, string optionId) =>
        Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/permissions/{Uri.EscapeDataString(permId)}", new { option_id = optionId });

    public async Task SetConfigAsync(string? mode = null, string? model = null)
    {
        var body = new Dictionary<string, object?>();
        if (mode is not null) body["mode"] = mode;
        if (model is not null) body["model"] = model;
        var outEl = await Client.PostJsonAsync($"/api/agy/sessions/{Uri.EscapeDataString(SessionId)}/config", body);
        if (!string.IsNullOrEmpty(outEl.Prop("mode").Str())) Mode = outEl.Prop("mode").Str();
        if (!string.IsNullOrEmpty(outEl.Prop("model").Str())) Model = outEl.Prop("model").Str();
        Changed?.Invoke();
    }
}
