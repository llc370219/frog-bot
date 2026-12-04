import Foundation
import Observation

/// 单台 frog 主机的 macOS 工作台数据层：
/// 统一托管日程（Bot 自动化 + 个人日历）、Bot 工作区关联（项目 / Agent / Bot 互联）、
/// 用量额度以及项目目录树缓存，为右侧检查栏提供实时数据。
@MainActor
@Observable
final class MacHostWorkspaceStore {
    let server: ServerEntry
    let agy: AgyStore

    var botSchedules: [AggregatedSchedule] = []
    var personalEvents: [PersonalCalendarEvent] = []
    var memos: [Memo] = []
    var workspaceConfigs: [String: BotWorkspaceConfig] = [:]
    var usageItems: [UsageSummaryItem] = []
    var fileTrees: [String: [AgyFileEntry]] = [:]

    var loadingSchedules = false
    var loadingMemos = false
    var loadingUsage = false
    var lastError: String?

    init(server: ServerEntry, agy: AgyStore) {
        self.server = server
        self.agy = agy
    }

    var client: ServerClient { server.client }

    var localBots: [BotProfile] {
        server.devices.first(where: { $0.id == "local" })?.bots
            ?? server.devices.first?.bots
            ?? []
    }

    // MARK: - 综合刷新

    func refreshAll() async {
        guard server.isOnline else { return }
        async let a: Void = agy.loadAll()
        async let b: Void = refreshSchedules()
        async let c: Void = refreshWorkspaceConfigs()
        async let d: Void = refreshUsage()
        async let e: Void = refreshMemos()
        _ = await (a, b, c, d, e)
    }

    func refreshWorkspace() async {
        guard server.isOnline else { return }
        async let a: Void = agy.loadAll()
        async let b: Void = refreshWorkspaceConfigs()
        _ = await (a, b)
    }

    // MARK: - 项目目录树缓存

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
        }
        return fresh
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
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 旧后端兼容：保持现有列表
        }
    }

    // MARK: - Bot 工作区关联（项目 / Agent / 互联 Bot）

    func refreshWorkspaceConfigs() async {
        do {
            let remoteMap: [String: BotWorkspaceConfig] = try await client.get("/api/workspace-configs")
            if workspaceConfigs != remoteMap {
                workspaceConfigs = remoteMap
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 旧后端兼容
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

    func config(forBotID botID: String) -> BotWorkspaceConfig {
        workspaceConfigs[botID] ?? .default
    }

    func linkedProjects(forBotID botID: String) -> [(project: AgyProject, link: BotProjectLink)] {
        let links = config(forBotID: botID).linked_projects
        var byID: [String: AgyProject] = [:]
        for p in agy.projects { byID[p.id] = p }
        return links.compactMap { link in
            guard let proj = byID[link.project_id] else { return nil }
            return (proj, link)
        }
    }

    @discardableResult
    func saveWorkspaceConfig(botID: String, config: BotWorkspaceConfig) async throws -> BotWorkspaceConfig {
        let prev = workspaceConfigs[botID]
        workspaceConfigs[botID] = config
        let encoded = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        do {
            let saved: BotWorkspaceConfig = try await client.send("POST", "/api/bots/\(encoded)/workspace-config", body: config)
            workspaceConfigs[botID] = saved
            return saved
        } catch {
            if let prev { workspaceConfigs[botID] = prev } else { workspaceConfigs[botID] = nil }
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

    func setBotProjectWritable(botID: String, projectID: String, writable: Bool) async throws {
        var cfg = workspaceConfigs[botID] ?? .default
        guard let idx = cfg.linked_projects.firstIndex(where: { $0.project_id == projectID }) else { return }
        cfg.linked_projects[idx].writable = writable
        _ = try await saveWorkspaceConfig(botID: botID, config: cfg)
    }

    // MARK: - 全局日程（Bot 自动化 + 个人日历）

    func refreshSchedules() async {
        loadingSchedules = true
        defer { loadingSchedules = false }
        lastError = nil

        async let botsTask: [AggregatedSchedule] = fetchAllBotSchedules()
        async let personalTask: [PersonalCalendarEvent] = fetchPersonalEvents()
        let (bList, pList) = await (botsTask, personalTask)
        if botSchedules != bList { botSchedules = bList }
        if personalEvents != pList { personalEvents = pList }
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
            lastError = error.localizedDescription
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
            return personalEvents
        }
    }

    // MARK: - Bot 自动化日程 CRUD

    func toggleBotSchedule(botID: String, scheduleID: String, enabled: Bool) async throws {
        let prev = botSchedules
        if let idx = botSchedules.firstIndex(where: { $0.id == scheduleID && $0.bot_id == botID }) {
            botSchedules[idx].enabled = enabled
        }
        let encBot = botID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botID
        let encID = scheduleID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? scheduleID
        let action = enabled ? "resume" : "pause"
        do {
            try await client.post("/api/bots/\(encBot)/schedules/\(encID)/\(action)")
            await refreshSchedules()
        } catch {
            botSchedules = prev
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
    }

    // MARK: - 个人日程 CRUD

    func createPersonalEvent(_ ev: PersonalCalendarEvent) async throws {
        let created: PersonalCalendarEvent = try await client.send("POST", "/api/calendar/events", body: ev)
        personalEvents.append(created)
        await refreshSchedules()
    }

    func updatePersonalEvent(_ ev: PersonalCalendarEvent) async throws {
        let encID = ev.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ev.id
        let updated: PersonalCalendarEvent = try await client.send("PUT", "/api/calendar/events/\(encID)", body: ev)
        if let idx = personalEvents.firstIndex(where: { $0.id == updated.id }) {
            personalEvents[idx] = updated
        }
        await refreshSchedules()
    }

    func deletePersonalEvent(_ id: String) async throws {
        let encID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        try await client.post("/api/calendar/events/\(encID)", method: "DELETE")
        personalEvents.removeAll { $0.id == id }
    }

    // MARK: - 宿主机全局备忘录（AI 可读 / 可选可写）

    static func sortMemos(_ list: [Memo]) -> [Memo] {
        list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return (a.updated_at ?? "") > (b.updated_at ?? "")
        }
    }

    func refreshMemos() async {
        guard server.isOnline else { return }
        loadingMemos = true
        defer { loadingMemos = false }
        do {
            let list: [Memo] = try await client.get("/api/memos")
            let sorted = Self.sortMemos(list)
            if memos != sorted {
                memos = sorted
            }
        } catch let e as APIError where e.status == 404 {
            memos = []
        } catch where error.isCancellation {
            return
        } catch {
            // 保留现有列表，避免短暂抖动清空界面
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
    }
}
