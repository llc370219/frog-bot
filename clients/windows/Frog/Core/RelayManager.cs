using System.Text.Json;

namespace Frog.Core;

public enum RelayServerStateKind { Off, Connecting, Waiting, Active, Unsupported, Failed }

public sealed record RelayServerState(RelayServerStateKind Kind, string? Error = null);

/// <summary>
/// 客户端多服务器 Bot 互联中继（对应 macOS RelayManager）：
/// 每台参与互联的服务器运行一个长轮询循环（POST /api/relay/sync -> POST /api/relay/inbox）。
/// </summary>
public sealed class RelayManager
{
    public bool Enabled { get; private set; }
    public HashSet<string> OffServers { get; } = new();
    public HashSet<string> OffBots { get; } = new();
    public Dictionary<Guid, RelayServerState> States { get; } = new();
    public string ClientId { get; }

    public event Action? Changed;

    private AppModel? _model;
    private readonly Dictionary<Guid, CancellationTokenSource> _loops = new();
    private readonly Dictionary<Guid, string> _pushed = new();
    private readonly Dictionary<Guid, ServerClient> _joined = new();

    public RelayManager(bool enabled, IEnumerable<string>? offServers, IEnumerable<string>? offBots, string? clientId)
    {
        Enabled = enabled;
        if (offServers is not null) foreach (var s in offServers) OffServers.Add(s);
        if (offBots is not null) foreach (var b in offBots) OffBots.Add(b);
        ClientId = !string.IsNullOrWhiteSpace(clientId)
            ? clientId
            : "win-" + Guid.NewGuid().ToString("N");
    }

    public void Attach(AppModel model)
    {
        _model = model;
        Apply();
    }

    public bool IsRunning => _joined.Count > 0;
    public bool IsOn(ServerEntry s) => !OffServers.Contains(s.Id.ToString("D"));
    public bool IsOn(ServerEntry s, string botId) => !OffBots.Contains(BotKey(s, botId));

    public void SetEnabled(bool value)
    {
        Enabled = value;
        _model?.SaveConfig();
        Apply();
    }

    public void SetServer(ServerEntry s, bool on)
    {
        if (on) OffServers.Remove(s.Id.ToString("D"));
        else OffServers.Add(s.Id.ToString("D"));
        _model?.SaveConfig();
        Apply();
    }

    public void SetBot(ServerEntry s, string botId, bool on)
    {
        var key = BotKey(s, botId);
        if (on) OffBots.Remove(key);
        else OffBots.Add(key);
        _model?.SaveConfig();
        Apply();
    }

    private static string BotKey(ServerEntry s, string botId) => $"{s.Id:D}/{botId}";
    public static string ServerKey(ServerEntry s) => s.Id.ToString("N")[..12];

    public List<BotProfile> LocalBots(ServerEntry s) =>
        s.Devices.FirstOrDefault(d => d.Id == "local")?.Bots ?? new();

    public List<BotProfile> Participants(ServerEntry s)
    {
        if (!Enabled || !IsOn(s) || !s.IsOnline) return new();
        return LocalBots(s).Where(b => IsOn(s, b.Id)).ToList();
    }

    public void Apply()
    {
        if (_model is null) return;
        var wanted = new Dictionary<Guid, Dictionary<string, object>>();

        foreach (var s in _model.Servers)
        {
            var body = BuildSyncBody(s, _model);
            if (body is null)
            {
                States[s.Id] = Enabled && IsOn(s) && s.IsOnline
                    ? new RelayServerState(RelayServerStateKind.Waiting)
                    : new RelayServerState(RelayServerStateKind.Off);
                continue;
            }
            wanted[s.Id] = body;
        }

        foreach (var (id, client) in _joined.ToList())
        {
            if (wanted.ContainsKey(id)) continue;
            StopLoop(id);
            _joined.Remove(id);
            _ = NotifyDisableAsync(client);
        }

        foreach (var s in _model.Servers)
        {
            if (!wanted.TryGetValue(s.Id, out var body)) continue;
            _joined[s.Id] = s.Client;
            var sig = JsonSerializer.Serialize(body);
            if (!_loops.ContainsKey(s.Id))
            {
                _pushed[s.Id] = sig;
                States[s.Id] = new RelayServerState(RelayServerStateKind.Connecting);
                var cts = new CancellationTokenSource();
                _loops[s.Id] = cts;
                _ = Task.Run(() => LoopAsync(s, cts.Token));
            }
            else if (_pushed.GetValueOrDefault(s.Id) != sig)
            {
                _pushed[s.Id] = sig;
                _ = Task.Run(async () =>
                {
                    try
                    {
                        var items = await SyncOnceAsync(s, new(), wait: false, CancellationToken.None);
                        var acks = await ForwardAsync(items, s);
                        if (acks.Count > 0) await SyncOnceAsync(s, acks, wait: false, CancellationToken.None);
                    }
                    catch { }
                });
            }
        }
        Changed?.Invoke();
    }

    public void Forget(ServerEntry s)
    {
        States.Remove(s.Id);
        StopLoop(s.Id);
        if (_joined.Remove(s.Id, out var client))
            _ = NotifyDisableAsync(client);
        Apply();
    }

    public async Task ShutdownAsync()
    {
        var clients = _joined.Values.ToList();
        foreach (var id in _loops.Keys.ToList()) StopLoop(id);
        _joined.Clear();
        await Task.WhenAll(clients.Select(NotifyDisableAsync));
    }

    private void StopLoop(Guid id)
    {
        if (_loops.Remove(id, out var cts))
        {
            try { cts.Cancel(); } catch { }
            cts.Dispose();
        }
        _pushed.Remove(id);
    }

    private async Task NotifyDisableAsync(ServerClient client)
    {
        try
        {
            await client.PostJsonAsync("/api/relay/sync", new { client_id = ClientId, enabled = false }, timeout: TimeSpan.FromSeconds(3));
        }
        catch { }
    }

    private Dictionary<string, object>? BuildSyncBody(ServerEntry s, AppModel model)
    {
        var mine = Participants(s);
        if (mine.Count == 0) return null;
        var peers = new List<Dictionary<string, string>>();
        foreach (var other in model.Servers)
        {
            if (other.Id == s.Id) continue;
            foreach (var b in Participants(other))
            {
                peers.Add(new Dictionary<string, string>
                {
                    ["address"] = $"relay:{ServerKey(other)}/{b.Id}",
                    ["name"] = b.Name,
                    ["server"] = other.Name
                });
            }
        }
        if (peers.Count == 0) return null;
        return new Dictionary<string, object>
        {
            ["client_id"] = ClientId,
            ["enabled"] = true,
            ["allowed"] = mine.Select(b => b.Id).ToList(),
            ["peers"] = peers
        };
    }

    private async Task<List<JsonElement>> SyncOnceAsync(ServerEntry s, List<Dictionary<string, string>> acks, bool wait, CancellationToken ct)
    {
        if (_model is null) return new();
        var body = BuildSyncBody(s, _model);
        if (body is null) throw new InvalidOperationException("idle");
        body["acks"] = acks;
        body["wait"] = wait;
        var res = await s.Client.PostJsonAsync("/api/relay/sync", body, timeout: TimeSpan.FromSeconds(wait ? 40 : 10), ct: ct);
        return res.Prop("items").ArrayItems();
    }

    private async Task LoopAsync(ServerEntry s, CancellationToken ct)
    {
        var acks = new List<Dictionary<string, string>>();
        int failures = 0;
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var items = await SyncOnceAsync(s, acks, wait: true, ct);
                acks = await ForwardAsync(items, s);
                failures = 0;
                States[s.Id] = new RelayServerState(RelayServerStateKind.Active);
                Changed?.Invoke();
            }
            catch (OperationCanceledException) { return; }
            catch (InvalidOperationException)
            {
                try { await Task.Delay(2000, ct); } catch { return; }
            }
            catch (ApiException ex) when (ex.StatusCode == 404)
            {
                States[s.Id] = new RelayServerState(RelayServerStateKind.Unsupported);
                Changed?.Invoke();
                acks.Clear();
                try { await Task.Delay(60_000, ct); } catch { return; }
            }
            catch (Exception ex)
            {
                failures++;
                acks.Clear();
                States[s.Id] = new RelayServerState(RelayServerStateKind.Failed, ex.Message);
                Changed?.Invoke();
                int delaySec = Math.Min(30, 1 << Math.Min(failures, 5));
                try { await Task.Delay(delaySec * 1000, ct); } catch { return; }
            }
        }
    }

    private async Task<List<Dictionary<string, string>>> ForwardAsync(List<JsonElement> items, ServerEntry fromServer)
    {
        var acks = new List<Dictionary<string, string>>();
        foreach (var it in items)
        {
            var id = it.Prop("id").Str();
            if (string.IsNullOrEmpty(id)) continue;
            var toRaw = it.Prop("to").Str();
            if (toRaw.StartsWith("relay:", StringComparison.Ordinal)) toRaw = toRaw["relay:".Length..];
            var parts = toRaw.Split('/', 2);
            var ack = new Dictionary<string, string> { ["id"] = id };

            var target = parts.Length == 2
                ? _model?.Servers.FirstOrDefault(sv => ServerKey(sv) == parts[0])
                : null;
            if (target is not null && Participants(target).Count > 0)
            {
                var payload = new Dictionary<string, object?>
                {
                    ["client_id"] = ClientId,
                    ["id"] = id,
                    ["from"] = $"relay:{ServerKey(fromServer)}/{it.Prop("from").Str()}",
                    ["to"] = parts[1],
                    ["text"] = it.Prop("text").Str(),
                    ["request_id"] = it.Prop("request_id").Str(),
                    ["reply_to"] = it.Prop("reply_to").Str(),
                    ["wants_reply"] = it.Prop("wants_reply").Bool()
                };
                try
                {
                    await target.Client.PostJsonAsync("/api/relay/inbox", payload, timeout: TimeSpan.FromSeconds(8));
                }
                catch (Exception ex)
                {
                    ack["error"] = $"转交失败：{ex.Message}";
                }
            }
            else
            {
                ack["error"] = "对方不在线或没有打开互联";
            }
            acks.Add(ack);
        }
        return acks;
    }
}
