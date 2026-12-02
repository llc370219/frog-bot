using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Frog.Core;

public static class Stamp
{
    public static double Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();

    public static double Ms(string? iso)
    {
        if (string.IsNullOrWhiteSpace(iso)) return 0;
        if (DateTimeOffset.TryParse(iso, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var dto))
            return dto.ToUnixTimeMilliseconds();
        if (DateTimeOffset.TryParse(iso, out var dto2))
            return dto2.ToUnixTimeMilliseconds();
        return 0;
    }
}

public static partial class Fmt
{
    private static readonly string[] Weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"];

    public static string Dur(double ms)
    {
        int s = Math.Max(0, (int)Math.Round(ms / 1000.0));
        if (s < 60) return $"{s} 秒";
        int m = s / 60;
        if (m < 60) return $"{m} 分 {s % 60} 秒";
        return $"{m / 60} 小时 {m % 60} 分";
    }

    public static string Clock(double ms)
    {
        int s = Math.Max(0, (int)(ms / 1000.0));
        return $"{s / 60}:{s % 60:D2}";
    }

    public static string Ago(double ms) =>
        ms < 60_000
            ? $"{Math.Max(1, (int)Math.Round(ms / 1000.0))} 秒前"
            : $"{Math.Max(1, (int)Math.Round(ms / 60_000.0))} 分钟前";

    public static string Size(long n)
    {
        if (n < 1024) return $"{n} B";
        if (n < 1024 * 1024) return $"{n / 1024} KB";
        return $"{n / (1024.0 * 1024.0):0.0} MB";
    }

    public static string Base(string path)
    {
        if (string.IsNullOrEmpty(path)) return "";
        var clean = path.TrimEnd('/', '\\');
        int idx = clean.LastIndexOfAny(['/', '\\']);
        return idx >= 0 ? clean[(idx + 1)..] : clean;
    }

    public static string LocalTime(double ms)
    {
        if (ms <= 0) return "";
        var local = DateTimeOffset.FromUnixTimeMilliseconds((long)ms).ToLocalTime();
        var today = DateTime.Today;
        return local.Date == today
            ? local.ToString("HH:mm", CultureInfo.InvariantCulture)
            : local.ToString("M月d日 HH:mm", CultureInfo.InvariantCulture);
    }

    /// <summary>
    /// 首页列表时间（与 macOS / iOS 端一致）：今天 08:17、昨天、一周内星期几、本年 M月d日。
    /// </summary>
    public static string ChatListTime(double ms)
    {
        if (ms <= 0) return "";
        var local = DateTimeOffset.FromUnixTimeMilliseconds((long)ms).ToLocalTime();
        var today = DateTime.Today;
        if (local.Date == today) return local.ToString("HH:mm", CultureInfo.InvariantCulture);
        if (local.Date == today.AddDays(-1)) return "昨天";
        var daysAgo = (today - local.Date).Days;
        if (daysAgo is > 1 and < 7) return Weekdays[(int)local.DayOfWeek];
        if (local.Year == today.Year) return local.ToString("M月d日", CultureInfo.InvariantCulture);
        return local.ToString("yyyy/M/d", CultureInfo.InvariantCulture);
    }

    public static string IsoListTime(string? iso)
    {
        double ms = Stamp.Ms(iso);
        return ms > 0 ? ChatListTime(ms) : "";
    }

    private static readonly (Regex Pattern, string Verb)[] ShellKinds =
    [
        (new Regex(@"\b(go test|npm (run )?test|pytest|cargo test|jest|vitest|dotnet test)\b", RegexOptions.Compiled), "运行测试"),
        (new Regex(@"\b(go build|npm run build|make|cargo build|tsc|dotnet build)\b", RegexOptions.Compiled), "构建项目"),
        (new Regex(@"\b(go run|node|python3?|\./)\S*", RegexOptions.Compiled), "运行程序"),
        (new Regex(@"\b(npm|pnpm|yarn|pip3?|go get|apt(-get)?|winget|choco) (i|install|add)\b", RegexOptions.Compiled), "安装依赖"),
        (new Regex(@"^git\b", RegexOptions.Compiled), "Git 操作"),
        (new Regex(@"\b(curl|wget)\b", RegexOptions.Compiled), "访问网络"),
        (new Regex(@"^(ls|dir|tree|find)\b", RegexOptions.Compiled), "查看文件"),
        (new Regex(@"^(cat|type|head|tail|less|wc)\b", RegexOptions.Compiled), "查看内容"),
        (new Regex(@"^(rm|del|mv|cp|mkdir)\b", RegexOptions.Compiled), "整理文件")
    ];

    public static (string Verb, string Target) Describe(string tool, JsonElement args)
    {
        switch (tool)
        {
            case "run_agent_cli": return ("运行", args.Prop("cli").StrOrNull() ?? "外部 Agent");
            case "read_file": return ("读取", Base(args.Prop("path").Str()));
            case "write_file": return ("写入", Base(args.Prop("path").Str()));
            case "edit_file": return ("修改", Base(args.Prop("path").Str()));
            case "list_dir":
                var p = args.Prop("path").Str();
                return ("查看目录", string.IsNullOrEmpty(p) || p == "." ? "工作区" : p);
            case "grep": return ("搜索", $"「{args.Prop("pattern").Str()}」");
            case "shell":
                var c = args.Prop("command").Str().Trim();
                var verb = ShellKinds.FirstOrDefault(k => k.Pattern.IsMatch(c)).Verb ?? "执行命令";
                return (verb, c.Length > 60 ? c[..57] + "…" : c);
            default:
                return (tool, "");
        }
    }

    public static string StepText(Step s)
    {
        var (verb, target) = Describe(s.Tool, s.Args);
        return verb + (!string.IsNullOrEmpty(target) && s.Tool != "shell" ? " " + target : "");
    }

    public static string NowDoing(BotTask t)
    {
        if (t.Awaiting > 0) return "等你确认一个操作";
        if (t.Pausing) return "正在暂停（做完这一步就停）";
        var cur = t.Steps.LastOrDefault(s => !s.Done);
        if (cur is not null) return "正在" + StepText(cur);
        if (!string.IsNullOrEmpty(t.Text)) return "正在整理结果";
        if (!string.IsNullOrEmpty(t.Thinking)) return "正在思考下一步";
        return t.Steps.Count == 0 ? "正在看要做什么" : "正在想下一步";
    }

    private static readonly string[] LivePrefixes =
        ["查看了", "读取了", "搜索了", "请求", "派出了", "写入了", "停止了", "暂停了", "恢复了", "排上了"];

    public static string LiveToolLabel(string label)
    {
        foreach (var p in LivePrefixes)
        {
            if (label.StartsWith(p, StringComparison.Ordinal))
            {
                var verb = p.Replace("了", "");
                return $"正在{verb}{label[p.Length..]}…";
            }
        }
        return label + "…";
    }
}
