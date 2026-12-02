using System.IO;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Frog.Core;

internal sealed class V2StatusResponse
{
    [JsonPropertyName("node_id")] public string? NodeId { get; set; }
    [JsonPropertyName("pending_approvals")] public List<V2ApprovalCard>? PendingApprovals { get; set; }
    [JsonPropertyName("pending_verifications")] public List<V2VerifySession>? PendingVerifications { get; set; }
    [JsonPropertyName("cli_tasks")] public List<V2CliTask>? CliTasks { get; set; }
    [JsonPropertyName("peers")] public List<V2MeshPeer>? Peers { get; set; }
}

/// <summary>
/// Frog Bot V2 单点总控 WebSocket 网关客户端：实时接收安全审批卡、CDP 人工验证帧、CLI 日志流和 Mesh 节点状态。
/// </summary>
public sealed class GatewayClient
{
    public bool Connected { get; private set; }
    public string NodeId { get; private set; } = "";
    public List<V2ApprovalCard> PendingApprovals { get; private set; } = new();
    public List<V2VerifySession> VerifySessions { get; private set; } = new();
    public List<V2CliTask> CliTasks { get; private set; } = new();
    public Dictionary<string, string> CliLogs { get; } = new();
    public List<V2MeshPeer> MeshPeers { get; private set; } = new();
    public byte[]? LatestVerifyFrameBytes { get; private set; }
    public string? ActiveVerifyId { get; set; }
    public string? LastAlert { get; private set; }

    public int AttentionCount =>
        PendingApprovals.Count + VerifySessions.Count(v => v.Status is "WAITING_HUMAN" or "VERIFYING");

    public event Action? Changed;

    private ServerEntry? _server;
    private ClientWebSocket? _ws;
    private CancellationTokenSource? _cts;
    private readonly SemaphoreSlim _sendLock = new(1, 1);

    public void Attach(ServerEntry server)
    {
        _server = server;
        Connect();
    }

    public void Disconnect()
    {
        var cts = Interlocked.Exchange(ref _cts, null);
        if (cts is not null) { try { cts.Cancel(); } catch { } cts.Dispose(); }
        var ws = Interlocked.Exchange(ref _ws, null);
        if (ws is not null) { try { ws.Abort(); ws.Dispose(); } catch { } }
        Connected = false;
        Changed?.Invoke();
    }

    public void Connect()
    {
        Disconnect();
        if (_server is null || _server.Config.IsTunneled) return;
        _cts = new CancellationTokenSource();
        var ct = _cts.Token;
        _ = Task.Run(() => LoopAsync(ct));
    }

    private async Task LoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            var srv = _server;
            if (srv is null || srv.Config.IsTunneled) return;
            await RunOnceAsync(srv, ct);
            Connected = false;
            Changed?.Invoke();
            try { await Task.Delay(3000, ct); } catch { return; }
        }
    }

    private async Task RunOnceAsync(ServerEntry srv, CancellationToken ct)
    {
        var baseUri = srv.Config.BaseUri;
        if (baseUri is null) return;
        var scheme = baseUri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase) ? "wss" : "ws";
        var wsUri = new Uri($"{scheme}://{baseUri.Authority}{baseUri.AbsolutePath.TrimEnd('/')}/api/v2/ws");

        using var ws = new ClientWebSocket();
        var cookie = SessionVault.Get(srv.Id);
        if (!string.IsNullOrEmpty(cookie))
            ws.Options.SetRequestHeader("Cookie", $"{ServerClient.CookieName}={cookie}");

        try
        {
            await ws.ConnectAsync(wsUri, ct);
            _ws = ws;
            Connected = true;
            Changed?.Invoke();
            await RefreshStatusRestAsync(srv, ct);

            var buf = new byte[32 * 1024];
            using var ms = new MemoryStream();
            while (!ct.IsCancellationRequested && ws.State == WebSocketState.Open)
            {
                ms.SetLength(0);
                WebSocketReceiveResult res;
                do
                {
                    res = await ws.ReceiveAsync(buf, ct);
                    if (res.MessageType == WebSocketMessageType.Close) return;
                    if (res.Count > 0) ms.Write(buf, 0, res.Count);
                } while (!res.EndOfMessage);

                HandleFrame(ms.ToArray());
            }
        }
        catch { }
        finally
        {
            if (ReferenceEquals(_ws, ws)) _ws = null;
        }
    }

    public async Task RefreshStatusRestAsync(ServerEntry? srv = null, CancellationToken ct = default)
    {
        srv ??= _server;
        if (srv is null) return;
        try
        {
            var st = await srv.Client.GetAsync<V2StatusResponse>("/api/v2/status", timeout: TimeSpan.FromSeconds(8), ct: ct);
            if (!string.IsNullOrEmpty(st.NodeId)) NodeId = st.NodeId;
            PendingApprovals = st.PendingApprovals ?? new();
            VerifySessions = st.PendingVerifications ?? new();
            CliTasks = st.CliTasks ?? new();
            MeshPeers = st.Peers ?? new();
            Changed?.Invoke();
        }
        catch { }
    }

    private void HandleFrame(byte[] raw)
    {
        var el = FrogJson.TryParse(Encoding.UTF8.GetString(raw));
        if (!el.HasValue) return;
        var root = el.Value;
        var type = root.Prop("type").Str();
        var payload = root.Prop("payload");

        switch (type)
        {
            case "hello":
                var nid = payload.Prop("node_id").StrOrNull();
                if (!string.IsNullOrEmpty(nid)) NodeId = nid;
                if (!payload.Prop("pending_approvals").IsNullOrUndefined())
                    PendingApprovals = JsonSerializer.Deserialize<List<V2ApprovalCard>>(payload.Prop("pending_approvals").GetRawText(), FrogJson.Options) ?? new();
                if (!payload.Prop("pending_verifications").IsNullOrUndefined())
                    VerifySessions = JsonSerializer.Deserialize<List<V2VerifySession>>(payload.Prop("pending_verifications").GetRawText(), FrogJson.Options) ?? new();
                break;

            case "approval.pending":
                var card = JsonSerializer.Deserialize<V2ApprovalCard>(payload.GetRawText(), FrogJson.Options);
                if (card is not null)
                {
                    PendingApprovals.RemoveAll(c => c.Id == card.Id);
                    PendingApprovals.Insert(0, card);
                    LastAlert = $"安全审批：{card.Summary}";
                }
                break;

            case "approval.resolved":
                var aid = payload.Prop("approval_id").StrOrNull() ?? payload.Prop("id").Str();
                PendingApprovals.RemoveAll(c => c.Id == aid);
                break;

            case "verify.ready":
            case "verify.updated":
                var vs = JsonSerializer.Deserialize<V2VerifySession>(payload.GetRawText(), FrogJson.Options);
                if (vs is not null)
                {
                    int i = VerifySessions.FindIndex(x => x.Id == vs.Id);
                    if (i >= 0) VerifySessions[i] = vs; else VerifySessions.Insert(0, vs);
                    if (vs.Status is "DONE" or "FAILED" or "CANCELLED")
                        VerifySessions.RemoveAll(x => x.Id == vs.Id);
                }
                break;

            case "verify.frame":
                var b64 = payload.Prop("data_base64").StrOrNull();
                if (!string.IsNullOrEmpty(b64))
                {
                    try { LatestVerifyFrameBytes = Convert.FromBase64String(b64); } catch { }
                }
                break;

            case "cli.log.snapshot":
                var sid = payload.Prop("task_id").Str();
                if (!string.IsNullOrEmpty(sid)) CliLogs[sid] = payload.Prop("content").Str();
                break;

            case "cli.log.chunk":
                var cid = payload.Prop("task_id").Str();
                if (!string.IsNullOrEmpty(cid))
                    CliLogs[cid] = (CliLogs.GetValueOrDefault(cid, "") + payload.Prop("chunk").Str());
                break;

            case "cli.task.updated":
                var ctTask = JsonSerializer.Deserialize<V2CliTask>(payload.GetRawText(), FrogJson.Options);
                if (ctTask is not null)
                {
                    int idx = CliTasks.FindIndex(x => x.Id == ctTask.Id);
                    if (idx >= 0) CliTasks[idx] = ctTask; else CliTasks.Insert(0, ctTask);
                }
                break;
        }
        Changed?.Invoke();
    }

    public async Task SendFrameAsync(string type, object? payload = null, string? target = null)
    {
        var ws = _ws;
        if (ws is null || ws.State != WebSocketState.Open) return;
        var frame = new Dictionary<string, object?> { ["type"] = type, ["req_id"] = Guid.NewGuid().ToString("N")[..8] };
        if (!string.IsNullOrEmpty(target)) frame["target"] = target;
        if (payload is not null) frame["payload"] = payload;
        var bytes = JsonSerializer.SerializeToUtf8Bytes(frame, FrogJson.Options);
        await _sendLock.WaitAsync();
        try { await ws.SendAsync(bytes, WebSocketMessageType.Text, true, CancellationToken.None); }
        catch { }
        finally { _sendLock.Release(); }
    }

    public async Task DecideApprovalAsync(string approvalId, string decision, bool whitelist = false)
    {
        await SendFrameAsync("approval.decide", new
        {
            approval_id = approvalId,
            decision,
            whitelist
        });
        PendingApprovals.RemoveAll(c => c.Id == approvalId);
        Changed?.Invoke();
    }

    public Task StartVerifyStreamAsync(string verifyId)
    {
        ActiveVerifyId = verifyId;
        return SendFrameAsync("verify.attach", new { verify_id = verifyId });
    }

    public Task FinishVerifyAsync(string verifyId) =>
        SendFrameAsync("verify.done", new { verify_id = verifyId });
}
