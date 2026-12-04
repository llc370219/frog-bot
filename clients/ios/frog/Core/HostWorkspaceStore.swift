import Foundation
import Observation

/// 单台 frog 主机的 Local-First 工作台数据层：
/// 1. 冷启动时 0ms 从磁盘快照恢复 Coding 项目/会话、全局日程、工作区配置、用量与项目树；
/// 2. 联网后后台静默刷新与 Diff 更新，避免白屏等待与画面闪烁；
/// 3. 弱网/离线时支持本地先行修改并进入 Outbox 待同步队列；联网回放时采用 Obsidian 风格的
///    「非破坏性冲突副本（个人日程）+ 3-Way 字段/集合级合并（工作区配置）」，绝不静默丢数据。
@MainActor
@Observable
final class HostWorkspaceStore {
    let server: ServerEntry
    let agy: AgyStore

    var botSchedules: [AggregatedSchedule] = []
    var personalEvents: [PersonalCalendarEvent] = []
    var memos: [Memo] = []
    var workspaceConfigs: [String: BotWorkspaceConfig] = [:]
    var usageItems: [UsageSummaryItem] = []
    var fileTrees: [String: [AgyFileEntry]] = [:]
    var pendingOutbox: [PendingSyncMutation] = []

    var loadingSchedules = false
    var loadingMemos = false
    var loadingUsage = false
    var syncingOutbox = false
    var syncNotice: String?
    var lastError: String?

    init(server: ServerEntry) {
        self.server = server
        self.agy = AgyStore(server: server)

        // Local-First：启动立即加载上次本地快照
        if let snap = LocalCacheStore.shared.loadWorkspace(serverID: server.id) {
            self.agy.status = snap.agyStatus
            self.agy.projects = snap.agyProjects
            self.agy.sessions = snap.agySessions
            self.botSchedules = snap.botSchedules
            self.personalEvents = snap.personalEvents
            self.memos = Self.sortMemos(snap.memos)
            self.workspaceConfigs = snap.workspaceConfigs
            self.usageItems = snap.usageItems.filter { !$0.isPlaceholderUnavailable }
            self.fileTrees = snap.fileTrees
            self.pendingOutbox = snap.pendingOutbox
        }

        self.agy.onDidUpdate = { [weak self] in
            self?.persistSnapshot()
        }
    }

    var client: ServerClient { server.client }

    var localBots: [BotProfile] {
        server.devices.first(where: { $0.id == "local" })?.bots
            ?? server.devices.first?.bots
            ?? []
    }

    func persistSnapshot() {
        let snap = HostWorkspaceSnapshot(
            agyStatus: agy.status,
            agyProjects: agy.projects,
            agySessions: agy.sessions,
            botSchedules: botSchedules,
            personalEvents: personalEvents,
            memos: memos,
            workspaceConfigs: workspaceConfigs,
            usageItems: usageItems,
            fileTrees: fileTrees,
            pendingOutbox: pendingOutbox,
            savedAt: Date()
        )
        LocalCacheStore.shared.saveWorkspace(snap, serverID: server.id)
    }

    // MARK: - 缓存项目目录树

    private func fileTreeCacheKey(projectID: String, rootPath: String, dir: String) -> String {
        let scope = rootPath.isEmpty ? projectID : "root:\(rootPath)"
        return "\(scope)|\(dir)"
    }

    func cachedFiles(projectID: String, rootPath: String = "", dir: String) -> [AgyFileEntry]? {
        fileTrees[fileTreeCacheKey(projectID: projectID, rootPath: rootPath, dir: dir)]
    }

    func loadAndCacheFiles(projectID: String, rootPath: String = "", dir: String) async throws -> [AgyFileEntry] {
        let fresh = try await agy.loadFiles(projectID: projectID, rootPath: rootPath, dir: dir)
        let key = fileTreeCacheKey(projectID: projectID, rootPath: rootPath, dir: dir)
        if fileTrees[key] != fresh {
            fileTrees[key] = fresh
            persistSnapshot()
        }
        return fresh
    }

    // MARK: - 综合刷新

    func refreshWorkspace() async {
        await flushPendingOutbox()
        async let a: Void = agy.loadAll()
        async let b: Void = refreshWorkspaceConfigs()
        _ = await (a, b)
    }

    func refreshAll() async {
        await flushPendingOutbox()
        async let a: Void = agy.loadAll()
        async let b: Void = refreshSchedules()
        async let c: Void = refreshWorkspaceConfigs()
        async let d: Void = refreshUsage()
        async let e: Void = refreshMemos()
        _ = await (a, b, c, d, e)
    }

    // MARK: - 离线待同步 Outbox 回放与 Obsidian 风格冲突解决

    func flushPendingOutbox() async {
        guard !pendingOutbox.isEmpty, !syncingOutbox else { return }
        syncingOutbox = true
        defer { syncingOutbox = false }

        let queue = pendingOutbox
        var remaining: [PendingSyncMutation] = []
        var conflicts: [String] = []

        // 批量预拉远端个人日程，用于检测并发编辑冲突
        var remotePersonalByID: [String: PersonalCalendarEvent]? = nil
        let hasPersonalUpsert = queue.contains {
            if case .upsertPersonalEvent(_, _, _, false, _) = $0 { return true }
            return false
        }
        if hasPersonalUpsert {
            if let list: [PersonalCalendarEvent] = try? await client.get("/api/calendar/events") {
                remotePersonalByID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            }
        }

        for mutation in queue {
            do {
                switch mutation {
                case .upsertPersonalEvent(let localID, var localEv, let baseUpdatedAt, let isNew, _):
                    if isNew || localID.hasPrefix("local_") {
                        localEv.id = ""
                        let created: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: localEv)
                        personalEvents.removeAll { $0.id == localID }
                        personalEvents.append(created)
                    } else if let remote = remotePersonalByID?[localID] {
                        let remoteChanged = (remote.updated_at != nil && baseUpdatedAt != nil && remote.updated_at != baseUpdatedAt)
                        if remoteChanged && SyncConflictResolver.personalEventContentDiffers(localEv, remote) {
                            // Obsidian Sync 风格：绝不静默丢数据——保留远端版本，同时创建一份非破坏性冲突副本
                            var copyEv = localEv
                            copyEv.id = ""
                            if !copyEv.title.hasSuffix("（冲突副本）") {
                                copyEv.title += "（冲突副本）"
                            }
                            let createdCopy: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: copyEv)
                            if let idx = personalEvents.firstIndex(where: { $0.id == localID }) {
                                personalEvents[idx] = remote
                            }
                            personalEvents.append(createdCopy)
                            conflicts.append(localEv.title)
                        } else {
                            let encID = localID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? localID
                            let updated: PersonalCalendarEvent = try await client.send("PUT", "/api/calendar/events/\(encID)", body: localEv)
                            if let idx = personalEvents.firstIndex(where: { $0.id == localID }) {
                                personalEvents[idx] = updated
                            }
                        }
                    } else {
                        // 远端已被删但本地有编辑：重建以防用户内容丢失
                        localEv.id = ""
                        let recreated: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: localEv)
                        personalEvents.removeAll { $0.id == localID }
                        personalEvents.append(recreated)
                    }

                case .deletePersonalEvent(let id, _):
                    if !id.hasPrefix("local_") {
                        let encID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
                        do {
                            try await client.post("/api/calendar/events/\(encID)", method: "DELETE")
                        } catch let e as APIError where e.status == 404 {
                            // 远端已删，幂等视为成功
                        }
                    }

                case .saveWorkspaceConfig(let botID, let localCfg, let baseCfg, _):
                    let enc = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
                    let finalCfg: BotWorkspaceConfig
                    if let remoteCfg: BotWorkspaceConfig = try? await client.get("/api/bots/\(enc)/workspace-config") {
                        finalCfg = SyncConflictResolver.mergeWorkspaceConfig(base: baseCfg, local: localCfg, remote: remoteCfg)
                    } else {
                        finalCfg = localCfg
                    }
                    let saved: BotWorkspaceConfig = try await client.send("POST", "/api/bots/\(enc)/workspace-config", body: finalCfg)
                    workspaceConfigs[botID] = saved
                }
            } catch {
                if Self.isNetworkUnavailable(error) {
                    remaining.append(mutation)
                }
                // 非网络错误（如格式错误）不再无限重试
            }
        }

        pendingOutbox = remaining
        if !conflicts.isEmpty {
            let names = conflicts.prefix(2).joined(separator: "、")
            syncNotice = "「\(names)」在两端同时被修改，已自动保留远端并生成冲突副本"
        }
        persistSnapshot()
    }

    private func enqueueMutation(_ m: PendingSyncMutation) {
        pendingOutbox.removeAll { $0.id == m.id }
        pendingOutbox.append(m)
        persistSnapshot()
    }

    private static func isNetworkUnavailable(_ error: Error) -> Bool {
        if case APIError.network = error { return true }
        return false
    }

    // MARK: - 用量与余额

    func refreshUsage() async {
        loadingUsage = true
        defer { loadingUsage = false }
        do {
            let resp: UsageSummaryResponse = try await client.get("/api/usage/summary")
            let filtered = resp.items.filter { !$0.isPlaceholderUnavailable }
            if usageItems != filtered {
                usageItems = filtered
                persistSnapshot()
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 旧后端兼容：保留缓存
        }
    }

    // MARK: - Bot 工作区关联配置

    func refreshWorkspaceConfigs() async {
        do {
            let remoteMap: [String: BotWorkspaceConfig] = try await client.get("/api/workspace-configs")
            // 保留有未同步离线改动的 Bot 配置，防止被旧远端覆写
            var next = remoteMap
            for m in pendingOutbox {
                if case .saveWorkspaceConfig(let botID, let cfg, _, _) = m {
                    next[botID] = cfg
                }
            }
            if workspaceConfigs != next {
                workspaceConfigs = next
                persistSnapshot()
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 保持本地缓存
        }
    }

    func linkedBots(forProjectID projectID: String) -> [(profile: BotProfile, writable: Bool)] {
        localBots.compactMap { bot in
            guard let cfg = workspaceConfigs[bot.id],
                  let link = cfg.linked_projects.first(where: { $0.project_id == projectID }) else {
                return nil
            }
            return (bot, link.writable)
        }
    }

    func isBotLinked(_ botID: String, toProjectID projectID: String) -> Bool {
        workspaceConfigs[botID]?.linked_projects.contains(where: { $0.project_id == projectID }) ?? false
    }

    func hasPendingWorkspaceConfig(for botID: String) -> Bool {
        pendingOutbox.contains { $0.id == "wscfg-\(botID)" }
    }

    @discardableResult
    func saveWorkspaceConfig(botID: String, config: BotWorkspaceConfig) async throws -> BotWorkspaceConfig {
        let base = workspaceConfigs[botID]
        workspaceConfigs[botID] = config
        persistSnapshot()

        let encoded = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        do {
            let saved: BotWorkspaceConfig = try await client.send("POST", "/api/bots/\(encoded)/workspace-config", body: config)
            workspaceConfigs[botID] = saved
            pendingOutbox.removeAll { $0.id == "wscfg-\(botID)" }
            persistSnapshot()
            return saved
        } catch {
            if Self.isNetworkUnavailable(error) {
                enqueueMutation(.saveWorkspaceConfig(botID: botID, config: config, base: base, queuedAt: Date()))
                return config
            }
            if let base { workspaceConfigs[botID] = base }
            persistSnapshot()
            throw error
        }
    }

    func setBotProjectLink(botID: String, projectID: String, linked: Bool, writable: Bool = true) async throws {
        var cfg = workspaceConfigs[botID] ?? .default
        cfg.linked_projects.removeAll { $0.project_id == projectID }
        if linked {
            cfg.linked_projects.append(BotProjectLink(project_id: projectID, writable: writable))
        }
        _ = try await saveWorkspaceConfig(botID: botID, config: cfg)
    }

    // MARK: - 全局日程（Bot 自动化 + 个人日历）

    func refreshSchedules() async {
        await flushPendingOutbox()
        loadingSchedules = true
        defer { loadingSchedules = false }
        lastError = nil

        async let botsTask: [AggregatedSchedule] = fetchAllBotSchedules()
        async let personalTask: [PersonalCalendarEvent] = fetchPersonalEvents()
        let (bList, pList) = await (botsTask, personalTask)
        var changed = false
        if botSchedules != bList {
            botSchedules = bList
            changed = true
        }
        // 若仍有离线待同步的个人日程变更，叠加到远端结果上，防止本地未提交修改在离线期间“闪没”
        let reconciledPersonal = applyPendingPersonalOverlay(onto: pList)
        if personalEvents != reconciledPersonal {
            personalEvents = reconciledPersonal
            changed = true
        }
        if changed { persistSnapshot() }
    }

    private func applyPendingPersonalOverlay(onto remote: [PersonalCalendarEvent]) -> [PersonalCalendarEvent] {
        var result = remote
        for m in pendingOutbox {
            switch m {
            case .upsertPersonalEvent(let id, let ev, _, _, _):
                if let idx = result.firstIndex(where: { $0.id == id }) {
                    result[idx] = ev
                } else {
                    result.append(ev)
                }
            case .deletePersonalEvent(let id, _):
                result.removeAll { $0.id == id }
            case .saveWorkspaceConfig:
                break
            }
        }
        return result
    }

    private func fetchAllBotSchedules() async -> [AggregatedSchedule] {
        do {
            return try await client.get("/api/schedules/all")
        } catch let e as APIError where e.status == 404 {
            var merged: [AggregatedSchedule] = []
            for bot in localBots {
                let enc = bot.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bot.id
                if let list: [Schedule] = try? await client.get("/api/bots/\(enc)/schedules") {
                    for s in list {
                        merged.append(AggregatedSchedule(
                            id: s.id,
                            bot_id: bot.id,
                            bot_name: bot.name,
                            bot_avatar_slot: bot.avatarSlot,
                            title: s.title,
                            prompt: s.prompt,
                            enabled: s.enabled,
                            kind: s.kind,
                            timezone: s.timezone,
                            hour: s.hour,
                            minute: s.minute,
                            weekdays: s.weekdays,
                            month_days: s.month_days,
                            interval_minutes: s.interval_minutes,
                            window_start: s.window_start,
                            window_end: s.window_end,
                            cron_expr: s.cron_expr,
                            overlap: s.overlap,
                            summary: s.summary,
                            next_run_local: s.next_run_local,
                            last_run_local: s.last_run_local,
                            last_status: s.last_status,
                            at_local: s.at_local
                        ))
                    }
                }
            }
            return merged
        } catch where error.isCancellation {
            return botSchedules
        } catch {
            // 断网时保留本地缓存不报错遮挡界面
            if !Self.isNetworkUnavailable(error) { lastError = error.localizedDescription }
            return botSchedules
        }
    }

    private func fetchPersonalEvents() async -> [PersonalCalendarEvent] {
        do {
            return try await client.get("/api/calendar/events")
        } catch let e as APIError where e.status == 404 {
            return []
        } catch where error.isCancellation {
            return personalEvents
        } catch {
            if !Self.isNetworkUnavailable(error) { lastError = error.localizedDescription }
            return personalEvents
        }
    }

    // MARK: - Bot 自动化日程 CRUD

    func toggleBotSchedule(botID: String, scheduleID: String, enabled: Bool) async throws {
        let prev = botSchedules
        if let idx = botSchedules.firstIndex(where: { $0.id == scheduleID && $0.bot_id == botID }) {
            botSchedules[idx].enabled = enabled
            persistSnapshot()
        }
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let encID = scheduleID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scheduleID
        let action = enabled ? "resume" : "pause"
        do {
            try await client.post("/api/bots/\(encBot)/schedules/\(encID)/\(action)")
            await refreshSchedules()
        } catch {
            botSchedules = prev
            persistSnapshot()
            throw error
        }
    }

    func runBotScheduleNow(botID: String, scheduleID: String) async throws {
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let encID = scheduleID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scheduleID
        try await client.post("/api/bots/\(encBot)/schedules/\(encID)/run")
        await refreshSchedules()
    }

    func createBotSchedule(botID: String, draft: ScheduleDraftPayload) async throws {
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let _: Schedule = try await client.send("POST", "/api/bots/\(encBot)/schedules", body: draft)
        await refreshSchedules()
    }

    func updateBotSchedule(botID: String, scheduleID: String, draft: ScheduleDraftPayload) async throws {
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let encID = scheduleID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scheduleID
        let _: Schedule = try await client.send("PUT", "/api/bots/\(encBot)/schedules/\(encID)", body: draft)
        await refreshSchedules()
    }

    func deleteBotSchedule(botID: String, scheduleID: String) async throws {
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let encID = scheduleID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scheduleID
        try await client.post("/api/bots/\(encBot)/schedules/\(encID)/delete")
        botSchedules.removeAll { $0.id == scheduleID && $0.bot_id == botID }
        persistSnapshot()
    }

    // MARK: - 个人日程 CRUD（支持本地先行 + 离线入队 + 冲突副本保护）

    func createPersonalEvent(_ ev: PersonalCalendarEvent) async throws {
        var temp = ev
        let tempID = "local_\(UUID().uuidString.prefix(12))"
        temp.id = tempID
        personalEvents.append(temp)
        persistSnapshot()

        do {
            let created: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: ev)
            personalEvents.removeAll { $0.id == tempID }
            personalEvents.append(created)
            persistSnapshot()
            await refreshSchedules()
        } catch {
            if Self.isNetworkUnavailable(error) {
                enqueueMutation(.upsertPersonalEvent(id: tempID, event: temp, baseUpdatedAt: nil, isNew: true, queuedAt: Date()))
                return
            }
            personalEvents.removeAll { $0.id == tempID }
            persistSnapshot()
            throw error
        }
    }

    func updatePersonalEvent(_ ev: PersonalCalendarEvent) async throws {
        let original = personalEvents.first(where: { $0.id == ev.id })
        let baseUpdatedAt = original?.updated_at
        if let idx = personalEvents.firstIndex(where: { $0.id == ev.id }) {
            personalEvents[idx] = ev
            persistSnapshot()
        }

        if ev.id.hasPrefix("local_") {
            enqueueMutation(.upsertPersonalEvent(id: ev.id, event: ev, baseUpdatedAt: nil, isNew: true, queuedAt: Date()))
            return
        }

        let encID = ev.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ev.id
        do {
            // 冲突预检：若远端刚被另一端改过且内容不同，保留远端并自动生成冲突副本
            if let remoteList: [PersonalCalendarEvent] = try? await client.get("/api/calendar/events"),
               let remote = remoteList.first(where: { $0.id == ev.id }),
               let rUpd = remote.updated_at, let bUpd = baseUpdatedAt, rUpd != bUpd,
               SyncConflictResolver.personalEventContentDiffers(ev, remote) {
                var copyEv = ev
                copyEv.id = ""
                if !copyEv.title.hasSuffix("（冲突副本）") { copyEv.title += "（冲突副本）" }
                let _: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: copyEv)
                syncNotice = "「\(ev.title)」在其他设备同时被修改，已自动保留远端并生成冲突副本"
                await refreshSchedules()
                return
            }

            let updated: PersonalCalendarEvent = try await client.send("PUT", "/api/calendar/events/\(encID)", body: ev)
            if let idx = personalEvents.firstIndex(where: { $0.id == updated.id }) {
                personalEvents[idx] = updated
            }
            persistSnapshot()
            await refreshSchedules()
        } catch {
            if Self.isNetworkUnavailable(error) {
                enqueueMutation(.upsertPersonalEvent(id: ev.id, event: ev, baseUpdatedAt: baseUpdatedAt, isNew: false, queuedAt: Date()))
                return
            }
            if let original, let idx = personalEvents.firstIndex(where: { $0.id == ev.id }) {
                personalEvents[idx] = original
                persistSnapshot()
            }
            throw error
        }
    }

    func deletePersonalEvent(_ id: String) async throws {
        let backup = personalEvents.first(where: { $0.id == id })
        personalEvents.removeAll { $0.id == id }
        persistSnapshot()

        if id.hasPrefix("local_") {
            pendingOutbox.removeAll { $0.id == "cal-upsert-\(id)" }
            persistSnapshot()
            return
        }

        let encID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        do {
            try await client.post("/api/calendar/events/\(encID)", method: "DELETE")
            pendingOutbox.removeAll { $0.id == "cal-upsert-\(id)" || $0.id == "cal-del-\(id)" }
            persistSnapshot()
        } catch {
            if Self.isNetworkUnavailable(error) {
                pendingOutbox.removeAll { $0.id == "cal-upsert-\(id)" }
                enqueueMutation(.deletePersonalEvent(id: id, queuedAt: Date()))
                return
            }
            if let backup {
                personalEvents.append(backup)
                persistSnapshot()
            }
            throw error
        }
    }

    // MARK: - 宿主机全局备忘录 CRUD（AI 可读 / 可选可写，支持本地快照缓存）

    static func sortMemos(_ list: [Memo]) -> [Memo] {
        list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return (a.updated_at ?? "") > (b.updated_at ?? "")
        }
    }

    func refreshMemos() async {
        loadingMemos = true
        defer { loadingMemos = false }
        do {
            let list: [Memo] = try await client.get("/api/memos")
            let sorted = Self.sortMemos(list)
            if memos != sorted {
                memos = sorted
                persistSnapshot()
            }
        } catch let e as APIError where e.status == 404 {
            if !memos.isEmpty {
                memos = []
                persistSnapshot()
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 弱网/离线时保留本地缓存
        }
    }

    func upsertMemoLocal(_ memo: Memo) {
        var next = memos
        if let idx = next.firstIndex(where: { $0.id == memo.id }) {
            next[idx] = memo
        } else {
            next.insert(memo, at: 0)
        }
        memos = Self.sortMemos(next)
        persistSnapshot()
    }

    @discardableResult
    func createMemo(_ draft: MemoDraft) async throws -> Memo {
        let created: Memo = try await client.send("POST", "/api/memos", body: draft)
        upsertMemoLocal(created)
        return created
    }

    @discardableResult
    func updateMemo(id: String, draft: MemoDraft) async throws -> Memo {
        let encID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let updated: Memo = try await client.send("PUT", "/api/memos/\(encID)", body: draft)
        upsertMemoLocal(updated)
        return updated
    }

    func deleteMemo(id: String) async throws {
        let encID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        try await client.post("/api/memos/\(encID)", method: "DELETE")
        memos.removeAll { $0.id == id }
        persistSnapshot()
    }
}
