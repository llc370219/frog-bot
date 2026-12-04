import CryptoKit
import Foundation

// MARK: - Local-First 离线持久化快照模型

struct BotSessionSnapshot: Codable {
    var lastSeq: Int64
    var items: [TimelineItem]
    var msgs: [String: Msg]
    var tasks: [String: BotTask]
    var approvals: [String: Approval]
    var info: BotInfo?
    var workspaceConfig: BotWorkspaceConfig
    var schedules: [Schedule]
    var draft: String
    var savedAt: Date
}

struct AgyChatSnapshot: Codable {
    var title: String
    var agentID: String
    var agentName: String
    var cwd: String
    var gitBranch: String?
    var mode: String
    var model: String
    var thinkingDepth: String
    var fastMode: Bool
    var messages: [AgyMessage]
    var modes: [AgyModeOption]
    var models: [AgyModelOption]
    var commands: [AgyCommandOption]
    var usedTokens: Int
    var maxTokens: Int
    var draft: String
    var savedAt: Date
}

/// 离线/弱网待同步队列（Outbox）条目：联网后自动重放，若远端并发修改则执行非破坏性冲突合并。
enum PendingSyncMutation: Codable, Hashable, Identifiable {
    case upsertPersonalEvent(id: String, event: PersonalCalendarEvent, baseUpdatedAt: String?, isNew: Bool, queuedAt: Date)
    case deletePersonalEvent(id: String, queuedAt: Date)
    case saveWorkspaceConfig(botID: String, config: BotWorkspaceConfig, base: BotWorkspaceConfig?, queuedAt: Date)

    var id: String {
        switch self {
        case .upsertPersonalEvent(let id, _, _, _, _): return "cal-upsert-\(id)"
        case .deletePersonalEvent(let id, _): return "cal-del-\(id)"
        case .saveWorkspaceConfig(let botID, _, _, _): return "wscfg-\(botID)"
        }
    }
}

struct HostWorkspaceSnapshot: Codable {
    var agyStatus: AgyStatus?
    var agyProjects: [AgyProject]
    var agySessions: [AgySessionSummary]
    var botSchedules: [AggregatedSchedule]
    var personalEvents: [PersonalCalendarEvent]
    var memos: [Memo]
    var workspaceConfigs: [String: BotWorkspaceConfig]
    var usageItems: [UsageSummaryItem]
    var fileTrees: [String: [AgyFileEntry]]
    var pendingOutbox: [PendingSyncMutation]
    var savedAt: Date

    init(
        agyStatus: AgyStatus?,
        agyProjects: [AgyProject],
        agySessions: [AgySessionSummary],
        botSchedules: [AggregatedSchedule],
        personalEvents: [PersonalCalendarEvent],
        memos: [Memo] = [],
        workspaceConfigs: [String: BotWorkspaceConfig],
        usageItems: [UsageSummaryItem],
        fileTrees: [String: [AgyFileEntry]],
        pendingOutbox: [PendingSyncMutation],
        savedAt: Date
    ) {
        self.agyStatus = agyStatus
        self.agyProjects = agyProjects
        self.agySessions = agySessions
        self.botSchedules = botSchedules
        self.personalEvents = personalEvents
        self.memos = memos
        self.workspaceConfigs = workspaceConfigs
        self.usageItems = usageItems
        self.fileTrees = fileTrees
        self.pendingOutbox = pendingOutbox
        self.savedAt = savedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agyStatus = try? c.decodeIfPresent(AgyStatus.self, forKey: .agyStatus)
        agyProjects = (try? c.decodeIfPresent([AgyProject].self, forKey: .agyProjects)) ?? []
        agySessions = (try? c.decodeIfPresent([AgySessionSummary].self, forKey: .agySessions)) ?? []
        botSchedules = (try? c.decodeIfPresent([AggregatedSchedule].self, forKey: .botSchedules)) ?? []
        personalEvents = (try? c.decodeIfPresent([PersonalCalendarEvent].self, forKey: .personalEvents)) ?? []
        memos = (try? c.decodeIfPresent([Memo].self, forKey: .memos)) ?? []
        workspaceConfigs = (try? c.decodeIfPresent([String: BotWorkspaceConfig].self, forKey: .workspaceConfigs)) ?? [:]
        usageItems = (try? c.decodeIfPresent([UsageSummaryItem].self, forKey: .usageItems)) ?? []
        fileTrees = (try? c.decodeIfPresent([String: [AgyFileEntry]].self, forKey: .fileTrees)) ?? [:]
        pendingOutbox = (try? c.decodeIfPresent([PendingSyncMutation].self, forKey: .pendingOutbox)) ?? []
        savedAt = (try? c.decodeIfPresent(Date.self, forKey: .savedAt)) ?? .distantPast
    }

    static let empty = HostWorkspaceSnapshot(
        agyStatus: nil,
        agyProjects: [],
        agySessions: [],
        botSchedules: [],
        personalEvents: [],
        memos: [],
        workspaceConfigs: [:],
        usageItems: [],
        fileTrees: [:],
        pendingOutbox: [],
        savedAt: .distantPast
    )
}

// MARK: - 冲突解决策略（参考 Obsidian Sync / Linear Sync）

enum SyncConflictResolver {
    /// 判断两条个人日程的实质内容是否不同（忽略时间戳与 ID）。
    static func personalEventContentDiffers(_ a: PersonalCalendarEvent, _ b: PersonalCalendarEvent) -> Bool {
        a.title != b.title
            || a.date != b.date
            || a.start_hour != b.start_hour
            || a.start_minute != b.start_minute
            || a.duration_minutes != b.duration_minutes
            || a.repeat_rule != b.repeat_rule
            || (a.color ?? "blue") != (b.color ?? "blue")
            || (a.note ?? "") != (b.note ?? "")
            || (a.completed ?? false) != (b.completed ?? false)
    }

    /// 3-Way 字段与集合级合并 BotWorkspaceConfig（类似 Git / CRDT 合并）：
    /// 手机改了「关联项目」、电脑改了「控制 Agent」时互不覆盖，双方改动同时保留。
    static func mergeWorkspaceConfig(
        base: BotWorkspaceConfig?,
        local: BotWorkspaceConfig,
        remote: BotWorkspaceConfig
    ) -> BotWorkspaceConfig {
        guard let base else {
            // 无基线时以最新时间戳优先；若均无时间戳以本地优先
            let localMs = Stamp.ms(local.updated_at)
            let remoteMs = Stamp.ms(remote.updated_at)
            return remoteMs > localMs ? remote : local
        }

        var merged = remote

        // 1. 标量字段：本地相对基线有修改则采用本地，否则保留远端
        if local.thinking_enabled != base.thinking_enabled {
            merged.thinking_enabled = local.thinking_enabled
        }
        if local.primary_agent != base.primary_agent {
            merged.primary_agent = local.primary_agent
        }

        // 2. 控制 Agent 列表：按 agent.id 做 3-way 合并
        let baseAgents = Dictionary(uniqueKeysWithValues: base.agents.map { ($0.id, $0) })
        let localAgents = Dictionary(uniqueKeysWithValues: local.agents.map { ($0.id, $0) })
        var remoteAgents = Dictionary(uniqueKeysWithValues: remote.agents.map { ($0.id, $0) })
        for (id, loc) in localAgents {
            if baseAgents[id] != loc {
                remoteAgents[id] = loc
            }
        }
        for id in baseAgents.keys where localAgents[id] == nil {
            remoteAgents[id] = nil
        }
        merged.agents = Array(remoteAgents.values).sorted { $0.id < $1.id }

        // 3. 关联项目：按 project_id 做 3-way 集合合并
        let baseProjs = Dictionary(uniqueKeysWithValues: base.linked_projects.map { ($0.project_id, $0) })
        let localProjs = Dictionary(uniqueKeysWithValues: local.linked_projects.map { ($0.project_id, $0) })
        var remoteProjs = Dictionary(uniqueKeysWithValues: remote.linked_projects.map { ($0.project_id, $0) })
        for (pid, loc) in localProjs {
            if baseProjs[pid] != loc {
                remoteProjs[pid] = loc
            }
        }
        for pid in baseProjs.keys where localProjs[pid] == nil {
            remoteProjs[pid] = nil
        }
        merged.linked_projects = Array(remoteProjs.values).sorted { $0.project_id < $1.project_id }

        // 4. Bot 互联集合：计算本地增删集合并叠加到远端
        let baseSet = Set(base.linked_bots)
        let localSet = Set(local.linked_bots)
        var remoteSet = Set(remote.linked_bots)
        remoteSet.formUnion(localSet.subtracting(baseSet))
        remoteSet.subtract(baseSet.subtracting(localSet))
        merged.linked_bots = Array(remoteSet).sorted()

        return merged
    }
}

// MARK: - 磁盘持久化缓存引擎（Application Support/Frog/cache/v1，原子写入，不卡主线程）

final class LocalCacheStore: @unchecked Sendable {
    static let shared = LocalCacheStore()

    private let ioQueue = DispatchQueue(label: "io.frogbot.localcache", qos: .utility)
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private var pendingWrites: [String: DispatchWorkItem] = [:]
    private var pendingPayloads: [String: (url: URL, data: Data)] = [:]
    private let lock = NSLock()

    private var rootDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Frog", isDirectory: true)
            .appendingPathComponent("cache", isDirectory: true)
            .appendingPathComponent("v1", isDirectory: true)
    }

    private func serverDir(_ serverID: UUID) -> URL {
        rootDir.appendingPathComponent(serverID.uuidString, isDirectory: true)
    }

    private func stableHash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func devicesURL(_ serverID: UUID) -> URL {
        serverDir(serverID).appendingPathComponent("devices.json")
    }

    private func workspaceURL(_ serverID: UUID) -> URL {
        serverDir(serverID).appendingPathComponent("workspace.json")
    }

    private func botURL(_ ref: BotRef) -> URL {
        serverDir(ref.server)
            .appendingPathComponent("bots", isDirectory: true)
            .appendingPathComponent(stableHash(ref.key) + ".json")
    }

    private func agyChatURL(serverID: UUID, sessionID: String) -> URL {
        serverDir(serverID)
            .appendingPathComponent("agy", isDirectory: true)
            .appendingPathComponent(stableHash(sessionID) + ".json")
    }

    // MARK: 同步读取（冷启动瞬开）

    func loadDevices(serverID: UUID) -> [DeviceGroup] {
        read(devicesURL(serverID), as: [DeviceGroup].self) ?? []
    }

    func loadWorkspace(serverID: UUID) -> HostWorkspaceSnapshot? {
        read(workspaceURL(serverID), as: HostWorkspaceSnapshot.self)
    }

    func loadBotSession(ref: BotRef) -> BotSessionSnapshot? {
        read(botURL(ref), as: BotSessionSnapshot.self)
    }

    func loadAgyChat(serverID: UUID, sessionID: String) -> AgyChatSnapshot? {
        read(agyChatURL(serverID: serverID, sessionID: sessionID), as: AgyChatSnapshot.self)
    }

    // MARK: 防抖异步写入（不阻塞主线程）

    func saveDevices(_ groups: [DeviceGroup], serverID: UUID) {
        scheduleWrite(key: "dev:\(serverID)", url: devicesURL(serverID), value: groups, delay: 0.25)
    }

    func saveWorkspace(_ snapshot: HostWorkspaceSnapshot, serverID: UUID) {
        var trimmed = snapshot
        if trimmed.fileTrees.count > 120 {
            let keepKeys = Array(trimmed.fileTrees.keys.prefix(120))
            trimmed.fileTrees = trimmed.fileTrees.filter { keepKeys.contains($0.key) }
        }
        scheduleWrite(key: "ws:\(serverID)", url: workspaceURL(serverID), value: trimmed, delay: 0.35)
    }

    func saveBotSession(_ snapshot: BotSessionSnapshot, ref: BotRef) {
        var trimmed = snapshot
        if trimmed.items.count > 300 {
            trimmed.items = Array(trimmed.items.suffix(300))
            let msgIDs = Set(trimmed.items.filter { $0.kind == .msg }.map(\.id))
            let taskIDs = Set(trimmed.items.filter { $0.kind == .task }.map(\.id))
            let appIDs = Set(trimmed.items.filter { $0.kind == .approval }.map(\.id))
            trimmed.msgs = trimmed.msgs.filter { msgIDs.contains($0.key) }
            trimmed.tasks = trimmed.tasks.filter { taskIDs.contains($0.key) }
            trimmed.approvals = trimmed.approvals.filter { appIDs.contains($0.key) }
        }
        scheduleWrite(key: "bot:\(ref.key)", url: botURL(ref), value: trimmed, delay: 0.4)
    }

    func saveAgyChat(_ snapshot: AgyChatSnapshot, serverID: UUID, sessionID: String) {
        var trimmed = snapshot
        if trimmed.messages.count > 150 {
            trimmed.messages = Array(trimmed.messages.suffix(150))
        }
        scheduleWrite(key: "agy:\(serverID):\(sessionID)", url: agyChatURL(serverID: serverID, sessionID: sessionID), value: trimmed, delay: 0.4)
    }

    func deleteBotSession(ref: BotRef) {
        let key = "bot:\(ref.key)"
        let u = botURL(ref)
        lock.lock()
        pendingWrites.removeValue(forKey: key)?.cancel()
        pendingPayloads.removeValue(forKey: key)
        lock.unlock()
        ioQueue.async { try? FileManager.default.removeItem(at: u) }
    }

    func deleteAgyChat(serverID: UUID, sessionID: String) {
        let key = "agy:\(serverID):\(sessionID)"
        let u = agyChatURL(serverID: serverID, sessionID: sessionID)
        lock.lock()
        pendingWrites.removeValue(forKey: key)?.cancel()
        pendingPayloads.removeValue(forKey: key)
        lock.unlock()
        ioQueue.async { try? FileManager.default.removeItem(at: u) }
    }

    func clearServer(_ serverID: UUID) {
        let dir = serverDir(serverID)
        lock.lock()
        let prefix = serverID.uuidString
        for (k, item) in pendingWrites where k.contains(prefix) {
            item.cancel()
            pendingWrites[k] = nil
            pendingPayloads[k] = nil
        }
        lock.unlock()
        ioQueue.async { try? FileManager.default.removeItem(at: dir) }
    }

    /// 退后台时立即刷盘，防止最后几百毫秒内的防抖写入丢失。
    func flushAll() {
        lock.lock()
        let payloads = pendingPayloads
        for (_, work) in pendingWrites { work.cancel() }
        pendingWrites.removeAll()
        pendingPayloads.removeAll()
        lock.unlock()

        guard !payloads.isEmpty else { return }
        ioQueue.sync {
            for (_, item) in payloads {
                Self.writeAtomic(item.data, to: item.url)
            }
        }
    }

    // MARK: 内部文件读写

    private func read<T: Decodable>(_ url: URL, as type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func scheduleWrite<T: Encodable>(key: String, url: URL, value: T, delay: TimeInterval) {
        guard let data = try? encoder.encode(value) else { return }
        lock.lock()
        pendingWrites[key]?.cancel()
        pendingPayloads[key] = (url, data)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let payload = self.pendingPayloads.removeValue(forKey: key)
            self.pendingWrites.removeValue(forKey: key)
            self.lock.unlock()
            if let payload {
                Self.writeAtomic(payload.data, to: payload.url)
            }
        }
        pendingWrites[key] = work
        lock.unlock()
        ioQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func writeAtomic(_ data: Data, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
