using System.Text.Json;
using System.Text.Json.Serialization;

namespace Frog.Core;

/// <summary>
/// 统一 JSON 序列化配置与轻量动态读取扩展（用于 SSE 事件流与后端 DTO）。
/// </summary>
public static class FrogJson
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNameCaseInsensitive = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        NumberHandling = JsonNumberHandling.AllowReadingFromString
    };

    public static JsonElement? TryParse(string raw)
    {
        try
        {
            using var doc = JsonDocument.Parse(raw);
            return doc.RootElement.Clone();
        }
        catch
        {
            return null;
        }
    }

    public static JsonElement Prop(this JsonElement el, string name)
    {
        if (el.ValueKind == JsonValueKind.Object && el.TryGetProperty(name, out var val))
            return val;
        return default;
    }

    public static string Str(this JsonElement el) => el.ValueKind switch
    {
        JsonValueKind.String => el.GetString() ?? "",
        JsonValueKind.Number => el.GetRawText(),
        JsonValueKind.True => "true",
        JsonValueKind.False => "false",
        _ => ""
    };

    public static string? StrOrNull(this JsonElement el) =>
        el.ValueKind == JsonValueKind.String ? el.GetString() : null;

    public static bool Bool(this JsonElement el) => el.ValueKind switch
    {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        JsonValueKind.String => bool.TryParse(el.GetString(), out var b) && b,
        JsonValueKind.Number => el.TryGetInt64(out var n) && n != 0,
        _ => false
    };

    public static double? DoubleOrNull(this JsonElement el)
    {
        if (el.ValueKind == JsonValueKind.Number && el.TryGetDouble(out var d)) return d;
        if (el.ValueKind == JsonValueKind.String && double.TryParse(el.GetString(), out var ds)) return ds;
        return null;
    }

    public static int? IntOrNull(this JsonElement el)
    {
        if (el.ValueKind == JsonValueKind.Number && el.TryGetInt32(out var i)) return i;
        if (el.ValueKind == JsonValueKind.Number && el.TryGetDouble(out var d)) return (int)d;
        if (el.ValueKind == JsonValueKind.String && int.TryParse(el.GetString(), out var s)) return s;
        return null;
    }

    public static long Long(this JsonElement el)
    {
        if (el.ValueKind == JsonValueKind.Number && el.TryGetInt64(out var i)) return i;
        if (el.ValueKind == JsonValueKind.Number && el.TryGetDouble(out var d)) return (long)d;
        return 0;
    }

    public static List<JsonElement> ArrayItems(this JsonElement el)
    {
        var list = new List<JsonElement>();
        if (el.ValueKind != JsonValueKind.Array) return list;
        foreach (var item in el.EnumerateArray()) list.Add(item.Clone());
        return list;
    }

    public static List<string> StringArray(this JsonElement el)
    {
        var list = new List<string>();
        if (el.ValueKind != JsonValueKind.Array) return list;
        foreach (var item in el.EnumerateArray())
        {
            var s = item.StrOrNull();
            if (s is not null) list.Add(s);
        }
        return list;
    }

    public static bool IsNullOrUndefined(this JsonElement el) =>
        el.ValueKind is JsonValueKind.Undefined or JsonValueKind.Null;
}

// ---------- 基础设备 / Bot 模型 ----------

public sealed class BotProfile
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("instructions")] public string? Instructions { get; set; }
    [JsonPropertyName("avatarSlot")] public int? AvatarSlot { get; set; }

    public static int ComputeSlot(string id)
    {
        uint h = 0x811c9dc5;
        foreach (char c in id)
        {
            h = (h ^ c) * 0x01000193;
        }
        return (int)(h % 224u);
    }

    public string ResolveAvatarFile()
    {
        int n = Math.Abs((AvatarSlot ?? ComputeSlot(Id)) % 224);
        return $"avatar-{n + 1:D3}.webp";
    }
}

public sealed class DeviceGroup
{
    [JsonPropertyName("id")] public string Id { get; set; } = "local";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("online")] public bool Online { get; set; } = true;
    [JsonPropertyName("bots")] public List<BotProfile> Bots { get; set; } = new();
}

public sealed class AuthInfo
{
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("authenticated")] public bool? Authenticated { get; set; }
    [JsonPropertyName("username")] public string? Username { get; set; }
}

public sealed class BotInfo
{
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("chat_model")] public string? ChatModel { get; set; }
    [JsonPropertyName("agent_model")] public string? AgentModel { get; set; }
    [JsonPropertyName("policy")] public string? Policy { get; set; }
    [JsonPropertyName("max_concurrent")] public int? MaxConcurrent { get; set; }
    [JsonPropertyName("stall_sec")] public int? StallSec { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }
}

public sealed class Attachment
{
    [JsonPropertyName("path")] public string Path { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("mime")] public string? Mime { get; set; }

    public Attachment() { }

    public Attachment(JsonElement j)
    {
        Path = j.Prop("path").Str();
        Name = j.Prop("name").StrOrNull() ?? Fmt.Base(Path);
        Size = j.Prop("size").Long();
        Mime = j.Prop("mime").StrOrNull();
    }

    [JsonIgnore]
    public bool IsImage
    {
        get
        {
            if (!string.IsNullOrEmpty(Mime))
                return Mime.StartsWith("image/", StringComparison.OrdinalIgnoreCase)
                    && !Mime.Contains("svg", StringComparison.OrdinalIgnoreCase);
            var ext = System.IO.Path.GetExtension(Name).TrimStart('.').ToLowerInvariant();
            return ext is "png" or "jpg" or "jpeg" or "gif" or "webp" or "bmp";
        }
    }

    public Dictionary<string, object?> ToPayload()
    {
        var d = new Dictionary<string, object?> { ["path"] = Path, ["name"] = Name, ["size"] = Size };
        if (!string.IsNullOrEmpty(Mime)) d["mime"] = Mime;
        return d;
    }
}

public sealed record BotRef(Guid ServerId, string DeviceId, string BotId)
{
    public string Key => $"{ServerId:D}|{DeviceId}|{BotId}";

    public static BotRef? FromKey(string? key)
    {
        if (string.IsNullOrWhiteSpace(key)) return null;
        var parts = key.Split('|');
        if (parts.Length != 3 || !Guid.TryParse(parts[0], out var sid)) return null;
        return new BotRef(sid, parts[1], parts[2]);
    }
}

public sealed record CodingSelection(Guid ServerId, string ProjectId, string SessionId)
{
    public string Key => $"{ServerId:D}|{ProjectId}|{SessionId}";
}

// ---------- Bot 时间线实体 ----------

public sealed class Card
{
    public string Id { get; set; } = "";
    public string Question { get; set; } = "";
    public List<string> Options { get; set; } = new();
    public string Status { get; set; } = "pending"; // pending | answered | dismissed
    public string? Answer { get; set; }

    public Card() { }
    public Card(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Question = j.Prop("question").Str();
        Options = j.Prop("options").StringArray();
        Status = j.Prop("status").StrOrNull() ?? "pending";
        Answer = j.Prop("answer").StrOrNull();
    }
}

public sealed class SecretRequest
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string? Description { get; set; }
    public string Status { get; set; } = "pending"; // pending | saved | cancelled
    public bool Exists { get; set; }

    public SecretRequest() { }
    public SecretRequest(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Name = j.Prop("name").Str();
        Description = j.Prop("description").StrOrNull();
        Status = j.Prop("status").StrOrNull() ?? "pending";
        Exists = j.Prop("exists").Bool();
    }
}

public sealed record Reaction(string By, string Emoji);

public sealed class Msg
{
    public string Id { get; set; } = "";
    public string Role { get; set; } = ""; // user | assistant
    public string Text { get; set; } = "";
    public Card? Card { get; set; }
    public SecretRequest? Secret { get; set; }
    public List<string> Tools { get; set; } = new();
    public string CreatedAt { get; set; } = "";
    public double Created { get; set; }
    public string? Thinking { get; set; }
    public double? ThinkingMs { get; set; }
    public List<Attachment> Files { get; set; } = new();
    public List<Reaction> Reactions { get; set; } = new();

    public Msg() { }
    public Msg(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Role = j.Prop("role").Str();
        Text = j.Prop("text").Str();
        var c = j.Prop("card");
        Card = c.IsNullOrUndefined() ? null : new Card(c);
        var s = j.Prop("secret");
        Secret = s.IsNullOrUndefined() ? null : new SecretRequest(s);
        Tools = j.Prop("tools").StringArray();
        CreatedAt = j.Prop("created_at").Str();
        Created = Stamp.Ms(j.Prop("created_at").StrOrNull());
        Thinking = j.Prop("thinking").StrOrNull();
        ThinkingMs = j.Prop("thinking_ms").DoubleOrNull();
        Files = j.Prop("files").ArrayItems().Select(x => new Attachment(x)).ToList();
        Reactions = j.Prop("reactions").ArrayItems()
            .Select(x => new Reaction(x.Prop("by").Str(), x.Prop("emoji").Str()))
            .ToList();
    }
}

public sealed class Step
{
    public string Id { get; set; } = "";
    public string Tool { get; set; } = "";
    public JsonElement Args { get; set; }
    public string Thought { get; set; } = "";
    public string? Output { get; set; }
    public bool Error { get; set; }
    public bool Denied { get; set; }
    public bool Done { get; set; }
    public double At { get; set; }
    public double? DoneAt { get; set; }
}

public enum BotTaskStatus
{
    Queued, Running, Paused, Completed, Failed, Cancelled
}

public static class BotTaskStatusExt
{
    public static bool IsTerminal(this BotTaskStatus s) =>
        s is BotTaskStatus.Completed or BotTaskStatus.Failed or BotTaskStatus.Cancelled;

    public static BotTaskStatus? Parse(string? raw) => raw?.ToLowerInvariant() switch
    {
        "queued" => BotTaskStatus.Queued,
        "running" => BotTaskStatus.Running,
        "paused" => BotTaskStatus.Paused,
        "completed" => BotTaskStatus.Completed,
        "failed" => BotTaskStatus.Failed,
        "cancelled" => BotTaskStatus.Cancelled,
        _ => null
    };
}

public sealed class BotTask
{
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public string Input { get; set; } = "";
    public BotTaskStatus Status { get; set; } = BotTaskStatus.Queued;
    public List<Step> Steps { get; set; } = new();
    public string Text { get; set; } = "";
    public string Thinking { get; set; } = "";
    public string? Output { get; set; }
    public string? Error { get; set; }
    public string? StopReason { get; set; }
    public double Created { get; set; }
    public double? Started { get; set; }
    public double? Ended { get; set; }
    public int Awaiting { get; set; }
    public double Prio { get; set; }
    public bool Pausing { get; set; }
    public List<string> Files { get; set; } = new();
    public string? Summary { get; set; }
    public double? Duration { get; set; }
    public double LastEvent { get; set; }
    public double LastBeat { get; set; }
    public double ActiveMs { get; set; }

    public bool IsOpen => !Status.IsTerminal();
    public bool IsLive => Status is BotTaskStatus.Queued or BotTaskStatus.Running;

    public double Elapsed(double now) => Duration ?? (ActiveMs + (Started.HasValue ? Math.Max(0, now - Started.Value) : 0));
}

public sealed class Approval
{
    public string Id { get; set; } = "";
    public string TaskId { get; set; } = "";
    public string ToolName { get; set; } = "";
    public JsonElement Args { get; set; }
    public string Risk { get; set; } = "";
    public string Reason { get; set; } = "";
    public string Status { get; set; } = "pending"; // pending | allow | deny | expired
    public string? Scope { get; set; }
    public double Created { get; set; }

    public bool FromChat => TaskId.StartsWith("chat_", StringComparison.Ordinal);
}

public enum TimelineItemKind { Msg, Task, Approval }

public sealed record TimelineItem(TimelineItemKind Kind, string Id);

public sealed class PendingUpload
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Name { get; set; } = "";
    public long Size { get; set; }
    public Attachment? Uploaded { get; set; }
    public string? Error { get; set; }
}

// ---------- 设置 / 渠道 / 版本 / 提权 ----------

public sealed class ApiChannel
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("base_url")] public string BaseUrl { get; set; } = "";
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;
    [JsonPropertyName("auth_required")] public bool AuthRequired { get; set; } = true;
    [JsonPropertyName("api_key")] public string? ApiKey { get; set; }
    [JsonPropertyName("has_api_key")] public bool? HasApiKey { get; set; }
    [JsonPropertyName("models")] public List<string>? Models { get; set; }
    [JsonPropertyName("hidden_models")] public List<string>? HiddenModels { get; set; }

    [JsonIgnore]
    public List<string> VisibleModels
    {
        get
        {
            var hidden = new HashSet<string>(HiddenModels ?? new List<string>());
            return (Models ?? new List<string>()).Where(m => !hidden.Contains(m)).ToList();
        }
    }
}

public sealed class ApiSettings
{
    [JsonPropertyName("base_url")] public string? BaseUrl { get; set; }
    [JsonPropertyName("model")] public string? Model { get; set; }
    [JsonPropertyName("has_api_key")] public bool? HasApiKey { get; set; }
    [JsonPropertyName("providers")] public List<ApiChannel>? Providers { get; set; }
    [JsonPropertyName("default_provider_id")] public string? DefaultProviderId { get; set; }
    [JsonPropertyName("agent_provider_id")] public string? AgentProviderId { get; set; }
    [JsonPropertyName("agent_model")] public string? AgentModel { get; set; }
    [JsonPropertyName("env_override")] public bool? EnvOverride { get; set; }

    [JsonIgnore] public List<ApiChannel> Channels => Providers ?? new List<ApiChannel>();
    [JsonIgnore] public string ChatChannelId => DefaultProviderId ?? Channels.FirstOrDefault()?.Id ?? "";
    [JsonIgnore] public string AgentChannelId => AgentProviderId ?? ChatChannelId;
    [JsonIgnore] public string ChatModel => Model ?? "";
    [JsonIgnore] public string AgentModelId => AgentModel ?? ChatModel;

    public ApiChannel? Channel(string id) => Channels.FirstOrDefault(c => c.Id == id);

    public ApiSettings Draft() => new()
    {
        Providers = Channels.Select(c => new ApiChannel
        {
            Id = c.Id,
            Name = c.Name,
            BaseUrl = c.BaseUrl,
            Enabled = c.Enabled,
            AuthRequired = c.AuthRequired,
            ApiKey = string.IsNullOrEmpty(c.ApiKey) ? null : c.ApiKey,
            Models = c.Models ?? new List<string>(),
            HiddenModels = c.HiddenModels ?? new List<string>()
        }).ToList(),
        DefaultProviderId = ChatChannelId,
        AgentProviderId = AgentChannelId,
        Model = ChatModel,
        AgentModel = AgentModelId,
        BaseUrl = Channel(ChatChannelId)?.BaseUrl ?? ""
    };
}

public sealed class ChannelProbe
{
    [JsonPropertyName("provider_id")] public string ProviderId { get; set; } = "";
    [JsonPropertyName("base_url")] public string BaseUrl { get; set; } = "";
    [JsonPropertyName("api_key")] public string? ApiKey { get; set; }
    [JsonPropertyName("model")] public string? Model { get; set; }
}

public sealed class ModelListResponse
{
    [JsonPropertyName("models")] public List<string>? Models { get; set; }
}

public sealed class LatencyResponse
{
    [JsonPropertyName("latency_ms")] public int? LatencyMs { get; set; }
}

public sealed class ReleaseItem
{
    [JsonPropertyName("tag")] public string Tag { get; set; } = "";
    [JsonPropertyName("prerelease")] public bool? Prerelease { get; set; }
}

public sealed class UpdateStatus
{
    [JsonPropertyName("current")] public string? Current { get; set; }
    [JsonPropertyName("latest")] public string? Latest { get; set; }
    [JsonPropertyName("channel")] public string? Channel { get; set; }
    [JsonPropertyName("release_url")] public string? ReleaseUrl { get; set; }
    [JsonPropertyName("state")] public string? State { get; set; }
    [JsonPropertyName("can_apply")] public bool? CanApply { get; set; }
    [JsonPropertyName("need_password")] public bool? NeedPassword { get; set; }
    [JsonPropertyName("releases")] public List<ReleaseItem>? Releases { get; set; }
}

// ---------- 日程 / 工作区关联 / 用量 ----------

public sealed class Schedule
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("prompt")] public string? Prompt { get; set; }
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("kind")] public string? Kind { get; set; }
    [JsonPropertyName("timezone")] public string? Timezone { get; set; }
    [JsonPropertyName("hour")] public int? Hour { get; set; }
    [JsonPropertyName("minute")] public int? Minute { get; set; }
    [JsonPropertyName("weekdays")] public List<int>? Weekdays { get; set; }
    [JsonPropertyName("next_run_local")] public string? NextRunLocal { get; set; }
    [JsonPropertyName("last_run_local")] public string? LastRunLocal { get; set; }
    [JsonPropertyName("last_status")] public string? LastStatus { get; set; }
    [JsonPropertyName("at_local")] public string? AtLocal { get; set; }
}

public sealed class AggregatedSchedule
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("bot_id")] public string BotId { get; set; } = "";
    [JsonPropertyName("bot_name")] public string BotName { get; set; } = "";
    [JsonPropertyName("bot_avatar_slot")] public int? BotAvatarSlot { get; set; }
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("prompt")] public string? Prompt { get; set; }
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("kind")] public string? Kind { get; set; }
    [JsonPropertyName("timezone")] public string? Timezone { get; set; }
    [JsonPropertyName("hour")] public int? Hour { get; set; }
    [JsonPropertyName("minute")] public int? Minute { get; set; }
    [JsonPropertyName("weekdays")] public List<int>? Weekdays { get; set; }
    [JsonPropertyName("next_run_local")] public string? NextRunLocal { get; set; }
    [JsonPropertyName("last_run_local")] public string? LastRunLocal { get; set; }
    [JsonPropertyName("last_status")] public string? LastStatus { get; set; }
    [JsonPropertyName("at_local")] public string? AtLocal { get; set; }
}

public sealed class ScheduleDraftPayload
{
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("prompt")] public string Prompt { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "daily"; // once | daily | weekly
    [JsonPropertyName("timezone")] public string Timezone { get; set; } = GetIanaTimeZone();
    [JsonPropertyName("at_local")] public string? AtLocal { get; set; }
    [JsonPropertyName("hour")] public int Hour { get; set; } = 9;
    [JsonPropertyName("minute")] public int Minute { get; set; }
    [JsonPropertyName("weekdays")] public List<int>? Weekdays { get; set; }
    [JsonPropertyName("enabled")] public bool Enabled { get; set; } = true;

    private static string GetIanaTimeZone()
    {
        if (TimeZoneInfo.TryConvertWindowsIdToIanaId(TimeZoneInfo.Local.Id, out var iana))
            return iana;
        return TimeZoneInfo.Local.Id;
    }
}

public sealed class PersonalCalendarEvent
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("date")] public string Date { get; set; } = ""; // YYYY-MM-DD
    [JsonPropertyName("start_hour")] public int StartHour { get; set; }
    [JsonPropertyName("start_minute")] public int StartMinute { get; set; }
    [JsonPropertyName("duration_minutes")] public int DurationMinutes { get; set; } = 30;
    [JsonPropertyName("repeat_rule")] public string RepeatRule { get; set; } = "once";
    [JsonPropertyName("note")] public string? Note { get; set; }
    [JsonPropertyName("completed")] public bool? Completed { get; set; }
    [JsonPropertyName("updated_at")] public string? UpdatedAt { get; set; }
}

public sealed class BotAgentBinding
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("enabled")] public bool Enabled { get; set; }
    [JsonPropertyName("permission")] public string? Permission { get; set; }
}

public sealed class BotProjectLink
{
    [JsonPropertyName("project_id")] public string ProjectId { get; set; } = "";
    [JsonPropertyName("writable")] public bool Writable { get; set; } = true;
}

public sealed class BotWorkspaceConfig
{
    [JsonPropertyName("thinking_enabled")] public bool ThinkingEnabled { get; set; } = true;
    [JsonPropertyName("primary_agent")] public string? PrimaryAgent { get; set; }
    [JsonPropertyName("agents")] public List<BotAgentBinding> Agents { get; set; } = new();
    [JsonPropertyName("linked_projects")] public List<BotProjectLink> LinkedProjects { get; set; } = new();
    [JsonPropertyName("linked_bots")] public List<string> LinkedBots { get; set; } = new();
    [JsonPropertyName("updated_at")] public string? UpdatedAt { get; set; }

    public BotWorkspaceConfig Clone() => new()
    {
        ThinkingEnabled = ThinkingEnabled,
        PrimaryAgent = PrimaryAgent,
        Agents = Agents.Select(a => new BotAgentBinding { Id = a.Id, Enabled = a.Enabled, Permission = a.Permission }).ToList(),
        LinkedProjects = LinkedProjects.Select(p => new BotProjectLink { ProjectId = p.ProjectId, Writable = p.Writable }).ToList(),
        LinkedBots = new List<string>(LinkedBots),
        UpdatedAt = UpdatedAt
    };
}

public sealed class UsageQuotaWindow
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("label")] public string Label { get; set; } = "";
    [JsonPropertyName("remaining_pct")] public double RemainingPct { get; set; } = -1;
    [JsonPropertyName("reset_at")] public string? ResetAt { get; set; }
}

public sealed class UsageSummaryItem
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "cli";
    [JsonPropertyName("detail")] public string Detail { get; set; } = "";
    [JsonPropertyName("used_text")] public string UsedText { get; set; } = "";
    [JsonPropertyName("remaining_pct")] public double RemainingPct { get; set; } = -1;
    [JsonPropertyName("healthy")] public bool Healthy { get; set; } = true;
    [JsonPropertyName("windows")] public List<UsageQuotaWindow> Windows { get; set; } = new();

    [JsonIgnore]
    public bool IsPlaceholderUnavailable =>
        UsedText.Contains("未安装", StringComparison.Ordinal) ||
        Detail.Contains("未检测到", StringComparison.Ordinal);

    [JsonIgnore]
    public List<UsageQuotaWindow> DisplayWindows
    {
        get
        {
            var valid = Windows.Where(w => w.RemainingPct is >= 0 and <= 100).ToList();
            if (valid.Count > 0) return valid;
            if (RemainingPct is >= 0 and <= 100)
            {
                string lbl = Kind == "budget" ? "今日" : Detail.Contains("5h", StringComparison.OrdinalIgnoreCase) ? "5h" : "";
                return new List<UsageQuotaWindow>
                {
                    new() { Id = $"{Id}-single", Label = lbl, RemainingPct = RemainingPct }
                };
            }
            return new List<UsageQuotaWindow>();
        }
    }
}

public sealed class UsageSummaryResponse
{
    [JsonPropertyName("items")] public List<UsageSummaryItem> Items { get; set; } = new();
}

// ---------- Coding (Agy) 数据模型 ----------

public sealed class AgyModeOption
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("description")] public string? Description { get; set; }
}

public sealed class AgyModelOption
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
}

public sealed class AgyCommandOption
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("description")] public string? Description { get; set; }
    [JsonPropertyName("input_hint")] public string? InputHint { get; set; }
}

public sealed class AgyQueuedPrompt
{
    public string Id { get; set; } = "";
    public string Text { get; set; } = "";
    public string Behavior { get; set; } = "follow_up";

    public AgyQueuedPrompt() { }
    public AgyQueuedPrompt(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Text = j.Prop("text").Str();
        var b = j.Prop("behavior").Str();
        Behavior = string.IsNullOrEmpty(b) ? "follow_up" : b;
    }
}

public sealed class AgyAgentCli
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("installed")] public bool Installed { get; set; }
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }
    [JsonPropertyName("modes")] public List<AgyModeOption>? Modes { get; set; }
    [JsonPropertyName("models")] public List<AgyModelOption>? Models { get; set; }
    [JsonPropertyName("default_mode")] public string? DefaultMode { get; set; }
    [JsonPropertyName("default_model")] public string? DefaultModel { get; set; }
}

public sealed class AgyStatus
{
    [JsonPropertyName("installed")] public bool Installed { get; set; }
    [JsonPropertyName("default_agent")] public string? DefaultAgent { get; set; }
    [JsonPropertyName("agents")] public List<AgyAgentCli>? Agents { get; set; }
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("agent_version")] public string? AgentVersion { get; set; }
    [JsonPropertyName("projects_root")] public string ProjectsRoot { get; set; } = "";
    [JsonPropertyName("modes")] public List<AgyModeOption> Modes { get; set; } = new();
    [JsonPropertyName("models")] public List<AgyModelOption> Models { get; set; } = new();
    [JsonPropertyName("commands")] public List<AgyCommandOption>? Commands { get; set; }
    [JsonPropertyName("default_mode")] public string DefaultMode { get; set; } = "auto";
    [JsonPropertyName("default_model")] public string? DefaultModel { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
}

public sealed class AgyProject
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("path")] public string Path { get; set; } = "";
    [JsonPropertyName("managed")] public bool Managed { get; set; }
    [JsonPropertyName("created_at")] public string? CreatedAt { get; set; }
    [JsonPropertyName("branch")] public string? Branch { get; set; }
    [JsonPropertyName("changed_files")] public int? ChangedFiles { get; set; }
    [JsonPropertyName("diff_summary")] public string? DiffSummary { get; set; }
}

public sealed class AgyFileEntry
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("is_dir")] public bool IsDir { get; set; }
    [JsonPropertyName("size")] public long? Size { get; set; }
    [JsonPropertyName("git_status")] public string? GitStatus { get; set; }
}

public sealed class AgySessionSummary
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("project_id")] public string ProjectId { get; set; } = "";
    [JsonPropertyName("cwd")] public string Cwd { get; set; } = "";
    [JsonPropertyName("agent")] public string? Agent { get; set; }
    [JsonPropertyName("agent_name")] public string? AgentName { get; set; }
    [JsonPropertyName("title")] public string Title { get; set; } = "";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "auto";
    [JsonPropertyName("model")] public string? Model { get; set; }
    [JsonPropertyName("thinking_depth")] public string? ThinkingDepth { get; set; }
    [JsonPropertyName("fast_mode")] public bool? FastMode { get; set; }
    [JsonPropertyName("busy")] public bool Busy { get; set; }
    [JsonPropertyName("pending_permissions")] public int PendingPermissions { get; set; }
    [JsonPropertyName("queued_count")] public int? QueuedCount { get; set; }
    [JsonPropertyName("updated_at")] public string UpdatedAt { get; set; } = "";
}

public sealed class AgyToolCall
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Title { get; set; } = "";
    public string Kind { get; set; } = "";
    public string Status { get; set; } = "";
    public string Detail { get; set; } = "";
    public string Output { get; set; } = "";

    public AgyToolCall() { }
    public AgyToolCall(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Name = j.Prop("name").Str();
        Title = j.Prop("title").Str();
        Kind = j.Prop("kind").Str();
        Status = j.Prop("status").Str();
        Detail = j.Prop("detail").Str();
        Output = j.Prop("output").Str();
    }
}

public sealed class AgyMessage
{
    public string Id { get; set; } = "";
    public string Role { get; set; } = "";
    public string Text { get; set; } = "";
    public string? Thinking { get; set; }
    public double? ThinkingMs { get; set; }
    public List<AgyToolCall> Tools { get; set; } = new();
    public string? Error { get; set; }
    public double Created { get; set; }

    public AgyMessage() { }
    public AgyMessage(JsonElement j)
    {
        Id = j.Prop("id").Str();
        Role = j.Prop("role").Str();
        Text = j.Prop("text").Str();
        Thinking = j.Prop("thinking").StrOrNull();
        ThinkingMs = j.Prop("thinking_ms").DoubleOrNull();
        Tools = j.Prop("tools").ArrayItems().Select(x => new AgyToolCall(x)).ToList();
        Error = j.Prop("error").StrOrNull();
        Created = Stamp.Ms(j.Prop("created_at").StrOrNull());
    }
}

public sealed class AgyPermOption
{
    public string OptionId { get; set; } = "";
    public string Name { get; set; } = "";
    public string Kind { get; set; } = "";

    public AgyPermOption() { }
    public AgyPermOption(JsonElement j)
    {
        OptionId = j.Prop("optionId").Str();
        Name = j.Prop("name").Str();
        Kind = j.Prop("kind").Str();
    }
}

public sealed class AgyPermission
{
    public string Id { get; set; } = "";
    public string SessionId { get; set; } = "";
    public string ToolName { get; set; } = "";
    public string Title { get; set; } = "";
    public string Detail { get; set; } = "";
    public List<AgyPermOption> Options { get; set; } = new();
    public string Status { get; set; } = "pending";
    public string? ChosenId { get; set; }

    public AgyPermission() { }
    public AgyPermission(JsonElement j)
    {
        Id = j.Prop("id").Str();
        SessionId = j.Prop("session_id").Str();
        ToolName = j.Prop("tool_name").Str();
        Title = j.Prop("title").Str();
        Detail = j.Prop("detail").Str();
        Options = j.Prop("options").ArrayItems().Select(x => new AgyPermOption(x)).ToList();
        Status = j.Prop("status").Str();
        ChosenId = j.Prop("chosen_id").StrOrNull();
    }
}

public static class CodingAgentMeta
{
    public static readonly string[] OrderedIds = ["agy", "claude", "codex", "gemini", "opencode", "grok", "pi"];

    public static string DisplayName(string? id, string? fallback = null)
    {
        if (!string.IsNullOrWhiteSpace(fallback)) return fallback;
        var key = (id ?? "").Trim().ToLowerInvariant();
        return key switch
        {
            "agy" or "antigravity" => "Antigravity",
            "claude" or "claude-code" => "Claude Code",
            "codex" or "openai" => "Codex",
            "gemini" or "gemini-cli" => "Gemini CLI",
            "opencode" => "OpenCode",
            "grok" or "grok-cli" => "Grok CLI",
            "pi" => "Pi",
            "" => "Antigravity",
            _ => char.ToUpperInvariant(key[0]) + key[1..]
        };
    }

    public static string IconFileName(string? id)
    {
        return (id ?? "").Trim().ToLowerInvariant() switch
        {
            "agy" or "antigravity" => "agy.png",
            "claude" or "claude-code" => "claude.png",
            "codex" or "openai" => "codex.png",
            "gemini" or "gemini-cli" => "gemini.png",
            "opencode" => "opencode.png",
            "grok" or "grok-cli" => "grok.png",
            "pi" => "pi.png",
            var other when !string.IsNullOrEmpty(other) => $"{other}.png",
            _ => "agy.png"
        };
    }
}

// ---------- V2 Gateway 数据模型 ----------

public sealed class V2TaintSource
{
    [JsonPropertyName("kind")] public string Kind { get; set; } = "";
    [JsonPropertyName("origin")] public string Origin { get; set; } = "";
}

public sealed class V2ApprovalCard
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("bot_id")] public string BotId { get; set; } = "";
    [JsonPropertyName("action")] public string Action { get; set; } = "";
    [JsonPropertyName("trigger_source")] public string TriggerSource { get; set; } = "";
    [JsonPropertyName("tainted")] public bool Tainted { get; set; }
    [JsonPropertyName("taint_sources")] public List<V2TaintSource>? TaintSources { get; set; }
    [JsonPropertyName("target_domain")] public string? TargetDomain { get; set; }
    [JsonPropertyName("recipient")] public string? Recipient { get; set; }
    [JsonPropertyName("summary")] public string Summary { get; set; } = "";
    [JsonPropertyName("secret_handles")] public List<string>? SecretHandles { get; set; }
    [JsonPropertyName("reason")] public string Reason { get; set; } = "";
    [JsonPropertyName("can_whitelist")] public bool CanWhitelist { get; set; }
    [JsonPropertyName("whitelist_secret")] public string? WhitelistSecret { get; set; }
    [JsonPropertyName("whitelist_domain")] public string? WhitelistDomain { get; set; }
}

public sealed class V2VerifySession
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("bot_id")] public string BotId { get; set; } = "";
    [JsonPropertyName("url")] public string Url { get; set; } = "";
    [JsonPropertyName("reason")] public string Reason { get; set; } = "";
    [JsonPropertyName("status")] public string Status { get; set; } = "";
    [JsonPropertyName("viewport_width")] public int ViewportWidth { get; set; }
    [JsonPropertyName("viewport_height")] public int ViewportHeight { get; set; }
}

public sealed class V2CliTask
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("bot_id")] public string BotId { get; set; } = "";
    [JsonPropertyName("cli")] public string Cli { get; set; } = "";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "";
    [JsonPropertyName("status")] public string Status { get; set; } = "";
    [JsonPropertyName("prompt_brief")] public string? PromptBrief { get; set; }
    [JsonPropertyName("summary")] public string? Summary { get; set; }
    [JsonPropertyName("changed_files")] public List<string>? ChangedFiles { get; set; }
}

public sealed class V2MeshPeer
{
    [JsonPropertyName("node_id")] public string NodeId { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("network_tag")] public string? NetworkTag { get; set; }
    [JsonPropertyName("online")] public bool Online { get; set; }
    [JsonPropertyName("connected_via")] public string? ConnectedVia { get; set; }
    [JsonPropertyName("bots")] public List<string>? Bots { get; set; }
}
