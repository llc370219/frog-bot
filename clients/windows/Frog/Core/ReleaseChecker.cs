using System.Net.Http;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Frog.Core;

/// <summary>
/// 始终可用的 Windows 客户端更新检查（直连 GitHub Releases 最新版本，语义化版本对比）。
/// </summary>
public sealed class ClientReleaseChecker
{
    public static ClientReleaseChecker Shared { get; } = new();

    public bool Checking { get; private set; }
    public string? StatusText { get; private set; }
    public bool HasUpdate { get; private set; }
    public string? ReleaseUrl { get; private set; }

    public event Action? Changed;

    public string CurrentVersion
    {
        get
        {
            var attr = Assembly.GetExecutingAssembly()
                .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
            if (!string.IsNullOrWhiteSpace(attr))
            {
                int plus = attr.IndexOf('+');
                return plus > 0 ? attr[..plus] : attr;
            }
            var v = Assembly.GetExecutingAssembly().GetName().Version;
            return v is not null ? $"{v.Major}.{v.Minor}.{v.Build}" : "0.1.13";
        }
    }

    private sealed class GhRelease
    {
        [JsonPropertyName("tag_name")] public string TagName { get; set; } = "";
        [JsonPropertyName("html_url")] public string? HtmlUrl { get; set; }
    }

    public async Task CheckGitHubReleaseAsync()
    {
        if (Checking) return;
        Checking = true;
        StatusText = "正在检查最新版本…";
        HasUpdate = false;
        ReleaseUrl = null;
        Changed?.Invoke();

        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
            using var req = new HttpRequestMessage(HttpMethod.Get, "https://api.github.com/repos/llc370219/frog-bot/releases/latest");
            req.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            req.Headers.TryAddWithoutValidation("User-Agent", $"frog-windows/{CurrentVersion}");

            using var resp = await http.SendAsync(req);
            if (!resp.IsSuccessStatusCode)
            {
                StatusText = $"检查失败（HTTP {(int)resp.StatusCode}），请稍后重试";
                return;
            }

            var json = await resp.Content.ReadAsStringAsync();
            var rel = JsonSerializer.Deserialize<GhRelease>(json, FrogJson.Options);
            if (rel is null || string.IsNullOrWhiteSpace(rel.TagName))
            {
                StatusText = "未解析到发布版本信息";
                return;
            }

            var latest = rel.TagName.Trim().TrimStart('v', 'V');
            ReleaseUrl = rel.HtmlUrl;
            if (IsNewer(latest, CurrentVersion))
            {
                HasUpdate = true;
                StatusText = $"发现新版本 v{latest}";
            }
            else
            {
                HasUpdate = false;
                StatusText = $"已是最新版本（v{CurrentVersion}）";
            }
        }
        catch (Exception ex)
        {
            StatusText = $"检查失败：{ex.Message}";
        }
        finally
        {
            Checking = false;
            Changed?.Invoke();
        }
    }

    public static bool IsNewer(string candidate, string current)
    {
        static int[] Parts(string s) => s.Split('.')
            .Select(seg =>
            {
                var digits = new string(seg.TakeWhile(char.IsDigit).ToArray());
                return int.TryParse(digits, out var n) ? n : 0;
            }).ToArray();

        var a = Parts(candidate);
        var b = Parts(current);
        int n = Math.Max(a.Length, b.Length);
        for (int i = 0; i < n; i++)
        {
            int va = i < a.Length ? a[i] : 0;
            int vb = i < b.Length ? b[i] : 0;
            if (va != vb) return va > vb;
        }
        return false;
    }
}
