using System.Text.Json;

namespace Frog.Core;

public enum NewsKind { Reply, Task, Approval }

/// <summary>
/// 单个 Bot 的实时 SSE 会话与状态归并器：支持断线 `?after=` 续传、`replay.done` 批量合并、
/// 聊天流式回复、后台任务卡片、审批与选项卡片操作。
/// </summary>
public sealed class BotSession
{
    public BotRef Ref { get; }
    public BotProfile Profile { get; set; }
    public string DeviceName { get; set; }
    public ServerEntry Server { get; }

    public List<TimelineItem> Items { get; } = new();
    public Dictionary<string, Msg> Msgs { get; } = new();
    public Dictionary<string, BotTask> Tasks { get; } = new();
    public Dictionary<string, Approval> Approvals { get; } = new();
    public int ScheduleRevision { get; private set; }

    public string Streaming { get; private set; } = "";
    public string ToolLabel { get; private set; } = "";
    public bool Busy { get; private set; }
    public string Thinking { get; private set; } = "";
    public double ThinkStart { get; private set; }
    public double ThinkEnd { get; private set; }

    public bool Ready { get; private set; }
    public bool Connected { get; private set; }
    public BotInfo? Info { get; private set; }

    public string Draft { get; set; } = "";
    public List<PendingUpload> Uploads { get; } = new();

    public long LastSeq { get; private set; }
    public event Action? Changed;
    public event Action<BotSession, string, NewsKind>? NewsArrived;

    private CancellationTokenSource? _streamCts;
    private readonly object _sync = new();

    public BotSession(BotRef botRef, BotProfile profile, string deviceName, ServerEntry server)
    {
        Ref = botRef;
        Profile = profile;
        DeviceName = deviceName;
        Server = server;
    }

    public ServerClient Client => Server.Client;
    public bool IsLocalDevice => Ref.DeviceId == "local";

    public string BasePath
    {
        get
        {
            var bot = Uri.EscapeDataString(Ref.BotId);
            if (IsLocalDevice) return $"/api/bots/{bot}";
            var dev = Uri.EscapeDataString(Ref.DeviceId);
            return $"/api/devices/{dev}/bots/{bot}";
        }
    }

    // MARK: - 派生状态

    public List<BotTask> TaskList { get { lock (_sync) return Tasks.Values.ToList(); } }
    public List<BotTask> Running { get { lock (_sync) return Tasks.Values.Where(t => t.Status == BotTaskStatus.Running).ToList(); } }
    public List<BotTask> Queued { get { lock (_sync) return Tasks.Values.Where(t => t.Status == BotTaskStatus.Queued).OrderBy(t => t.Prio).ToList(); } }
    public List<BotTask> Paused { get { lock (_sync) return Tasks.Values.Where(t => t.Status == BotTaskStatus.Paused).ToList(); } }
    public bool Working { get { lock (_sync) return Tasks.Values.Any(t => t.IsLive); } }
    public int PendingApprovals { get { lock (_sync) return Approvals.Values.Count(a => a.Status == "pending"); } }
    public double StallMs => Math.Min((Info?.StallSec ?? 720) * 1000.0 / 2.0, 180_000.0);

    public (string Preview, double Timestamp) LatestPreview()
    {
        lock (_sync)
        {
            if (PendingApprovals > 0)
            {
                var p = Approvals.Values.Where(a => a.Status == "pending").OrderByDescending(a => a.Created).FirstOrDefault();
                return ($"待确认：{p?.ToolName ?? "操作"}", p?.Created ?? 0);
            }
            if (Running.Count > 0)
            {
                var t = Running[0];
                return (Fmt.NowDoing(t), t.LastEvent);
            }
            if (Busy)
            {
                if (!string.IsNullOrEmpty(ToolLabel)) return (Fmt.LiveToolLabel(ToolLabel), Stamp.Now);
                if (!string.IsNullOrEmpty(Streaming)) return (Streaming.Replace('\n', ' '), Stamp.Now);
                return ("正在思考…", Stamp.Now);
            }
            for (int i = Items.Count - 1; i >= 0; i--)
            {
                var it = Items[i];
                if (it.Kind == TimelineItemKind.Msg && Msgs.TryGetValue(it.Id, out var m))
                {
                    var txt = !string.IsNullOrWhiteSpace(m.Text)
                        ? m.Text.Replace('\r', ' ').Replace('\n', ' ').Trim()
                        : (m.Files.Count > 0 ? $"[附件] {m.Files[0].Name}" : (m.Card?.Question ?? ""));
                    return (txt, m.Created);
                }
                if (it.Kind == TimelineItemKind.Task && Tasks.TryGetValue(it.Id, out var t))
                {
                    return ($"任务：{t.Title}", t.Ended ?? t.LastEvent);
                }
            }
            return ("", 0);
        }
    }

    public string? RegenerateId
    {
        get
        {
            lock (_sync)
            {
                if (Busy) return null;
                var visible = Items.Where(i => i.Kind == TimelineItemKind.Msg)
                    .Select(i => Msgs.GetValueOrDefault(i.Id))
                    .Where(m => m is not null).Cast<Msg>().ToList();
                var lastUser = visible.LastOrDefault(m => m.Role == "user");
                var lastReply = visible.LastOrDefault(m => m.Role == "assistant");
                if (lastUser is null || lastReply is null || lastReply.Created < lastUser.Created) return null;
                return lastReply.Id;
            }
        }
    }

    public (List<TimelineItem> Items, Dictionary<string, Msg> Msgs, Dictionary<string, BotTask> Tasks, Dictionary<string, Approval> Approvals) Snapshot()
    {
        lock (_sync)
        {
            return (
                new List<TimelineItem>(Items),
                new Dictionary<string, Msg>(Msgs),
                new Dictionary<string, BotTask>(Tasks),
                new Dictionary<string, Approval>(Approvals)
            );
        }
    }

    // MARK: - SSE 循环

    public void Start()
    {
        if (_streamCts is not null) return;
        _streamCts = new CancellationTokenSource();
        var ct = _streamCts.Token;
        _ = Task.Run(() => RunLoopAsync(ct));
        if (Info is null) _ = LoadInfoAsync();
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
        NotifyChanged();
    }

    private async Task RunLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            bool unauth = await StreamOnceAsync(ct);
            if (ct.IsCancellationRequested) return;
            Connected = false;
            NotifyChanged();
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
            var q = LastSeq > 0 ? new[] { ("after", LastSeq.ToString()) } : null;
            var (status, lines) = await Client.StreamLinesAsync(BasePath + "/stream", q, ct);
            if (status == 401) return true;
            if (status != 200) return false;

            lock (_sync)
            {
                Connected = true;
                Busy = false;
                ResetTurnLocked();
            }
            NotifyChanged();

            bool replaying = true;
            var batch = new List<JsonElement>();

            await foreach (var line in lines.WithCancellation(ct))
            {
                if (!line.StartsWith("data:", StringComparison.Ordinal)) continue;
                var payload = line.Length > 5 && line[5] == ' ' ? line[6..] : line[5..];
                var ev = FrogJson.TryParse(payload);
                if (!ev.HasValue) continue;

                if (replaying)
                {
                    batch.Add(ev.Value);
                    if (ev.Value.Prop("kind").Str() == "replay.done")
                    {
                        replaying = false;
                        lock (_sync)
                        {
                            foreach (var e in batch) HandleLocked(e);
                        }
                        batch.Clear();
                        NotifyChanged();
                    }
                }
                else
                {
                    (string Text, NewsKind Kind)? news = null;
                    lock (_sync) { news = HandleLocked(ev.Value); }
                    NotifyChanged();
                    if (news.HasValue) NewsArrived?.Invoke(this, news.Value.Text, news.Value.Kind);
                }
            }

            if (batch.Count > 0)
            {
                lock (_sync)
                {
                    foreach (var e in batch) HandleLocked(e);
                }
                NotifyChanged();
            }
        }
        catch
        {
            // 自动重连
        }
        return false;
    }

    private (string Text, NewsKind Kind)? HandleLocked(JsonElement ev)
    {
        long seq = ev.Prop("seq").Long();
        if (seq > 0)
        {
            if (seq <= LastSeq) return null;
            LastSeq = seq;
        }
        return ApplyLocked(ev);
    }

    private void ResetTurnLocked()
    {
        Streaming = "";
        ToolLabel = "";
        Thinking = "";
        ThinkStart = 0;
        ThinkEnd = 0;
    }

    private void EndThinkLocked()
    {
        if (ThinkStart > 0 && ThinkEnd == 0) ThinkEnd = Stamp.Now;
    }

    private (string Text, NewsKind Kind)? ApplyLocked(JsonElement ev)
    {
        var d = ev.Prop("data");
        switch (ev.Prop("kind").Str())
        {
            case "replay.done":
                Ready = true;
                Busy = d.Prop("busy").Bool();
                ScheduleRevision++;
                return null;

            case "message":
                var role = d.Prop("role").Str();
                if (role == "notice") return null;
                var id = d.Prop("id").Str();
                if (d.Prop("hidden").Bool())
                {
                    Items.RemoveAll(x => x.Id == id);
                    Msgs.Remove(id);
                    return null;
                }
                var m = new Msg(d);
                (string, NewsKind)? news = null;
                if (!Msgs.ContainsKey(id))
                {
                    int at = Items.Count;
                    if (role == "assistant")
                    {
                        while (at > 0 && Items[at - 1].Kind == TimelineItemKind.Task &&
                               Tasks.TryGetValue(Items[at - 1].Id, out var t) &&
                               t.Steps.Count == 0 && t.Created > m.Created - 60_000)
                        {
                            at--;
                        }
                    }
                    Items.Insert(at, new TimelineItem(TimelineItemKind.Msg, id));
                    if (Ready && role == "assistant" && !string.IsNullOrEmpty(m.Text))
                        news = (m.Text, NewsKind.Reply);
                }
                Msgs[id] = m;
                if (role == "assistant" && (!string.IsNullOrEmpty(m.Text) || !string.IsNullOrEmpty(m.Thinking)))
                    ResetTurnLocked();
                return news;

            case "message.hidden":
                var ids = new HashSet<string>(d.StringArray());
                Items.RemoveAll(x => x.Kind == TimelineItemKind.Msg && ids.Contains(x.Id));
                foreach (var mid in ids) Msgs.Remove(mid);
                return null;

            case "message.reaction":
                var rid = d.Prop("id").Str();
                if (Msgs.TryGetValue(rid, out var rm))
                {
                    var by = d.Prop("by").Str();
                    rm.Reactions.RemoveAll(r => r.By == by);
                    if (d.Prop("on").Bool())
                        rm.Reactions.Add(new Reaction(by, d.Prop("emoji").Str()));
                }
                return null;

            case "card":
                var card = new Card(d);
                foreach (var msg in Msgs.Values)
                    if (msg.Card?.Id == card.Id) msg.Card = card;
                return null;

            case "secret.card":
                var req = new SecretRequest(d);
                foreach (var msg in Msgs.Values)
                    if (msg.Secret?.Id == req.Id) msg.Secret = req;
                return null;

            case "chat.thinking":
                if (ThinkStart == 0) ThinkStart = Stamp.Now;
                ThinkEnd = 0;
                Thinking += d.Prop("text").Str();
                return null;

            case "chat.delta":
                EndThinkLocked();
                Streaming += d.Prop("text").Str();
                return null;

            case "chat.status":
                Busy = d.Prop("busy").Bool();
                if (!Busy) ResetTurnLocked();
                return null;

            case "chat.tool":
                EndThinkLocked();
                ToolLabel = d.Prop("label").Str();
                return null;

            case "task.created":
                var tid = d.Prop("id").Str();
                if (!Tasks.ContainsKey(tid))
                    Items.Add(new TimelineItem(TimelineItemKind.Task, tid));
                var c = Stamp.Ms(d.Prop("created_at").StrOrNull());
                var pVal = d.Prop("prio").DoubleOrNull();
                Tasks[tid] = new BotTask
                {
                    Id = tid,
                    Title = d.Prop("title").Str(),
                    Input = d.Prop("input").Str(),
                    Status = BotTaskStatusExt.Parse(d.Prop("status").Str()) ?? BotTaskStatus.Queued,
                    StopReason = d.Prop("stop_reason").StrOrNull(),
                    Created = c,
                    Prio = pVal is > 0 ? pVal.Value : c * 1e6,
                    LastEvent = c,
                    LastBeat = c
                };
                return null;

            case "task.updated":
                var utid = d.Prop("id").Str();
                if (Tasks.TryGetValue(utid, out var ut))
                {
                    var st = BotTaskStatusExt.Parse(d.Prop("status").Str());
                    if (st.HasValue)
                    {
                        ut.Status = st.Value;
                        if (st.Value.IsTerminal()) ut.Ended = Stamp.Ms(ev.Prop("time").StrOrNull());
                        if (st.Value == BotTaskStatus.Queued) { ut.StopReason = null; ut.Pausing = false; }
                    }
                    var pr = d.Prop("prio").DoubleOrNull();
                    if (pr is > 0) ut.Prio = pr.Value;
                    var err = d.Prop("error").StrOrNull();
                    if (!string.IsNullOrEmpty(err)) ut.Error = err;
                    var sr = d.Prop("stop_reason").StrOrNull();
                    if (!string.IsNullOrEmpty(sr)) ut.StopReason = sr;
                }
                return null;

            case "task.pausing":
                if (Tasks.TryGetValue(d.Prop("id").Str(), out var pt))
                {
                    pt.Pausing = true;
                    pt.StopReason = d.Prop("stop_reason").StrOrNull();
                }
                return null;

            case "task.prio":
                if (Tasks.TryGetValue(d.Prop("id").Str(), out var prt) && d.Prop("prio").DoubleOrNull() is { } np)
                    prt.Prio = np;
                return null;

            case "task.summary":
                if (Tasks.TryGetValue(d.Prop("id").Str(), out var stask))
                {
                    stask.Summary = d.Prop("summary").StrOrNull();
                    var files = d.Prop("files").StringArray();
                    if (files.Count > 0) stask.Files = files;
                    if (d.Prop("duration_sec").DoubleOrNull() is { } sec) stask.Duration = sec * 1000.0;
                }
                return null;

            case "agent":
                return ApplyAgentLocked(d);

            case "schedule.upserted":
            case "schedule.deleted":
                ScheduleRevision++;
                return null;

            case "schedule.run":
                ScheduleRevision++;
                var claimSt = d.Prop("claim").Prop("status").Str();
                if (Ready && claimSt is "needs_verify" or "failed" or "expired")
                    return ($"定时计划「{d.Prop("plan").Prop("title").Str()}」：{claimSt}", NewsKind.Task);
                return null;

            default:
                return null;
        }
    }

    private (string Text, NewsKind Kind)? ApplyAgentLocked(JsonElement e)
    {
        var taskId = e.Prop("task_id").Str();
        var type = e.Prop("type").Str();
        var d = e.Prop("data");
        var at = Stamp.Ms(e.Prop("time").StrOrNull());

        if (type == "approval.requested")
        {
            var id = d.Prop("id").Str();
            bool isNew = !Approvals.ContainsKey(id);
            if (isNew) Items.Add(new TimelineItem(TimelineItemKind.Approval, id));
            Approvals[id] = new Approval
            {
                Id = id,
                TaskId = taskId,
                ToolName = d.Prop("tool_name").Str(),
                Args = d.Prop("args").Clone(),
                Risk = d.Prop("risk").Str(),
                Reason = d.Prop("reason").Str(),
                Status = "pending",
                Created = at
            };
            if (Tasks.TryGetValue(taskId, out var atask)) { atask.Awaiting++; atask.LastEvent = at; }
            return isNew && Ready ? ("有一个操作等你确认", NewsKind.Approval) : null;
        }

        if (type == "approval.decided")
        {
            var aid = d.Prop("approval_id").Str();
            if (Approvals.TryGetValue(aid, out var a) && a.Status == "pending")
            {
                a.Status = d.Prop("decision").Str();
                a.Scope = d.Prop("scope").StrOrNull();
                if (Tasks.TryGetValue(taskId, out var atask))
                {
                    atask.Awaiting = Math.Max(0, atask.Awaiting - 1);
                    atask.LastEvent = at;
                }
            }
            return null;
        }

        if (!Tasks.TryGetValue(taskId, out var t)) return null;
        if (type == "heartbeat") { t.LastBeat = at; return null; }
        t.LastEvent = Math.Max(t.LastEvent, at);

        switch (type)
        {
            case "task.started":
                t.Status = BotTaskStatus.Running;
                t.StopReason = null;
                t.Pausing = false;
                t.Started = at;
                t.Ended = null;
                return null;

            case "thinking.delta":
                t.Thinking = Tail(t.Thinking + d.Prop("text").Str(), 600);
                return null;

            case "text.delta":
                t.Text = Tail(t.Text + d.Prop("text").Str(), 4000);
                t.Thinking = "";
                return null;

            case "tool.call":
                t.Thinking = "";
                t.Steps.Add(new Step
                {
                    Id = d.Prop("call_id").Str(),
                    Tool = d.Prop("tool").Str(),
                    Args = d.Prop("args").Clone(),
                    Thought = t.Text.Trim(),
                    At = at
                });
                t.Text = "";
                return null;

            case "tool.result":
                var callId = d.Prop("call_id").Str();
                var step = t.Steps.LastOrDefault(s => s.Id == callId && !s.Done) ?? t.Steps.LastOrDefault();
                if (step is not null)
                {
                    step.Output = d.Prop("output").StrOrNull();
                    step.Error = d.Prop("error").Bool();
                    step.Denied = d.Prop("denied").Bool();
                    step.Done = true;
                    step.DoneAt = at;
                    var path = step.Args.Prop("path").Str();
                    if (step.Tool is "write_file" or "edit_file" && !string.IsNullOrEmpty(path) &&
                        !step.Error && !step.Denied && !t.Files.Contains(path))
                    {
                        t.Files.Add(path);
                    }
                }
                return null;

            case "task.paused":
                if (t.Started.HasValue) t.ActiveMs += at - t.Started.Value;
                t.Status = BotTaskStatus.Paused;
                t.Pausing = false;
                t.Text = "";
                t.Thinking = "";
                t.Started = null;
                foreach (var s in t.Steps) s.Done = true;
                return null;

            case "task.completed":
            case "task.failed":
            case "task.cancelled":
                if (t.Started.HasValue) t.ActiveMs += at - t.Started.Value;
                var st = BotTaskStatusExt.Parse(d.Prop("status").Str())
                    ?? BotTaskStatusExt.Parse(type[5..])
                    ?? BotTaskStatus.Completed;
                t.Status = st;
                t.Output = d.Prop("output").StrOrNull();
                t.Ended = at;
                t.Started = null;
                t.Pausing = false;
                var err = d.Prop("error").StrOrNull();
                if (!string.IsNullOrEmpty(err)) t.Error = err;
                t.Text = "";
                t.Thinking = "";
                foreach (var s in t.Steps) s.Done = true;
                var verb = st == BotTaskStatus.Completed ? "完成了" : st == BotTaskStatus.Failed ? "失败了" : "已停止";
                return Ready ? ($"任务「{t.Title}」{verb}", NewsKind.Task) : null;

            default:
                return null;
        }
    }

    private static string Tail(string s, int max) => s.Length <= max ? s : s[^max..];

    private void NotifyChanged() => Changed?.Invoke();

    // MARK: - Bot 操作 API

    public async Task LoadInfoAsync()
    {
        try
        {
            Info = await Client.GetAsync<BotInfo>(BasePath + "/info");
            NotifyChanged();
        }
        catch { }
    }

    public Task SendAsync(string text, List<Attachment>? files = null) =>
        Client.PostJsonAsync(BasePath + "/messages", new
        {
            text,
            files = (files ?? new List<Attachment>()).Select(f => f.ToPayload()).ToList()
        });

    public Task StopAllAsync() => Client.PostJsonAsync(BasePath + "/stop");
    public Task StopReplyAsync() => Client.PostJsonAsync(BasePath + "/stop", query: [("scope", "reply")]);
    public Task RegenerateAsync() => Client.PostJsonAsync(BasePath + "/regenerate");
    public Task ReactAsync(string msgId, string emoji) => Client.PostJsonAsync($"{BasePath}/messages/{Uri.EscapeDataString(msgId)}/react", new { emoji });
    public Task TaskActionAsync(string taskId, string action) => Client.PostJsonAsync($"{BasePath}/tasks/{Uri.EscapeDataString(taskId)}/{action}");

    public Task DecideAsync(string approvalId, string decision, string? password = null, int grantMinutes = 0)
    {
        var body = new Dictionary<string, object?> { ["decision"] = decision };
        if (!string.IsNullOrEmpty(password))
        {
            body["password"] = password;
            body["grant_minutes"] = grantMinutes;
        }
        return Client.PostJsonAsync($"{BasePath}/approvals/{Uri.EscapeDataString(approvalId)}", body);
    }

    public Task AnswerCardAsync(string cardId, string answer) =>
        Client.PostJsonAsync($"{BasePath}/cards/{Uri.EscapeDataString(cardId)}", new { answer });

    public Task DismissCardAsync(string cardId) =>
        Client.PostJsonAsync($"{BasePath}/cards/{Uri.EscapeDataString(cardId)}", new { dismiss = true });

    public Task SaveSecretAsync(string requestId, string value) =>
        Client.PostJsonAsync(BasePath + "/secrets", new { request_id = requestId, value });

    public Task CancelSecretAsync(string requestId) =>
        Client.PostJsonAsync($"{BasePath}/secrets/requests/{Uri.EscapeDataString(requestId)}/cancel");

    public Task<Attachment> UploadFileAsync(string localPath) =>
        Client.UploadAsync(BasePath + "/uploads", localPath);

    public Task<ApiSettings> LoadSettingsAsync() =>
        Client.GetAsync<ApiSettings>(BasePath + "/settings");

    public Task<ApiSettings> SaveSettingsAsync(ApiSettings settings) =>
        Client.SendAsync<ApiSettings>("POST", BasePath + "/settings", settings.Draft());

    public async Task SaveRoutesAsync(string chatProviderId, string chatModel, string agentProviderId, string agentModel)
    {
        await Client.PostJsonAsync(BasePath + "/settings/routes", new
        {
            default_provider_id = chatProviderId,
            model = chatModel,
            agent_provider_id = agentProviderId,
            agent_model = agentModel
        });
        await LoadInfoAsync();
    }

    public async Task<List<string>> FetchModelsAsync(ChannelProbe probe)
    {
        var res = await Client.SendAsync<ModelListResponse>("POST", BasePath + "/settings/models", probe, timeout: TimeSpan.FromSeconds(25));
        return res.Models ?? new List<string>();
    }

    public async Task<int?> TestChannelAsync(ChannelProbe probe)
    {
        var res = await Client.SendAsync<LatencyResponse>("POST", BasePath + "/settings/test", probe, timeout: TimeSpan.FromSeconds(25));
        return res.LatencyMs;
    }
}
