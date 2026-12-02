using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Frog.Core;

public enum ApiErrorKind { Unauthorized, Server, Network, Invalid }

public sealed class ApiException : Exception
{
    public ApiErrorKind Kind { get; }
    public int? StatusCode { get; }

    public ApiException(ApiErrorKind kind, string message, int? statusCode = null) : base(message)
    {
        Kind = kind;
        StatusCode = statusCode;
    }

    public static ApiException Unauthorized() => new(ApiErrorKind.Unauthorized, "登录已过期，请重新登录", 401);
}

public sealed class ServerConfig
{
    [JsonPropertyName("id")] public Guid Id { get; set; } = Guid.NewGuid();
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("url")] public string Url { get; set; } = "";
    [JsonPropertyName("username")] public string Username { get; set; } = "";
    [JsonPropertyName("tunnelURI")] public string? TunnelUri { get; set; }
    [JsonPropertyName("isLocalHost")] public bool IsLocalHost { get; set; }

    [JsonIgnore] public bool IsTunneled => !string.IsNullOrWhiteSpace(TunnelUri);

    [JsonIgnore]
    public Uri? BaseUri => Uri.TryCreate(Url, UriKind.Absolute, out var u) ? u : null;

    [JsonIgnore]
    public bool IsLoopbackEndpoint => !IsTunneled && IsLoopback(BaseUri?.Host ?? "");

    [JsonIgnore]
    public string? TunnelBadge
    {
        get
        {
            if (string.IsNullOrWhiteSpace(TunnelUri)) return null;
            var low = TunnelUri.ToLowerInvariant();
            if (low.StartsWith("froge2ee://", StringComparison.Ordinal))
                return low.Contains("relay=", StringComparison.Ordinal) ? "E2EE·WSS" : "E2EE·局域网";
            return "加密隧道";
        }
    }

    [JsonIgnore]
    public bool IsInsecure
    {
        get
        {
            if (IsTunneled) return false;
            var u = BaseUri;
            return u is not null && u.Scheme.Equals("http", StringComparison.OrdinalIgnoreCase) && !IsLoopback(u.Host);
        }
    }

    public static (string Uri, string? ServerName)? ExtractTunnelUri(string? raw)
    {
        var trimmed = (raw ?? "").Trim();
        int idx = trimmed.IndexOf("froge2ee://", StringComparison.OrdinalIgnoreCase);
        if (idx < 0) return null;
        var tail = trimmed[idx..];
        int ws = tail.IndexOfAny([' ', '\t', '\r', '\n']);
        var candidate = ws > 0 ? tail[..ws] : tail;
        string? srvName = null;
        int hash = candidate.IndexOf('#');
        if (hash >= 0 && hash < candidate.Length - 1)
        {
            var decoded = Uri.UnescapeDataString(candidate[(hash + 1)..]).Trim();
            if (!string.IsNullOrEmpty(decoded)) srvName = decoded;
        }
        return (candidate, srvName);
    }

    public static bool IsLoopback(string? host)
    {
        var h = (host ?? "").Trim().ToLowerInvariant();
        return h == "localhost" || h.EndsWith(".localhost", StringComparison.Ordinal) ||
               h.StartsWith("127.", StringComparison.Ordinal) || h == "::1" || h == "[::1]" || h == "frog.internal";
    }

    public static Uri? Normalize(string? raw)
    {
        var s = (raw ?? "").Trim().TrimEnd('/');
        if (string.IsNullOrEmpty(s)) return null;
        if (!s.Contains("://", StringComparison.Ordinal))
        {
            var hostPort = s.Split('/')[0];
            var host = hostPort.Split(':')[0];
            bool isIp = !string.IsNullOrEmpty(host) && host.All(c => char.IsDigit(c) || c == '.');
            bool plain = hostPort.Contains(':') || isIp || IsLoopback(host);
            s = (plain ? "http://" : "https://") + s;
        }
        if (!Uri.TryCreate(s, UriKind.Absolute, out var u)) return null;
        if (!u.Scheme.Equals("http", StringComparison.OrdinalIgnoreCase) &&
            !u.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase)) return null;
        if (string.IsNullOrEmpty(u.Host)) return null;
        return u;
    }
}

public static class FrogDataPaths
{
    public static string AppDataDir
    {
        get
        {
            var root = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            if (string.IsNullOrEmpty(root)) root = Path.GetTempPath();
            var dir = Path.Combine(root, "Frog");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }
}

/// <summary>
/// 按服务器 ID 隔离保存 `frogbot_session` Cookie 至 `%APPDATA%\Frog\sessions.json`。
/// </summary>
public static class SessionVault
{
    private static readonly object LockObj = new();
    private static string FilePath => Path.Combine(FrogDataPaths.AppDataDir, "sessions.json");

    public static Dictionary<string, string> Load()
    {
        lock (LockObj)
        {
            try
            {
                if (!File.Exists(FilePath)) return new();
                var text = File.ReadAllText(FilePath, Encoding.UTF8);
                return JsonSerializer.Deserialize<Dictionary<string, string>>(text) ?? new();
            }
            catch
            {
                return new();
            }
        }
    }

    public static string? Get(Guid id) => Load().GetValueOrDefault(id.ToString("D"));

    public static void Set(Guid id, string? cookie)
    {
        lock (LockObj)
        {
            var map = Load();
            var key = id.ToString("D");
            if (string.IsNullOrEmpty(cookie)) map.Remove(key);
            else map[key] = cookie;
            try
            {
                var tmp = FilePath + ".tmp";
                File.WriteAllText(tmp, JsonSerializer.Serialize(map), Encoding.UTF8);
                File.Move(tmp, FilePath, overwrite: true);
            }
            catch { }
        }
    }
}

/// <summary>
/// 与单台 Frog 后端通信（自动路由直连 HTTP/HTTPS 或 E2EE 加密隧道）：
/// 支持普通 REST、Cookie 登录、Multipart 文件上传、原始二进制读取与 SSE 事件流。
/// </summary>
public sealed class ServerClient : IDisposable
{
    public const string CookieName = "frogbot_session";

    public ServerConfig Config { get; private set; }
    public string? Cookie { get; private set; }
    public E2EETunnel? Tunnel { get; }
    private readonly string? _tunnelBootError;
    private readonly HttpClient _http;
    private readonly HttpClient _streamHttp;

    public ServerClient(ServerConfig config)
    {
        Config = config;
        Cookie = SessionVault.Get(config.Id);

        if (!string.IsNullOrWhiteSpace(config.TunnelUri))
        {
            try
            {
                var parsed = E2EEConfig.Parse(config.TunnelUri);
                Tunnel = new E2EETunnel(parsed, E2EETunnel.DefaultDeviceName());
            }
            catch (Exception ex)
            {
                _tunnelBootError = ex.Message;
            }
        }

        var handler = new SocketsHttpHandler
        {
            UseCookies = false,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate,
            MaxConnectionsPerServer = 64,
            PooledConnectionLifetime = TimeSpan.FromMinutes(5)
        };
        _http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(30) };

        var streamHandler = new SocketsHttpHandler
        {
            UseCookies = false,
            MaxConnectionsPerServer = 64,
            PooledConnectionLifetime = TimeSpan.FromMinutes(30)
        };
        _streamHttp = new HttpClient(streamHandler) { Timeout = Timeout.InfiniteTimeSpan };
    }

    public bool HasSession => Config.IsTunneled || !string.IsNullOrEmpty(Cookie);

    public void UpdateConfig(ServerConfig next) => Config = next;

    public void ForgetSession()
    {
        Cookie = null;
        SessionVault.Set(Config.Id, null);
    }

    public void Dispose()
    {
        _http.Dispose();
        _streamHttp.Dispose();
        if (Tunnel is not null) _ = Tunnel.DisposeAsync();
    }

    // MARK: - URL 构建

    public string BuildRelativePath(string path, IEnumerable<(string Key, string Value)>? query = null)
    {
        var basePath = Config.BaseUri?.AbsolutePath.TrimEnd('/') ?? "";
        var clean = path.StartsWith('/') ? path : "/" + path;
        var full = basePath + clean;
        if (query is null) return full;
        var pairs = query
            .Where(kv => !string.IsNullOrEmpty(kv.Key))
            .Select(kv => $"{Uri.EscapeDataString(kv.Key)}={Uri.EscapeDataString(kv.Value)}")
            .ToList();
        return pairs.Count == 0 ? full : $"{full}?{string.Join("&", pairs)}";
    }

    public Uri BuildUri(string path, IEnumerable<(string Key, string Value)>? query = null)
    {
        var rel = BuildRelativePath(path, query);
        var b = Config.BaseUri ?? new Uri("http://127.0.0.1:8080");
        var root = $"{b.Scheme}://{b.Authority}";
        return new Uri(root + rel);
    }

    private Dictionary<string, string> DefaultHeaders(string accept = "application/json")
    {
        var h = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["Accept"] = accept
        };
        if (!string.IsNullOrEmpty(Cookie))
            h["Cookie"] = $"{CookieName}={Cookie}";
        return h;
    }

    // MARK: - 核心请求执行

    private async Task<(int Status, Dictionary<string, string> Headers, byte[] Body)> ExecuteRawAsync(
        string method,
        string path,
        IEnumerable<(string Key, string Value)>? query = null,
        byte[]? body = null,
        string? contentType = null,
        string accept = "application/json",
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        if (Config.IsTunneled)
        {
            if (Tunnel is null)
                throw new ApiException(ApiErrorKind.Invalid, _tunnelBootError ?? "E2EE 加密隧道未就绪");
            var rel = BuildRelativePath(path, query);
            var h = DefaultHeaders(accept);
            if (!string.IsNullOrEmpty(contentType)) h["Content-Type"] = contentType;
            return await Tunnel.RequestAsync(method, rel, h, body, timeout, ct);
        }

        using var req = new HttpRequestMessage(new HttpMethod(method), BuildUri(path, query));
        req.Headers.TryAddWithoutValidation("Accept", accept);
        if (!string.IsNullOrEmpty(Cookie))
            req.Headers.TryAddWithoutValidation("Cookie", $"{CookieName}={Cookie}");
        if (body is not null)
        {
            req.Content = new ByteArrayContent(body);
            if (!string.IsNullOrEmpty(contentType))
                req.Content.Headers.TryAddWithoutValidation("Content-Type", contentType);
        }

        using var cts = timeout.HasValue
            ? CancellationTokenSource.CreateLinkedTokenSource(ct)
            : null;
        if (cts is not null) cts.CancelAfter(timeout!.Value);
        var token = cts?.Token ?? ct;

        try
        {
            using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseContentRead, token);
            var respBytes = await resp.Content.ReadAsByteArrayAsync(token);
            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var h in resp.Headers)
                headers[h.Key] = string.Join("; ", h.Value);
            foreach (var h in resp.Content.Headers)
                headers[h.Key] = string.Join("; ", h.Value);
            CaptureCookie(resp);
            return ((int)resp.StatusCode, headers, respBytes);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (OperationCanceledException)
        {
            throw new ApiException(ApiErrorKind.Network, "请求超时");
        }
        catch (Exception ex)
        {
            throw new ApiException(ApiErrorKind.Network, ex.Message);
        }
    }

    private void CaptureCookie(HttpResponseMessage resp)
    {
        if (!resp.Headers.TryGetValues("Set-Cookie", out var values)) return;
        foreach (var raw in values)
        {
            ExtractCookieString(raw);
        }
    }

    private void CaptureCookie(Dictionary<string, string> headers)
    {
        if (headers.TryGetValue("Set-Cookie", out var raw))
            ExtractCookieString(raw);
    }

    private void ExtractCookieString(string raw)
    {
        foreach (var part in raw.Split(';'))
        {
            var p = part.Trim();
            if (p.StartsWith(CookieName + "=", StringComparison.OrdinalIgnoreCase))
            {
                var val = p[(CookieName.Length + 1)..].Trim();
                if (!string.IsNullOrEmpty(val))
                {
                    Cookie = val;
                    SessionVault.Set(Config.Id, val);
                }
            }
        }
    }

    private static void ThrowIfError(int status, byte[] body)
    {
        if (status == 401) throw ApiException.Unauthorized();
        if (status is >= 200 and < 300) return;

        string msg = $"HTTP {status}";
        if (body.Length > 0)
        {
            var text = Encoding.UTF8.GetString(body).Trim();
            var parsed = FrogJson.TryParse(text);
            if (parsed.HasValue)
            {
                var err = parsed.Value.Prop("error").StrOrNull()
                    ?? parsed.Value.Prop("message").StrOrNull();
                if (!string.IsNullOrWhiteSpace(err)) msg = err;
            }
            else if (!string.IsNullOrWhiteSpace(text))
            {
                msg = text.Length > 200 ? text[..200] : text;
            }
        }
        throw new ApiException(ApiErrorKind.Server, msg, status);
    }

    // MARK: - 公开强类型 API

    public async Task<T> GetAsync<T>(
        string path,
        IEnumerable<(string Key, string Value)>? query = null,
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        var (st, hdr, data) = await ExecuteRawAsync("GET", path, query, timeout: timeout, ct: ct);
        CaptureCookie(hdr);
        ThrowIfError(st, data);
        if (data.Length == 0) return default!;
        return JsonSerializer.Deserialize<T>(data, FrogJson.Options)
            ?? throw new ApiException(ApiErrorKind.Invalid, $"无法解析响应：{path}");
    }

    public async Task<byte[]> DataAsync(
        string path,
        IEnumerable<(string Key, string Value)>? query = null,
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        var (st, hdr, data) = await ExecuteRawAsync("GET", path, query, accept: "*/*", timeout: timeout, ct: ct);
        CaptureCookie(hdr);
        ThrowIfError(st, data);
        return data;
    }

    public async Task<JsonElement> PostJsonAsync(
        string path,
        object? body = null,
        string method = "POST",
        IEnumerable<(string Key, string Value)>? query = null,
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        byte[]? bytes = body is null ? null : JsonSerializer.SerializeToUtf8Bytes(body, FrogJson.Options);
        var (st, hdr, data) = await ExecuteRawAsync(method, path, query, bytes, bytes is null ? null : "application/json", timeout: timeout, ct: ct);
        CaptureCookie(hdr);
        ThrowIfError(st, data);
        if (data.Length == 0) return default;
        return FrogJson.TryParse(Encoding.UTF8.GetString(data)) ?? default;
    }

    public async Task<T> SendAsync<T>(
        string method,
        string path,
        object? body = null,
        IEnumerable<(string Key, string Value)>? query = null,
        TimeSpan? timeout = null,
        CancellationToken ct = default)
    {
        byte[]? bytes = body is null ? null : JsonSerializer.SerializeToUtf8Bytes(body, FrogJson.Options);
        var (st, hdr, data) = await ExecuteRawAsync(method, path, query, bytes, bytes is null ? null : "application/json", timeout: timeout, ct: ct);
        CaptureCookie(hdr);
        ThrowIfError(st, data);
        if (data.Length == 0) return default!;
        return JsonSerializer.Deserialize<T>(data, FrogJson.Options)
            ?? throw new ApiException(ApiErrorKind.Invalid, $"无法解析响应：{path}");
    }

    public async Task<Attachment> UploadAsync(string path, string filePath, CancellationToken ct = default)
    {
        var fileBytes = await File.ReadAllBytesAsync(filePath, ct);
        var fileName = Path.GetFileName(filePath);
        var boundary = "----FrogWin" + Guid.NewGuid().ToString("N");
        using var ms = new MemoryStream();
        void WriteStr(string s)
        {
            var b = Encoding.UTF8.GetBytes(s);
            ms.Write(b, 0, b.Length);
        }

        WriteStr($"--{boundary}\r\n");
        WriteStr($"Content-Disposition: form-data; name=\"file\"; filename=\"{fileName.Replace("\"", "_")}\"\r\n");
        WriteStr("Content-Type: application/octet-stream\r\n\r\n");
        ms.Write(fileBytes, 0, fileBytes.Length);
        WriteStr($"\r\n--{boundary}--\r\n");

        var (st, hdr, data) = await ExecuteRawAsync(
            "POST", path,
            body: ms.ToArray(),
            contentType: $"multipart/form-data; boundary={boundary}",
            timeout: TimeSpan.FromMinutes(3),
            ct: ct);
        CaptureCookie(hdr);
        ThrowIfError(st, data);
        var parsed = FrogJson.TryParse(Encoding.UTF8.GetString(data));
        if (!parsed.HasValue) throw new ApiException(ApiErrorKind.Invalid, "上传响应解析失败");
        return new Attachment(parsed.Value);
    }

    // MARK: - SSE 事件流

    public async Task<(int Status, IAsyncEnumerable<string> Lines)> StreamLinesAsync(
        string path,
        IEnumerable<(string Key, string Value)>? query = null,
        CancellationToken ct = default)
    {
        if (Config.IsTunneled)
        {
            if (Tunnel is null)
                throw new ApiException(ApiErrorKind.Invalid, _tunnelBootError ?? "E2EE 加密隧道未就绪");
            var rel = BuildRelativePath(path, query);
            return await Tunnel.StreamSseAsync(rel, DefaultHeaders("text/event-stream"), ct);
        }

        var req = new HttpRequestMessage(HttpMethod.Get, BuildUri(path, query));
        req.Headers.TryAddWithoutValidation("Accept", "text/event-stream");
        if (!string.IsNullOrEmpty(Cookie))
            req.Headers.TryAddWithoutValidation("Cookie", $"{CookieName}={Cookie}");

        var resp = await _streamHttp.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        int status = (int)resp.StatusCode;
        if (status != 200)
        {
            resp.Dispose();
            return (status, EmptyLines());
        }

        return (status, ReadHttpLinesAsync(resp, ct));
    }

    private static async IAsyncEnumerable<string> EmptyLines()
    {
        await Task.CompletedTask;
        yield break;
    }

    private static async IAsyncEnumerable<string> ReadHttpLinesAsync(
        HttpResponseMessage resp,
        [System.Runtime.CompilerServices.EnumeratorCancellation] CancellationToken ct)
    {
        using (resp)
        await using (var stream = await resp.Content.ReadAsStreamAsync(ct))
        using (var reader = new StreamReader(stream, Encoding.UTF8))
        {
            while (!ct.IsCancellationRequested)
            {
                var line = await reader.ReadLineAsync(ct);
                if (line is null) break;
                yield return line;
            }
        }
    }

    // MARK: - 健康检查与认证

    public async Task<bool> HealthAsync(CancellationToken ct = default)
    {
        try
        {
            var (st, _, _) = await ExecuteRawAsync("GET", "/api/health", timeout: TimeSpan.FromSeconds(5), ct: ct);
            return st is >= 200 and < 300;
        }
        catch { return false; }
    }

    public Task<AuthInfo> AuthMeAsync(CancellationToken ct = default) =>
        GetAsync<AuthInfo>("/api/auth/me", timeout: TimeSpan.FromSeconds(8), ct: ct);

    public async Task LoginAsync(string username, string password, CancellationToken ct = default)
    {
        await PostJsonAsync("/api/auth/login", new { username, password }, timeout: TimeSpan.FromSeconds(12), ct: ct);
    }

    public async Task LogoutAsync(CancellationToken ct = default)
    {
        try { await PostJsonAsync("/api/auth/logout", timeout: TimeSpan.FromSeconds(5), ct: ct); } catch { }
        ForgetSession();
    }
}
