import Foundation

// 与 Go 后端接口响应类型一一对应。

struct BotProfile: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var instructions: String?
    var avatarSlot: Int?
}

struct DeviceGroup: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var online: Bool
    var bots: [BotProfile]
}

struct AuthInfo: Codable {
    var enabled: Bool
    var authenticated: Bool?
    var username: String?
}

struct BotInfo: Codable {
    var name: String?
    var chat_model: String?
    var agent_model: String?
    var chat_engine: String?
    var chat_cli: String?
    var chat_cli_model: String?
    var chat_cli_effort: String?
    var policy: String?
    var max_concurrent: Int?
    var stall_sec: Int?
    var version: String?
}

struct Attachment: Codable, Hashable, Identifiable {
    var path: String
    var name: String
    var size: Int
    var mime: String?

    var id: String { path }

    init(path: String, name: String, size: Int, mime: String?) {
        self.path = path; self.name = name; self.size = size; self.mime = mime
    }

    init(_ j: JSON) {
        path = j["path"].str
        name = j["name"].string ?? (j["path"].str as NSString).lastPathComponent
        size = j["size"].int ?? 0
        mime = j["mime"].string
    }

    var isImage: Bool {
        if let mime, !mime.isEmpty { return mime.hasPrefix("image/") && !mime.contains("svg") }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(ext)
    }

    var json: [String: Any] {
        var d: [String: Any] = ["path": path, "name": name, "size": size]
        if let mime { d["mime"] = mime }
        return d
    }
}

/// 一台设备上的一个 Bot：服务器 + 设备（本机为 "local"，互联设备为它的 ID）+ Bot ID。
struct BotRef: Hashable, Codable {
    var server: UUID
    var device: String
    var bot: String

    var key: String { "\(server.uuidString)|\(device)|\(bot)" }

    init(server: UUID, device: String, bot: String) {
        self.server = server; self.device = device; self.bot = bot
    }

    init?(key: String) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let id = UUID(uuidString: parts[0]) else { return nil }
        self.init(server: id, device: parts[1], bot: parts[2])
    }
}

// ---------- 时间线里的东西 ----------

struct Card: Codable, Hashable {
    var id: String
    var question: String
    var options: [String]
    var status: String // pending | answered | dismissed
    var answer: String?

    init(_ j: JSON) {
        id = j["id"].str
        question = j["question"].str
        options = j["options"].array.compactMap { $0.string }
        status = j["status"].string ?? "pending"
        answer = j["answer"].string
    }
}

struct SecretRequest: Codable, Hashable {
    var id: String
    var name: String
    var description: String?
    var status: String // pending | saved | cancelled
    var exists: Bool

    init(_ j: JSON) {
        id = j["id"].str
        name = j["name"].str
        description = j["description"].string
        status = j["status"].string ?? "pending"
        exists = j["exists"].bool
    }
}

struct Reaction: Codable, Hashable {
    var by: String // user | bot
    var emoji: String
}

struct Msg: Identifiable, Codable, Hashable {
    var id: String
    var role: String // user | assistant
    var text: String
    var card: Card?
    var secret: SecretRequest?
    var tools: [String]
    var createdAt: String
    var created: Double
    var thinking: String?
    var thinkingMs: Double?
    var files: [Attachment]
    var reactions: [Reaction]

    init(_ j: JSON) {
        id = j["id"].str
        role = j["role"].str
        text = j["text"].str
        card = j["card"].isNull ? nil : Card(j["card"])
        secret = j["secret"].isNull ? nil : SecretRequest(j["secret"])
        tools = j["tools"].array.compactMap { $0.string }
        createdAt = j["created_at"].str
        created = Stamp.ms(j["created_at"].string)
        thinking = j["thinking"].string
        thinkingMs = j["thinking_ms"].double
        files = j["files"].array.map(Attachment.init)
        reactions = j["reactions"].array.map { Reaction(by: $0["by"].str, emoji: $0["emoji"].str) }
    }
}

struct Step: Identifiable, Codable, Hashable {
    var id: String
    var tool: String
    var args: JSON
    var thought: String
    var output: String?
    var error: Bool = false
    var denied: Bool = false
    var done: Bool = false
    var at: Double
    var doneAt: Double?
}

enum TaskStatus: String, Codable {
    case queued, running, paused, completed, failed, cancelled

    var terminal: Bool { self == .completed || self == .failed || self == .cancelled }
}

struct BotTask: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var input: String
    var status: TaskStatus
    var steps: [Step] = []
    var text: String = ""
    var thinking: String = ""
    var output: String?
    var error: String?
    var stopReason: String?
    var created: Double
    var started: Double?
    var ended: Double?
    var awaiting: Int = 0
    var prio: Double
    var pausing: Bool = false
    var files: [String] = []
    var summary: String?
    var duration: Double?
    var lastEvent: Double
    var lastBeat: Double
    var activeMs: Double = 0

    var isOpen: Bool { !status.terminal }
    var isLive: Bool { status == .queued || status == .running }

    /// 已经干了多久：之前各段累计 + 当前这段。
    func elapsed(_ now: Double) -> Double {
        duration ?? (activeMs + (started.map { now - $0 } ?? 0))
    }
}

struct Approval: Identifiable, Codable, Hashable {
    var id: String
    var taskID: String
    var toolName: String
    var args: JSON
    var risk: String
    var reason: String
    var status: String // pending | allow | deny | expired
    var scope: String?
    var created: Double

    var fromChat: Bool { taskID.hasPrefix("chat_") }
}

enum ItemKind: String, Codable, Hashable { case msg, task, approval }

struct TimelineItem: Codable, Hashable, Identifiable {
    var kind: ItemKind
    var id: String
}

// ---------- 设置（每个 Bot 独立：API 渠道、聊天模型、Agent 模型、Agent CLI） ----------

struct APIChannel: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var base_url: String
    var enabled: Bool
    var auth_required: Bool
    /// 只写：nil 表示保留服务器上已有的密钥
    var api_key: String?
    var has_api_key: Bool?
    var models: [String]?
    var hidden_models: [String]?

    var visibleModels: [String] {
        let hidden = Set(hidden_models ?? [])
        return (models ?? []).filter { !hidden.contains($0) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(base_url, forKey: .base_url)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(auth_required, forKey: .auth_required)
        try c.encodeIfPresent(api_key, forKey: .api_key)
        try c.encode(models ?? [], forKey: .models)
        try c.encode(hidden_models ?? [], forKey: .hidden_models)
    }
}

struct APISettings: Codable, Hashable {
    var base_url: String?
    var model: String?
    var has_api_key: Bool?
    var providers: [APIChannel]?
    var default_provider_id: String?
    var agent_provider_id: String?
    var agent_model: String?
    var chat_engine: String?
    var chat_cli: String?
    var chat_cli_model: String?
    var chat_cli_effort: String?
    var chat_cli_fallback_api: Bool?
    var env_override: Bool?

    var channels: [APIChannel] { providers ?? [] }
    var chatChannelID: String { default_provider_id ?? channels.first?.id ?? "" }
    var agentChannelID: String { agent_provider_id ?? chatChannelID }
    var chatModel: String { model ?? "" }
    var agentModelID: String { agent_model ?? chatModel }
    var isCLIBrain: Bool { (chat_engine ?? "api").lowercased() == "cli" }
    var brainCLIID: String {
        let v = (chat_cli ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return v.isEmpty ? "agy" : v
    }
    var brainEffort: String {
        let v = (chat_cli_effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return v == "default" ? "" : v
    }

    func channel(_ id: String) -> APIChannel? { channels.first { $0.id == id } }

    /// 保存用的请求体：总是带上完整渠道列表（不带密钥 = 保留原密钥）
    func draft() -> APISettings {
        var d = self
        d.providers = channels
        d.default_provider_id = default_provider_id ?? (channels.isEmpty ? "" : chatChannelID)
        d.agent_provider_id = agent_provider_id ?? (channels.isEmpty ? "" : agentChannelID)
        d.agent_model = agent_model ?? (channels.isEmpty ? "" : agentModelID)
        d.chat_engine = isCLIBrain ? "cli" : "api"
        d.chat_cli = isCLIBrain ? brainCLIID : ""
        let rawModel = (chat_cli_model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        d.chat_cli_model = isCLIBrain && rawModel.lowercased() != "default" ? rawModel : ""
        d.chat_cli_effort = isCLIBrain ? brainEffort : ""
        d.chat_cli_fallback_api = isCLIBrain ? (chat_cli_fallback_api ?? false) : false
        d.base_url = channel(d.default_provider_id ?? "")?.base_url ?? ""
        d.has_api_key = nil
        d.env_override = nil
        return d
    }
}

struct BotFocusUsage: Codable, Hashable {
    var used_chars: Int
    var max_chars: Int
    var ratio: Double?
    var near_capacity: Bool?
}

struct BotFocusResponse: Codable, Hashable {
    var action: String?
    var content: String
    var usage: BotFocusUsage
    var note: String?
}

struct BotMemoryEntry: Codable, Hashable, Identifiable {
    var id: String
    var content: String
}

struct BotMemoryBlockUsage: Codable, Hashable {
    var used_chars: Int
    var max_chars: Int
}

struct BotMemoryBlockSection: Codable, Hashable {
    var usage: BotMemoryBlockUsage
    var entries: [BotMemoryEntry]?
}

struct BotFocusSection: Codable, Hashable {
    var content: String?
    var usage: BotFocusUsage?
}

struct BotMemoryView: Codable, Hashable {
    var user: BotMemoryBlockSection
    var memory: BotMemoryBlockSection
    var focus: BotFocusSection?
    var history_count: Int?
    var dirty: Bool?
}

struct V2CLITask: Codable, Identifiable, Hashable {
    var id: String
    var bot_id: String
    var cli: String
    var mode: String
    var model: String?
    var effort: String?
    var role: String?
    var status: String
    var prompt_brief: String?
    var branch: String?
    var base_branch: String?
    var diff_stat: String?
    var structured_output: String?
    var summary: String?
    var changed_files: [String]?
    var merged: Bool?
    var cleaned_up: Bool?
}

struct V2CLIDiffReport: Codable, Hashable {
    var task_id: String
    var base_branch: String
    var branch: String
    var files: [String]?
    var stat: String?
    var patch: String?
    var truncated: Bool?
}

struct V2CLIMergeResult: Codable, Hashable {
    var task_id: String
    var branch: String
    var base_branch: String
    var merged: Bool
    var conflicted: Bool?
    var conflict_files: [String]?
    var cleaned_up: Bool?
    var summary: String
}

/// 拉取模型列表 / 测试连接时用的请求体
struct ChannelProbe: Encodable {
    var provider_id: String
    var base_url: String
    var api_key: String?
    var model: String?
}

struct ModelList: Decodable { var models: [String]? }
struct Latency: Decodable { var latency_ms: Int? }

/// 提权到 root 的状态（GET /api/settings/privilege）：只在服务器模式、Agent 沙箱可用并装了提权助手时 available。
struct PrivilegeStatus: Codable, Hashable {
    struct Sandbox: Codable, Hashable { var available: Bool; var reason: String? }
    struct Helper: Codable, Hashable {
        var configured: Bool
        var enabled: Bool
        var grant_left_sec: Int?
        var locked_left_sec: Int?
    }
    var available: Bool
    var reason: String?
    var error: String?
    var sandbox: Sandbox
    var status: Helper?

    /// 给界面看的一句话状态。
    var summary: String {
        if available {
            if let s = status?.grant_left_sec, s > 0 { return "已开启 · 免密窗口还剩 \((s + 59) / 60) 分钟" }
            return "已开启 · 每条 root 命令都要输入登录密码"
        }
        if let s = status?.locked_left_sec, s > 0 { return "密码输错太多次，\((s + 59) / 60) 分钟后再试" }
        return reason ?? error ?? "不可用"
    }
}

struct ReleaseItem: Codable, Hashable, Identifiable {
    var tag: String
    var prerelease: Bool?
    var id: String { tag }
}

struct UpdateStatus: Codable, Hashable {
    var current: String?
    var latest: String?
    var channel: String?
    var release_url: String?
    var state: String?
    var can_apply: Bool?
    var need_password: Bool?
    var releases: [ReleaseItem]?
}

struct Schedule: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var prompt: String?
    var enabled: Bool
    var kind: String?
    var timezone: String?
    var hour: Int?
    var minute: Int?
    var weekdays: [Int]?
    var month_days: [Int]?
    var interval_minutes: Int?
    var window_start: String?
    var window_end: String?
    var cron_expr: String?
    var overlap: String?
    var summary: String?
    var next_run_local: String?
    var last_run_local: String?
    var last_status: String?
    var at_local: String?
}

struct AggregatedSchedule: Codable, Hashable, Identifiable {
    var id: String
    var bot_id: String
    var bot_name: String
    var bot_avatar_slot: Int?
    var title: String
    var prompt: String?
    var enabled: Bool
    var kind: String?
    var timezone: String?
    var hour: Int?
    var minute: Int?
    var weekdays: [Int]?
    var month_days: [Int]?
    var interval_minutes: Int?
    var window_start: String?
    var window_end: String?
    var cron_expr: String?
    var overlap: String?
    var summary: String?
    var next_run_local: String?
    var last_run_local: String?
    var last_status: String?
    var at_local: String?
}

struct ScheduleDraftPayload: Encodable {
    var title: String
    var prompt: String
    var kind: String // once | daily | weekly | monthly | interval | cron
    var timezone: String = TimeZone.current.identifier
    var at_local: String?
    var hour: Int?
    var minute: Int?
    var weekdays: [Int]?
    var month_days: [Int]?
    var interval_minutes: Int?
    var window_start: String?
    var window_end: String?
    var cron_expr: String?
    var overlap: String? // skip | queue
    var enabled: Bool = true
}

struct PersonalCalendarEvent: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var date: String // YYYY-MM-DD
    var start_hour: Int
    var start_minute: Int
    var duration_minutes: Int
    var repeat_rule: String // once | daily | weekdays | weekly
    var color: String? // blue | green | amber | purple | rose | gray
    var note: String?
    var completed: Bool?
    var updated_at: String?
}

/// 宿主机全局备忘录：所有 Bot 可主动读取；access 控制 AI 是否能修改。
enum MemoAccess: String, Codable, Hashable, CaseIterable {
    case read = "read"
    case readwrite = "readwrite"

    var label: String { self == .readwrite ? "读写" : "只读" }
    var fullLabel: String { self == .readwrite ? "AI 可读写" : "AI 只读" }
}

struct Memo: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var content: String
    var access: String // read | readwrite
    var pinned: Bool?
    var updated_by: String?
    var created_at: String?
    var updated_at: String?

    var accessLevel: MemoAccess {
        access.lowercased() == "readwrite" ? .readwrite : .read
    }

    var isPinned: Bool { pinned ?? false }

    var isBotUpdated: Bool {
        let by = (updated_by ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !by.isEmpty && by != "user"
    }

    var previewText: String {
        let lines = content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.count > 1 {
            let stripped = lines[0].drop(while: { "#-* ".contains($0) })
            if String(stripped) == title {
                return lines[1]
            }
        }
        return lines.first ?? ""
    }
}

struct MemoDraft: Encodable {
    var title: String
    var content: String
    var access: String
    var pinned: Bool
}

struct BotAgentBinding: Codable, Hashable, Identifiable {
    var id: String
    var enabled: Bool
    var permission: String?
    var model: String?
    var effort: String?
}

struct BotProjectLink: Codable, Hashable, Identifiable {
    var project_id: String
    var writable: Bool
    var id: String { project_id }
}

struct BotWorkspaceConfig: Codable, Hashable {
    var thinking_enabled: Bool
    var primary_agent: String?
    var agents: [BotAgentBinding]
    var linked_projects: [BotProjectLink]
    var linked_bots: [String]
    var updated_at: String?

    static let `default` = BotWorkspaceConfig(
        thinking_enabled: true,
        primary_agent: nil,
        agents: [],
        linked_projects: [],
        linked_bots: [],
        updated_at: nil
    )

    init(
        thinking_enabled: Bool = true,
        primary_agent: String? = nil,
        agents: [BotAgentBinding] = [],
        linked_projects: [BotProjectLink] = [],
        linked_bots: [String] = [],
        updated_at: String? = nil
    ) {
        self.thinking_enabled = thinking_enabled
        self.primary_agent = primary_agent
        self.agents = agents
        self.linked_projects = linked_projects
        self.linked_bots = linked_bots
        self.updated_at = updated_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        thinking_enabled = (try? c.decodeIfPresent(Bool.self, forKey: .thinking_enabled)) ?? true
        primary_agent = try? c.decodeIfPresent(String.self, forKey: .primary_agent)
        agents = (try? c.decodeIfPresent([BotAgentBinding].self, forKey: .agents)) ?? []
        linked_projects = (try? c.decodeIfPresent([BotProjectLink].self, forKey: .linked_projects)) ?? []
        linked_bots = (try? c.decodeIfPresent([String].self, forKey: .linked_bots)) ?? []
        updated_at = try? c.decodeIfPresent(String.self, forKey: .updated_at)
    }
}

struct UsageQuotaWindow: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var remaining_pct: Double
    var reset_at: String?

    init(id: String, label: String, remaining_pct: Double, reset_at: String? = nil) {
        self.id = id
        self.label = label
        self.remaining_pct = remaining_pct
        self.reset_at = reset_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        remaining_pct = (try? c.decodeIfPresent(Double.self, forKey: .remaining_pct)) ?? -1
        reset_at = try? c.decodeIfPresent(String.self, forKey: .reset_at)
    }
}

struct UsageSummaryItem: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var kind: String // cli | budget | channel
    var detail: String
    var used_text: String
    var remaining_pct: Double
    var healthy: Bool
    var windows: [UsageQuotaWindow]

    init(
        id: String,
        name: String,
        kind: String,
        detail: String,
        used_text: String,
        remaining_pct: Double,
        healthy: Bool,
        windows: [UsageQuotaWindow] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.detail = detail
        self.used_text = used_text
        self.remaining_pct = remaining_pct
        self.healthy = healthy
        self.windows = windows
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "cli"
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        used_text = (try? c.decodeIfPresent(String.self, forKey: .used_text)) ?? ""
        remaining_pct = (try? c.decodeIfPresent(Double.self, forKey: .remaining_pct)) ?? -1
        healthy = (try? c.decodeIfPresent(Bool.self, forKey: .healthy)) ?? true
        windows = (try? c.decodeIfPresent([UsageQuotaWindow].self, forKey: .windows)) ?? []
    }

    var isPlaceholderUnavailable: Bool {
        used_text.contains("未安装")
            || detail.contains("未检测到")
            || used_text == "已就绪"
            || detail.contains("5h 调用")
            || kind == "budget"
            || kind == "channel"
    }

    /// 供状态栏式圆环展示的窗口列表：优先使用后端返回的多窗口（如 5h + 周），旧后端回退为单圆环。
    var displayWindows: [UsageQuotaWindow] {
        let valid = windows.filter { $0.remaining_pct >= 0 && $0.remaining_pct <= 100 }
        if !valid.isEmpty { return valid }
        if remaining_pct >= 0 && remaining_pct <= 100 {
            let lbl: String = {
                if kind == "budget" { return "今日" }
                if detail.contains("5h") { return "5h" }
                return ""
            }()
            return [UsageQuotaWindow(id: "\(id)-single", label: lbl, remaining_pct: remaining_pct)]
        }
        return []
    }
}

struct UsageSummaryResponse: Codable, Hashable {
    var items: [UsageSummaryItem]

    init(items: [UsageSummaryItem] = []) {
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([UsageSummaryItem].self, forKey: .items)) ?? []
    }
}

// MARK: - Bot 专属资料库

struct KnowledgeMeta: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var category: String
    var tags: [String]
    var summary: String
    var excerpt: String
    var chars: Int
    var updated_by: String
    var created_at: String
    var updated_at: String

    enum CodingKeys: String, CodingKey {
        case id, title, category, tags, summary, excerpt, chars, updated_by, created_at, updated_at
    }

    init(
        id: String,
        title: String,
        category: String = "",
        tags: [String] = [],
        summary: String = "",
        excerpt: String = "",
        chars: Int = 0,
        updated_by: String = "user",
        created_at: String = "",
        updated_at: String = ""
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.tags = tags
        self.summary = summary
        self.excerpt = excerpt
        self.chars = chars
        self.updated_by = updated_by
        self.created_at = created_at
        self.updated_at = updated_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? ""
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        excerpt = (try? c.decodeIfPresent(String.self, forKey: .excerpt)) ?? ""
        chars = (try? c.decodeIfPresent(Int.self, forKey: .chars)) ?? 0
        updated_by = (try? c.decodeIfPresent(String.self, forKey: .updated_by)) ?? ""
        created_at = (try? c.decodeIfPresent(String.self, forKey: .created_at)) ?? ""
        updated_at = (try? c.decodeIfPresent(String.self, forKey: .updated_at)) ?? ""
    }

    var displayPreview: String {
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty { return s }
        return excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isBotAuthored: Bool { updated_by.lowercased() == "bot" }
}

struct KnowledgeDoc: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var category: String
    var tags: [String]
    var summary: String
    var excerpt: String
    var chars: Int
    var updated_by: String
    var created_at: String
    var updated_at: String
    var content: String

    enum CodingKeys: String, CodingKey {
        case id, title, category, tags, summary, excerpt, chars, updated_by, created_at, updated_at, content
    }

    init(
        id: String,
        title: String,
        category: String = "",
        tags: [String] = [],
        summary: String = "",
        excerpt: String = "",
        chars: Int = 0,
        updated_by: String = "user",
        created_at: String = "",
        updated_at: String = "",
        content: String = ""
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.tags = tags
        self.summary = summary
        self.excerpt = excerpt
        self.chars = chars
        self.updated_by = updated_by
        self.created_at = created_at
        self.updated_at = updated_at
        self.content = content
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? ""
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        excerpt = (try? c.decodeIfPresent(String.self, forKey: .excerpt)) ?? ""
        chars = (try? c.decodeIfPresent(Int.self, forKey: .chars)) ?? 0
        updated_by = (try? c.decodeIfPresent(String.self, forKey: .updated_by)) ?? ""
        created_at = (try? c.decodeIfPresent(String.self, forKey: .created_at)) ?? ""
        updated_at = (try? c.decodeIfPresent(String.self, forKey: .updated_at)) ?? ""
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
    }

    var isBotAuthored: Bool { updated_by.lowercased() == "bot" }
}

struct KnowledgeListResult: Codable, Hashable {
    var items: [KnowledgeMeta]
    var categories: [String]
    var total: Int
    var total_chars: Int

    enum CodingKeys: String, CodingKey {
        case items, categories, total, total_chars
    }

    init(items: [KnowledgeMeta] = [], categories: [String] = [], total: Int = 0, total_chars: Int = 0) {
        self.items = items
        self.categories = categories
        self.total = total
        self.total_chars = total_chars
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decodeIfPresent([KnowledgeMeta].self, forKey: .items)) ?? []
        categories = (try? c.decodeIfPresent([String].self, forKey: .categories)) ?? []
        total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? items.count
        total_chars = (try? c.decodeIfPresent(Int.self, forKey: .total_chars)) ?? 0
    }
}

struct KnowledgeDraftPayload: Encodable {
    var title: String
    var content: String
    var category: String
    var tags: [String]
    var summary: String
}

// MARK: - 客户端与服务端版本兼容检测（对齐 Windows / macOS）

enum ServerCompatStatus: Equatable {
    case compatible
    case dev
    case partial
    case outdated
    case unknown
}

struct ServerCompatResult: Equatable {
    let status: ServerCompatStatus
    let label: String
    let detail: String
}

enum VersionCompat {
    static let minServerVersion = "v0.1.14"
    static let recommendedServerVersion = "v0.1.15"
    static let compatibleServerLabel = "推荐 \(recommendedServerVersion)+（基础兼容 \(minServerVersion)+）"
    static let compatibleServerNote = "基础对话与编码兼容 v0.1.14+；6 模式定时任务、AI 个人日程管理与全局备忘录需服务端 v0.1.15+"

    struct ParsedSemver: Equatable {
        let major: Int
        let minor: Int
        let patch: Int
        let pre: String
    }

    static func parseSemver(_ raw: String) -> ParsedSemver? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("clients-") { s.removeFirst("clients-".count) }
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let plusIdx = s.firstIndex(of: "+") { s = String(s[..<plusIdx]) }
        let mainAndPre = s.split(separator: "-", maxSplits: 1).map(String.init)
        let nums = mainAndPre[0].split(separator: ".").compactMap { Int($0) }
        guard nums.count == 3 else { return nil }
        return ParsedSemver(
            major: nums[0],
            minor: nums[1],
            patch: nums[2],
            pre: mainAndPre.count > 1 ? mainAndPre[1] : ""
        )
    }

    static func compareSemver(_ aRaw: String, _ bRaw: String) -> Int? {
        guard let a = parseSemver(aRaw), let b = parseSemver(bRaw) else { return nil }
        if a.major != b.major { return a.major > b.major ? 1 : -1 }
        if a.minor != b.minor { return a.minor > b.minor ? 1 : -1 }
        if a.patch != b.patch { return a.patch > b.patch ? 1 : -1 }
        if a.pre == b.pre { return 0 }
        if a.pre.isEmpty && !b.pre.isEmpty { return 1 }
        if !a.pre.isEmpty && b.pre.isEmpty { return -1 }
        let pa = a.pre.split(separator: ".").map(String.init)
        let pb = b.pre.split(separator: ".").map(String.init)
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            if i >= pa.count { return -1 }
            if i >= pb.count { return 1 }
            if pa[i] == pb[i] { continue }
            if let na = Int(pa[i]), let nb = Int(pb[i]) {
                return na > nb ? 1 : -1
            }
            return pa[i] > pb[i] ? 1 : -1
        }
        return 0
    }

    static func evaluateServerCompatibility(_ serverVersion: String?) -> ServerCompatResult {
        let raw = (serverVersion ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            return ServerCompatResult(
                status: .unknown,
                label: "未检测到版本",
                detail: "当前客户端适配服务端 \(recommendedServerVersion)+（基础兼容 \(minServerVersion)+）"
            )
        }
        let lower = raw.lowercased()
        if raw == "开发版" || lower.contains("dev") || raw.range(of: #"-0\.\d{14}-[0-9a-f]+"#, options: .regularExpression) != nil {
            return ServerCompatResult(
                status: .dev,
                label: "开发版已适配",
                detail: "推荐搭配服务端 \(recommendedServerVersion)+"
            )
        }
        if let cmpRec = compareSemver(raw, recommendedServerVersion), cmpRec >= 0 {
            return ServerCompatResult(
                status: .compatible,
                label: "版本已适配",
                detail: "已满足完整功能要求（推荐 \(recommendedServerVersion)+）"
            )
        }
        if let cmpMin = compareSemver(raw, minServerVersion), cmpMin >= 0 {
            return ServerCompatResult(
                status: .partial,
                label: "建议升级服务端",
                detail: "基础兼容，但 6 模式定时任务 / AI 日程 / 全局备忘录需升级至 \(recommendedServerVersion)+"
            )
        }
        return ServerCompatResult(
            status: .outdated,
            label: "服务端版本过旧",
            detail: "最低要求 \(minServerVersion)，推荐升级至 \(recommendedServerVersion)+"
        )
    }
}
