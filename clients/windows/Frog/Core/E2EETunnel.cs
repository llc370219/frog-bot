using System.Collections.Concurrent;
using System.IO;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading.Channels;

namespace Frog.Core;

/// <summary>
/// 解析自 `froge2ee://` 配对码的端到端加密连接参数。
/// 格式：`froge2ee://&lt;peer_id&gt;:&lt;psk_b64url_or_hex&gt;@&lt;host_id&gt;?relay=&lt;wss&gt;&amp;pub=&lt;x25519_pub&gt;[&amp;lan=&lt;ip:port&gt;][&amp;rt=&lt;token&gt;]#&lt;name&gt;`
/// </summary>
public sealed class E2EEConfig
{
    public string PeerId { get; init; } = "";
    public byte[] Psk { get; init; } = Array.Empty<byte>();
    public string HostId { get; init; } = "";
    public byte[] ServerPub { get; init; } = Array.Empty<byte>();
    public string RelayUrl { get; init; } = "";
    public string RelayToken { get; init; } = "";
    public string LanAddr { get; init; } = "";
    public string ServerName { get; init; } = "";

    public static E2EEConfig Parse(string raw)
    {
        var s = (raw ?? "").Trim();
        int idx = s.IndexOf("froge2ee://", StringComparison.OrdinalIgnoreCase);
        if (idx < 0) throw new ApiException(ApiErrorKind.Invalid, "未识别到 froge2ee:// 连接码");

        s = s[idx..];
        int wsIdx = s.IndexOfAny([' ', '\t', '\r', '\n']);
        if (wsIdx > 0) s = s[..wsIdx];

        if (!Uri.TryCreate(s, UriKind.Absolute, out var uri))
            throw new ApiException(ApiErrorKind.Invalid, "无效的 E2EE 连接码格式");

        var userInfo = uri.UserInfo;
        int colon = userInfo.IndexOf(':');
        if (colon <= 0 || colon >= userInfo.Length - 1)
            throw new ApiException(ApiErrorKind.Invalid, "E2EE 连接码缺少设备密钥");

        var peerId = Uri.UnescapeDataString(userInfo[..colon]).Trim().ToLowerInvariant();
        var rawPass = Uri.UnescapeDataString(userInfo[(colon + 1)..]).Trim();

        var peerBytes = TryDecodeHex(peerId);
        if (peerBytes is null || peerBytes.Length != 8)
            throw new ApiException(ApiErrorKind.Invalid, "E2EE PeerID 无效");

        var psk = TryDecodeHex(rawPass);
        if (psk is null || psk.Length != 32)
            psk = TryDecodeBase64Flexible(rawPass);
        if (psk is null || psk.Length != 32)
            throw new ApiException(ApiErrorKind.Invalid, "E2EE PSK 密钥无效");

        var hostId = uri.Host.Trim().ToLowerInvariant();
        if (hostId.Length < 8)
            throw new ApiException(ApiErrorKind.Invalid, "E2EE HostID 无效");

        var query = ParseQuery(uri.Query);
        if (!query.TryGetValue("pub", out var pubStr))
            throw new ApiException(ApiErrorKind.Invalid, "E2EE 主机公钥缺失");
        var pubData = TryDecodeBase64Flexible(pubStr.Trim());
        if (pubData is null || pubData.Length != 32)
            throw new ApiException(ApiErrorKind.Invalid, "E2EE 主机公钥无效");

        var relayUrl = query.GetValueOrDefault("relay", "").Trim();
        var relayToken = query.GetValueOrDefault("rt", "").Trim();
        var lanAddr = query.GetValueOrDefault("lan", "").Trim();
        if (string.IsNullOrEmpty(relayUrl) && string.IsNullOrEmpty(lanAddr))
            throw new ApiException(ApiErrorKind.Invalid, "E2EE 连接码缺少中继或局域网地址");

        var frag = uri.Fragment.TrimStart('#');
        var serverName = Uri.UnescapeDataString(frag).Trim();

        return new E2EEConfig
        {
            PeerId = peerId,
            Psk = psk,
            HostId = hostId,
            ServerPub = pubData,
            RelayUrl = relayUrl,
            RelayToken = relayToken,
            LanAddr = lanAddr,
            ServerName = serverName
        };
    }

    public Uri? BuildRelayWsUri()
    {
        var raw = RelayUrl.Trim();
        if (string.IsNullOrEmpty(raw)) return null;
        if (raw.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            raw = "wss://" + raw["https://".Length..];
        else if (raw.StartsWith("http://", StringComparison.OrdinalIgnoreCase))
            raw = "ws://" + raw["http://".Length..];
        else if (!raw.Contains("://", StringComparison.Ordinal))
            raw = "wss://" + raw;

        if (!Uri.TryCreate(raw, UriKind.Absolute, out var uri)) return null;
        var builder = new UriBuilder(uri);
        if (string.IsNullOrEmpty(builder.Path) || builder.Path == "/")
            builder.Path = "/ws";

        var q = ParseQuery(builder.Query);
        q["role"] = "client";
        q["room"] = HostId;
        q["peer"] = PeerId;
        if (!string.IsNullOrEmpty(RelayToken)) q["token"] = RelayToken;
        builder.Query = string.Join("&", q.Select(kv => $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(kv.Value)}"));
        return builder.Uri;
    }

    public Uri? BuildLanWsUri()
    {
        var addr = LanAddr.Trim();
        if (string.IsNullOrEmpty(addr)) return null;
        return Uri.TryCreate($"ws://{addr}/ws", UriKind.Absolute, out var u) ? u : null;
    }

    internal static Dictionary<string, string> ParseQuery(string query)
    {
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        var trimmed = query.TrimStart('?');
        if (string.IsNullOrEmpty(trimmed)) return map;
        foreach (var pair in trimmed.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            int eq = pair.IndexOf('=');
            if (eq < 0) map[Uri.UnescapeDataString(pair)] = "";
            else map[Uri.UnescapeDataString(pair[..eq])] = Uri.UnescapeDataString(pair[(eq + 1)..]);
        }
        return map;
    }

    internal static byte[]? TryDecodeHex(string s)
    {
        s = s.Trim();
        if (s.Length == 0 || s.Length % 2 != 0) return null;
        try { return Convert.FromHexString(s); } catch { return null; }
    }

    internal static byte[]? TryDecodeBase64Flexible(string raw)
    {
        var s = raw.Trim().Replace('-', '+').Replace('_', '/');
        int rem = s.Length % 4;
        if (rem != 0) s += new string('=', 4 - rem);
        try { return Convert.FromBase64String(s); } catch { return null; }
    }

    internal static string EncodeBase64RawUrl(ReadOnlySpan<byte> data) =>
        Convert.ToBase64String(data).Replace('+', '-').Replace('/', '_').TrimEnd('=');
}

internal sealed class E2EEEnvelope
{
    [JsonPropertyName("to")] public string? To { get; set; }
    [JsonPropertyName("from")] public string? From { get; set; }
    [JsonPropertyName("ep")] public string? Ep { get; set; }
    [JsonPropertyName("n")] public string? N { get; set; }
    [JsonPropertyName("c")] public string? C { get; set; }
    [JsonPropertyName("err")] public string? Err { get; set; }
}

internal sealed class E2EEInnerFrame
{
    [JsonPropertyName("t")] public string T { get; set; } = "";
    [JsonPropertyName("s")] public string? S { get; set; }
    [JsonPropertyName("m")] public string? M { get; set; }
    [JsonPropertyName("p")] public string? P { get; set; }
    [JsonPropertyName("h")] public Dictionary<string, string>? H { get; set; }
    [JsonPropertyName("st")] public int? St { get; set; }
    [JsonPropertyName("b")] public string? B { get; set; }
    [JsonPropertyName("eof")] public bool? Eof { get; set; }
    [JsonPropertyName("err")] public string? Err { get; set; }
}

/// <summary>
/// Windows 原生端到端加密隧道客户端（X25519 + HKDF-SHA256 + AES-256-GCM over LAN/WSS）：
/// 优先 600ms 局域网直连，超时自动回退至标准 443 端口 HTTPS/WSS 盲中继。
/// </summary>
public sealed class E2EETunnel : IAsyncDisposable
{
    public E2EEConfig Config { get; }
    private readonly string _deviceName;
    private readonly SemaphoreSlim _connectLock = new(1, 1);
    private readonly ConcurrentDictionary<string, Channel<E2EEInnerFrame>> _streams = new();
    private ActiveConn? _conn;
    private volatile bool _closed;

    private sealed class ActiveConn
    {
        public Guid Id { get; } = Guid.NewGuid();
        public ClientWebSocket Ws { get; }
        public byte[] SessionKey { get; }
        public string EphPubB64 { get; }
        public bool IsLan { get; }
        public SemaphoreSlim SendLock { get; } = new(1, 1);
        public CancellationTokenSource Cts { get; } = new();

        public ActiveConn(ClientWebSocket ws, byte[] sessionKey, string ephPubB64, bool isLan)
        {
            Ws = ws;
            SessionKey = sessionKey;
            EphPubB64 = ephPubB64;
            IsLan = isLan;
        }
    }

    public E2EETunnel(E2EEConfig config, string? deviceName = null)
    {
        Config = config;
        _deviceName = string.IsNullOrWhiteSpace(deviceName) ? DefaultDeviceName() : deviceName;
    }

    public static string DefaultDeviceName()
    {
        try { return Environment.MachineName; } catch { return "Windows"; }
    }

    public string RouteDescription
    {
        get
        {
            var c = _conn;
            if (c is not null) return c.IsLan ? "局域网直连" : "WSS 盲中继";
            return string.IsNullOrEmpty(Config.RelayUrl) ? "局域网" : "E2EE·WSS";
        }
    }

    public async ValueTask DisposeAsync()
    {
        _closed = true;
        var c = Interlocked.Exchange(ref _conn, null);
        if (c is not null)
        {
            try { c.Cts.Cancel(); } catch { }
            try { await c.Ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "closed", CancellationToken.None); } catch { }
            try { c.Ws.Dispose(); } catch { }
        }
        FailAllStreams(new OperationCanceledException());
    }

    // MARK: - HTTP Request over E2EE

    public async Task<(int Status, Dictionary<string, string> Headers, byte[] Body)> RequestAsync(
        string method,
        string path,
        Dictionary<string, string> headers,
        byte[]? body,
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        if (_closed) throw new OperationCanceledException();
        var effectiveTimeout = timeout ?? TimeSpan.FromSeconds(30);
        try
        {
            return await RequestOnceAsync(method, path, headers, body, effectiveTimeout, ct);
        }
        catch (ApiException ex) when (ex.Kind == ApiErrorKind.Network && !ex.Message.Contains("主机不在线", StringComparison.Ordinal))
        {
            ResetCurrentConnection();
            return await RequestOnceAsync(method, path, headers, body, effectiveTimeout, ct);
        }
    }

    private async Task<(int Status, Dictionary<string, string> Headers, byte[] Body)> RequestOnceAsync(
        string method,
        string path,
        Dictionary<string, string> headers,
        byte[]? body,
        TimeSpan timeout,
        CancellationToken ct)
    {
        var active = await EnsureConnectedAsync(ct);
        var sid = RandomStreamId();
        var ch = Channel.CreateUnbounded<E2EEInnerFrame>();
        _streams[sid] = ch;

        var merged = new Dictionary<string, string>(headers, StringComparer.OrdinalIgnoreCase);
        if (!merged.ContainsKey("X-Frog-Device-Name") && !string.IsNullOrEmpty(_deviceName))
            merged["X-Frog-Device-Name"] = _deviceName;

        var reqFrame = new E2EEInnerFrame
        {
            T = "req",
            S = sid,
            M = method,
            P = path,
            H = merged,
            B = body is { Length: > 0 } ? Convert.ToBase64String(body) : null
        };

        try
        {
            await SendEncryptedAsync(reqFrame, active, ct);
        }
        catch (Exception ex)
        {
            _streams.TryRemove(sid, out _);
            HandleDisconnect(active.Id, new ApiException(ApiErrorKind.Network, $"加密隧道发送失败：{ex.Message}"));
            throw new ApiException(ApiErrorKind.Network, "加密隧道发送失败");
        }

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(timeout < TimeSpan.FromSeconds(5) ? TimeSpan.FromSeconds(5) : timeout);

        int status = 200;
        var respHeaders = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        using var ms = new MemoryStream();

        try
        {
            await foreach (var fr in ch.Reader.ReadAllAsync(timeoutCts.Token))
            {
                if (!string.IsNullOrEmpty(fr.Err))
                    throw new ApiException(ApiErrorKind.Server, fr.Err, fr.St ?? 502);
                if (fr.St is > 0) status = fr.St.Value;
                if (fr.H is not null)
                {
                    foreach (var kv in fr.H) respHeaders[kv.Key] = kv.Value;
                }
                if (!string.IsNullOrEmpty(fr.B))
                {
                    var chunk = Convert.FromBase64String(fr.B);
                    ms.Write(chunk, 0, chunk.Length);
                }
                if (fr.Eof == true || fr.T == "end")
                    return (status, respHeaders, ms.ToArray());
            }
            return (status, respHeaders, ms.ToArray());
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            _ = SendCancelAsync(sid, active);
            throw new ApiException(ApiErrorKind.Network, "请求超时");
        }
        catch (OperationCanceledException)
        {
            _ = SendCancelAsync(sid, active);
            throw;
        }
        finally
        {
            _streams.TryRemove(sid, out _);
        }
    }

    // MARK: - SSE Stream over E2EE

    public async Task<(int Status, IAsyncEnumerable<string> Lines)> StreamSseAsync(
        string path,
        Dictionary<string, string> headers,
        CancellationToken ct = default)
    {
        if (_closed) throw new OperationCanceledException();
        var active = await EnsureConnectedAsync(ct);
        var sid = RandomStreamId();
        var ch = Channel.CreateUnbounded<E2EEInnerFrame>();
        _streams[sid] = ch;

        var merged = new Dictionary<string, string>(headers, StringComparer.OrdinalIgnoreCase)
        {
            ["Accept"] = "text/event-stream"
        };
        if (!merged.ContainsKey("X-Frog-Device-Name") && !string.IsNullOrEmpty(_deviceName))
            merged["X-Frog-Device-Name"] = _deviceName;

        var reqFrame = new E2EEInnerFrame
        {
            T = "req",
            S = sid,
            M = "GET",
            P = path,
            H = merged
        };

        try
        {
            await SendEncryptedAsync(reqFrame, active, ct);
        }
        catch
        {
            _streams.TryRemove(sid, out _);
            HandleDisconnect(active.Id, new ApiException(ApiErrorKind.Network, "加密隧道断开"));
            throw new ApiException(ApiErrorKind.Network, "加密隧道发送失败");
        }

        using var firstTimeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        firstTimeout.CancelAfter(TimeSpan.FromSeconds(35));

        E2EEInnerFrame first;
        try
        {
            if (!await ch.Reader.WaitToReadAsync(firstTimeout.Token) || !ch.Reader.TryRead(out first!))
            {
                _streams.TryRemove(sid, out _);
                throw new ApiException(ApiErrorKind.Network, "事件流已关闭");
            }
        }
        catch
        {
            _streams.TryRemove(sid, out _);
            ResetCurrentConnection();
            throw;
        }

        if (!string.IsNullOrEmpty(first.Err))
        {
            _streams.TryRemove(sid, out _);
            throw new ApiException(ApiErrorKind.Server, first.Err, first.St ?? 502);
        }

        int status = first.St ?? 200;
        var initialData = !string.IsNullOrEmpty(first.B) ? Convert.FromBase64String(first.B) : Array.Empty<byte>();
        bool firstEnded = first.Eof == true || first.T == "end";

        return (status, PumpLinesAsync(sid, active, ch, initialData, firstEnded, ct));
    }

    private async IAsyncEnumerable<string> PumpLinesAsync(
        string sid,
        ActiveConn active,
        Channel<E2EEInnerFrame> ch,
        byte[] initialData,
        bool firstEnded,
        [System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken ct)
    {
        var buf = new List<byte>();

        IEnumerable<string> DrainLines()
        {
            var lines = new List<string>();
            while (true)
            {
                int nl = buf.IndexOf(0x0A);
                if (nl < 0) break;
                int len = nl;
                if (len > 0 && buf[len - 1] == 0x0D) len--;
                lines.Add(Encoding.UTF8.GetString(buf.Take(len).ToArray()));
                buf.RemoveRange(0, nl + 1);
            }
            return lines;
        }

        try
        {
            if (initialData.Length > 0)
            {
                buf.AddRange(initialData);
                foreach (var l in DrainLines()) yield return l;
            }
            if (firstEnded)
            {
                if (buf.Count > 0) yield return Encoding.UTF8.GetString(buf.ToArray());
                yield break;
            }

            await foreach (var fr in ch.Reader.ReadAllAsync(ct))
            {
                if (!string.IsNullOrEmpty(fr.B))
                {
                    buf.AddRange(Convert.FromBase64String(fr.B));
                    foreach (var l in DrainLines()) yield return l;
                }
                if (fr.Eof == true || fr.T == "end") break;
            }

            if (buf.Count > 0) yield return Encoding.UTF8.GetString(buf.ToArray());
        }
        finally
        {
            _streams.TryRemove(sid, out _);
            _ = SendCancelAsync(sid, active);
        }
    }

    // MARK: - LAN-First Auto-Routing & WebSocket Loop

    private async Task<ActiveConn> EnsureConnectedAsync(CancellationToken ct)
    {
        if (_closed) throw new OperationCanceledException();
        if (_conn is { Ws.State: WebSocketState.Open } existing) return existing;

        await _connectLock.WaitAsync(ct);
        try
        {
            if (_closed) throw new OperationCanceledException();
            if (_conn is { Ws.State: WebSocketState.Open } existing2) return existing2;

            var active = await DialBestRouteAsync(ct);
            _conn = active;
            _ = Task.Run(() => ReadLoopAsync(active));
            _ = Task.Run(() => PingLoopAsync(active));
            return active;
        }
        finally
        {
            _connectLock.Release();
        }
    }

    private async Task<ActiveConn> DialBestRouteAsync(CancellationToken ct)
    {
        Exception? lastErr = null;
        var lanUri = Config.BuildLanWsUri();
        if (lanUri is not null)
        {
            try
            {
                return await DialAndProbeAsync(lanUri, TimeSpan.FromMilliseconds(600), isLan: true, ct);
            }
            catch (Exception ex)
            {
                lastErr = ex;
            }
        }

        var relayUri = Config.BuildRelayWsUri();
        if (relayUri is not null)
        {
            try
            {
                return await DialAndProbeAsync(relayUri, TimeSpan.FromSeconds(10), isLan: false, ct);
            }
            catch (Exception ex)
            {
                throw new ApiException(ApiErrorKind.Network, $"无法连接 E2EE 盲中继：{ex.Message}");
            }
        }

        if (lastErr is not null)
            throw new ApiException(ApiErrorKind.Network, $"局域网直连失败：{lastErr.Message}");
        throw new ApiException(ApiErrorKind.Invalid, "E2EE 连接码缺少可用的局域网或中继地址");
    }

    private async Task<ActiveConn> DialAndProbeAsync(Uri uri, TimeSpan timeout, bool isLan, CancellationToken ct)
    {
        var (sessionKey, ephPubB64) = DeriveSessionKey();
        var ws = new ClientWebSocket();
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);

        try
        {
            await ws.ConnectAsync(uri, cts.Token);
            var pingBytes = Encoding.UTF8.GetBytes("ping");
            await ws.SendAsync(pingBytes, WebSocketMessageType.Text, true, cts.Token);

            while (true)
            {
                var text = await ReceiveTextMessageAsync(ws, cts.Token);
                if (text is null) throw new IOException("WebSocket closed during probe");
                if (text.Trim() == "pong")
                    return new ActiveConn(ws, sessionKey, ephPubB64, isLan);
            }
        }
        catch
        {
            try { ws.Abort(); } catch { }
            ws.Dispose();
            throw;
        }
    }

    private async Task ReadLoopAsync(ActiveConn active)
    {
        try
        {
            while (!active.Cts.IsCancellationRequested && active.Ws.State == WebSocketState.Open)
            {
                var rawText = await ReceiveTextMessageAsync(active.Ws, active.Cts.Token);
                if (rawText is null) break;

                var trimmed = rawText.Trim();
                if (trimmed == "pong") continue;
                if (trimmed == "ping")
                {
                    await SendRawTextAsync(active, "pong", active.Cts.Token);
                    continue;
                }

                E2EEEnvelope? env;
                try { env = JsonSerializer.Deserialize<E2EEEnvelope>(rawText, FrogJson.Options); }
                catch { continue; }
                if (env is null) continue;

                if (!string.IsNullOrEmpty(env.Err))
                {
                    var msg = env.Err == "host_offline"
                        ? "主机不在线，请确认电脑上的 Frog Bot 正在运行"
                        : $"中继错误：{env.Err}";
                    FailAllStreams(new ApiException(ApiErrorKind.Network, msg));
                    continue;
                }

                byte[] plain;
                try { plain = OpenEnvelope(env, active.SessionKey); }
                catch { continue; }

                E2EEInnerFrame? frame;
                try { frame = JsonSerializer.Deserialize<E2EEInnerFrame>(plain, FrogJson.Options); }
                catch { continue; }
                if (frame is null || string.IsNullOrEmpty(frame.S)) continue;

                if (_streams.TryGetValue(frame.S, out var ch))
                {
                    ch.Writer.TryWrite(frame);
                    if (frame.Eof == true || frame.T == "end")
                    {
                        _streams.TryRemove(frame.S, out _);
                        ch.Writer.TryComplete();
                    }
                }
            }
        }
        catch
        {
            // handled below
        }
        HandleDisconnect(active.Id, new ApiException(ApiErrorKind.Network, "加密隧道已断开"));
    }

    private async Task PingLoopAsync(ActiveConn active)
    {
        try
        {
            while (!active.Cts.IsCancellationRequested)
            {
                await Task.Delay(TimeSpan.FromSeconds(25), active.Cts.Token);
                await SendRawTextAsync(active, "ping", active.Cts.Token);
            }
        }
        catch
        {
            if (!active.Cts.IsCancellationRequested)
                HandleDisconnect(active.Id, new ApiException(ApiErrorKind.Network, "心跳超时，正在重连"));
        }
    }

    private static async Task<string?> ReceiveTextMessageAsync(ClientWebSocket ws, CancellationToken ct)
    {
        var buffer = new byte[16 * 1024];
        using var ms = new MemoryStream();
        while (true)
        {
            var res = await ws.ReceiveAsync(buffer, ct);
            if (res.MessageType == WebSocketMessageType.Close) return null;
            if (res.Count > 0) ms.Write(buffer, 0, res.Count);
            if (res.EndOfMessage)
                return Encoding.UTF8.GetString(ms.GetBuffer(), 0, (int)ms.Length);
        }
    }

    private static async Task SendRawTextAsync(ActiveConn active, string text, CancellationToken ct)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        await active.SendLock.WaitAsync(ct);
        try
        {
            await active.Ws.SendAsync(bytes, WebSocketMessageType.Text, true, ct);
        }
        finally
        {
            active.SendLock.Release();
        }
    }

    private void ResetCurrentConnection()
    {
        var c = _conn;
        if (c is not null) HandleDisconnect(c.Id, new ApiException(ApiErrorKind.Network, "重连加密隧道"));
    }

    private void HandleDisconnect(Guid connId, Exception error)
    {
        var c = _conn;
        if (c is null || c.Id != connId) return;
        if (Interlocked.CompareExchange(ref _conn, null, c) != c) return;
        try { c.Cts.Cancel(); } catch { }
        try { c.Ws.Abort(); } catch { }
        try { c.Ws.Dispose(); } catch { }
        FailAllStreams(error);
    }

    private void FailAllStreams(Exception error)
    {
        foreach (var kv in _streams)
        {
            if (_streams.TryRemove(kv.Key, out var ch))
                ch.Writer.TryComplete(error);
        }
    }

    private async Task SendCancelAsync(string sid, ActiveConn active)
    {
        try
        {
            var fr = new E2EEInnerFrame { T = "cancel", S = sid };
            await SendEncryptedAsync(fr, active, CancellationToken.None);
        }
        catch { }
    }

    // MARK: - Crypto (与 Go internal/remote/e2ee_crypto.go 字节级一致)

    public (byte[] SessionKey, string EphPubB64) DeriveSessionKey()
    {
        var (ephPriv, ephPub) = X25519.GenerateKeyPair();
        var shared = X25519.ScalarMult(ephPriv, Config.ServerPub);

        var ikm = new byte[64];
        Buffer.BlockCopy(shared, 0, ikm, 0, 32);
        Buffer.BlockCopy(Config.Psk, 0, ikm, 32, 32);

        var salt = Encoding.UTF8.GetBytes("frog-e2ee-v1");
        var info = Encoding.UTF8.GetBytes($"{Config.HostId}|{Config.PeerId}");
        var key = HKDF.DeriveKey(HashAlgorithmName.SHA256, ikm, 32, salt, info);
        var ephPubB64 = E2EEConfig.EncodeBase64RawUrl(ephPub);
        return (key, ephPubB64);
    }

    private async Task SendEncryptedAsync(E2EEInnerFrame frame, ActiveConn active, CancellationToken ct)
    {
        var plaintext = JsonSerializer.SerializeToUtf8Bytes(frame, FrogJson.Options);
        var from = $"client:{Config.PeerId}";
        const string to = "host";
        var aad = Encoding.UTF8.GetBytes($"{from}|{to}|{active.EphPubB64}");

        var nonce = RandomNumberGenerator.GetBytes(12);
        var ctBytes = new byte[plaintext.Length];
        var tag = new byte[16];
        using (var gcm = new AesGcm(active.SessionKey, 16))
        {
            gcm.Encrypt(nonce, plaintext, ctBytes, tag, aad);
        }

        var ctAndTag = new byte[ctBytes.Length + 16];
        Buffer.BlockCopy(ctBytes, 0, ctAndTag, 0, ctBytes.Length);
        Buffer.BlockCopy(tag, 0, ctAndTag, ctBytes.Length, 16);

        var env = new E2EEEnvelope
        {
            To = to,
            From = from,
            Ep = active.EphPubB64,
            N = E2EEConfig.EncodeBase64RawUrl(nonce),
            C = E2EEConfig.EncodeBase64RawUrl(ctAndTag)
        };
        var wire = JsonSerializer.Serialize(env, FrogJson.Options);
        await SendRawTextAsync(active, wire, ct);
    }

    internal static byte[] OpenEnvelope(E2EEEnvelope env, byte[] key)
    {
        if (string.IsNullOrEmpty(env.From) || string.IsNullOrEmpty(env.To) ||
            string.IsNullOrEmpty(env.Ep) || string.IsNullOrEmpty(env.N) || string.IsNullOrEmpty(env.C))
            throw new ApiException(ApiErrorKind.Invalid, "无效的 E2EE 密文信封");

        var nonce = E2EEConfig.TryDecodeBase64Flexible(env.N);
        var ctAndTag = E2EEConfig.TryDecodeBase64Flexible(env.C);
        if (nonce is null || nonce.Length != 12 || ctAndTag is null || ctAndTag.Length < 16)
            throw new ApiException(ApiErrorKind.Invalid, "无效的 E2EE 密文信封长度");

        var ctLen = ctAndTag.Length - 16;
        var ct = ctAndTag.AsSpan(0, ctLen);
        var tag = ctAndTag.AsSpan(ctLen, 16);
        var aad = Encoding.UTF8.GetBytes($"{env.From}|{env.To}|{env.Ep}");
        var plain = new byte[ctLen];

        using var gcm = new AesGcm(key, 16);
        gcm.Decrypt(nonce, ct, tag, plain, aad);
        return plain;
    }

    private static string RandomStreamId() => Guid.NewGuid().ToString("N")[..12];
}
