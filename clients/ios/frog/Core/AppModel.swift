import Foundation
import UIKit
import UserNotifications
import Observation
import SwiftUI

enum ServerStatus: Equatable {
    case connecting
    case online
    case needsLogin
    case offline(String)
}

/// 面板里的一台服务器：连接设置、在线状态、上面的设备和 Bot 列表。
@MainActor
@Observable
final class ServerEntry: Identifiable {
    let id: UUID
    var config: ServerConfig
    var client: ServerClient
    var status: ServerStatus = .connecting
    var devices: [DeviceGroup] = []
    var authEnabled = true

    @ObservationIgnored var onNeedsLogin: ((ServerEntry) -> Void)?
    @ObservationIgnored var pollTask: Task<Void, Never>?

    init(config: ServerConfig) {
        id = config.id
        self.config = config
        client = ServerClient(config: config)
        // Local-First：冷启动立即从本机缓存恢复上次的设备和 Bot 列表，零白屏秒开
        devices = LocalCacheStore.shared.loadDevices(serverID: config.id)
    }

    var name: String { config.name }
    var isOnline: Bool { status == .online }

    func markNeedsLogin() {
        guard status != .needsLogin else { return }
        status = .needsLogin
        onNeedsLogin?(self)
    }
}

enum Route: Equatable { case chat, scheduler }

/// 偏好设置（「设置 › 外观 / 通知」）。外观由 RootView 用 preferredColorScheme 应用。
enum Prefs {
    static let appearance = "pref.appearance" // system | light | dark
    static let notifyApproval = "pref.notify.approval"
    static let notifyTask = "pref.notify.task"
    static let notifyReply = "pref.notify.reply"
    static let appBadge = "pref.appBadge"
    static let developerMode = "pref.developerMode"
    static let codingModeEnabled = "pref.developer.codingModeEnabled"
    static let sshEnabled = "pref.developer.sshEnabled"
    static let sshFontSize = "pref.developer.sshFontSize"
    static let sshKeepAwake = "pref.developer.sshKeepAwake"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            appearance: "system",
            notifyApproval: true, notifyTask: true, notifyReply: true, appBadge: true,
            developerMode: false, codingModeEnabled: true, sshEnabled: false, sshFontSize: 13.0, sshKeepAwake: true,
        ])
    }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

enum ActiveSheet: Identifiable, Equatable {
    case addServer
    case login(UUID)
    case editServer(UUID)
    case newBot(server: UUID, device: String)
    case editBot(BotRef)

    var id: String {
        switch self {
        case .addServer: return "add"
        case .login(let id): return "login-\(id)"
        case .editServer(let id): return "edit-\(id)"
        case .newBot(let s, let d): return "new-\(s)-\(d)"
        case .editBot(let r): return "bot-\(r.key)"
        }
    }
}

/// 整个面板的状态：服务器列表、当前选中的 Bot、每个 Bot 的实时会话、未读计数。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var servers: [ServerEntry] = []
    var selection: BotRef? {
        didSet {
            if let selection {
                unread[selection] = nil
                UserDefaults.standard.set(selection.key, forKey: Self.selectionKey)
            }
        }
    }
    var sheet: ActiveSheet?
    var unread: [BotRef: Int] = [:] { didSet { updateBadge() } }
    var route: Route = .chat
    /// 聊天页正显示在屏幕上（返回列表或切到别的页面时为 false），用来决定要不要提醒
    var chatOnScreen = false
    /// 点通知或列表要打开的 Bot：导航栈看到后推进聊天页
    var pendingOpen: BotRef?
    /// 打开设置窗口时要显示的服务器（从侧栏「服务器设置…」进来）
    var settingsServer: UUID?
    /// 客户端互联（设置 › 互联）
    let relay = RelayManager()

    /// 会话：一旦打开就一直连着（后台任务的进展和审批都能及时提醒）
    @ObservationIgnored private(set) var sessions: [BotRef: BotSession] = [:]
    /// 每台服务器共享的工作台数据层（Coding / 日程 / 项目 / 用量）
    @ObservationIgnored private var workspaces: [UUID: HostWorkspaceStore] = [:]
    /// 最多同时保持的事件流连接数
    private let maxSessions = 48

    private static let serversKey = "frog.servers"
    private static let selectionKey = "frog.selection"

    private init() {
        Prefs.registerDefaults()
        if let data = UserDefaults.standard.data(forKey: Self.serversKey),
           let configs = try? JSONDecoder().decode([ServerConfig].self, from: data) {
            servers = configs.map(ServerEntry.init)
        }
        if let key = UserDefaults.standard.string(forKey: Self.selectionKey) {
            selection = BotRef(key: key)
        }
        for s in servers {
            // 若本地已有缓存设备列表，立即初始化会话并从本地快照恢复聊天记录与最后消息预览
            if !s.devices.isEmpty {
                hydrateCachedSessions(s)
            }
            wire(s)
        }
        relay.attach(self)
    }

    var totalUnread: Int { unread.values.reduce(0, +) }

    func server(_ id: UUID) -> ServerEntry? { servers.first { $0.id == id } }

    /// 当前优先使用的服务器（优先在线，否则取第一台）
    var primaryServer: ServerEntry? {
        servers.first(where: \.isOnline) ?? servers.first
    }

    func workspace(for server: ServerEntry) -> HostWorkspaceStore {
        if let existing = workspaces[server.id] { return existing }
        let created = HostWorkspaceStore(server: server)
        workspaces[server.id] = created
        return created
    }

    func session(_ ref: BotRef) -> BotSession? { sessions[ref] }

    /// 返回该服务器下所有已创建的 Bot 会话（通过遍历 server.devices 确保 SwiftUI 视图订阅设备变更）
    func sessions(of server: ServerEntry) -> [BotSession] {
        var out: [BotSession] = []
        for g in server.devices {
            for b in g.bots {
                let ref = BotRef(server: server.id, device: g.id, bot: b.id)
                if let s = sessions[ref] {
                    out.append(s)
                }
            }
        }
        return out
    }

    // MARK: 服务器

    private func persist() {
        let configs = servers.map(\.config)
        if let data = try? JSONEncoder().encode(configs) {
            UserDefaults.standard.set(data, forKey: Self.serversKey)
        }
    }

    private func wire(_ s: ServerEntry) {
        s.onNeedsLogin = { [weak self] entry in self?.stopSessions(of: entry) }
        startPolling(s)
    }

    /// 每 10 秒刷新一次设备和 Bot 列表。每台服务器单独轮询，离线的不拖累别的。
    private func startPolling(_ s: ServerEntry) {
        s.pollTask?.cancel()
        s.pollTask = Task { [weak self, weak s] in
            while !Task.isCancelled {
                guard let self, let s else { return }
                await self.refresh(s)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    func refresh(_ s: ServerEntry) async {
        if s.status == .needsLogin { return }
        defer { relay.apply() }
        do {
            var groups: [DeviceGroup]
            do {
                groups = try await s.client.get("/api/devices")
            } catch let e as APIError where e.status == 404 {
                // 没有设备互联功能的旧版本：只有本机的 Bot
                let bots: [BotProfile] = try await s.client.get("/api/bots")
                groups = [DeviceGroup(id: "local", name: s.name, online: true, bots: bots)]
            }
            if s.devices != groups {
                s.devices = groups
            }
            LocalCacheStore.shared.saveDevices(groups, serverID: s.id)
            s.status = .online
            syncSessions(s)
            if let ws = workspaces[s.id], !ws.pendingOutbox.isEmpty {
                Task { await ws.flushPendingOutbox() }
            }
            // 选中的 Bot 不在了（或者还没选过）才换一个；别的服务器还没刷新时不要误判
            if let sel = selection {
                if sel.server == s.id && !exists(sel) || server(sel.server) == nil { selectFirst() }
            } else {
                selectFirst()
            }
        } catch APIError.unauthorized {
            s.markNeedsLogin()
        } catch where error.isCancellation {
            return
        } catch {
            s.status = .offline(error.localizedDescription)
        }
    }

    func exists(_ ref: BotRef) -> Bool {
        guard let s = server(ref.server) else { return false }
        return s.devices.contains { $0.id == ref.device && $0.bots.contains { $0.id == ref.bot } }
    }

    private func selectFirst() {
        for s in servers {
            for g in s.devices {
                if let b = g.bots.first {
                    selection = BotRef(server: s.id, device: g.id, bot: b.id)
                    return
                }
            }
        }
    }

    /// 冷启动时从缓存设备列表预先创建 BotSession（不立刻发流请求，等 refresh 在线后再连），
    /// 让首页 Bot 列表、最后一条消息、时间与点击进入历史聊天实现 0ms 秒开。
    private func hydrateCachedSessions(_ s: ServerEntry) {
        for g in s.devices {
            for b in g.bots {
                let ref = BotRef(server: s.id, device: g.id, bot: b.id)
                guard sessions[ref] == nil, sessions.count < maxSessions || ref == selection else { continue }
                let deviceName = g.id == "local" ? s.name : g.name
                let session = BotSession(ref: ref, profile: b, deviceName: deviceName, server: s)
                session.onNews = { [weak self] sess, text, kind in self?.handleNews(sess, text, kind) }
                sessions[ref] = session
            }
        }
    }

    /// 让会话和服务器上的 Bot 列表保持一致：新 Bot 开始连接，删掉的 Bot 断开。
    private func syncSessions(_ s: ServerEntry) {
        var alive = Set<BotRef>()
        for g in s.devices where g.online {
            for b in g.bots {
                let ref = BotRef(server: s.id, device: g.id, bot: b.id)
                alive.insert(ref)
                let deviceName = g.id == "local" ? s.name : g.name
                if let existing = sessions[ref] {
                    if existing.profile != b { existing.profile = b }
                    existing.deviceName = deviceName
                    existing.start()
                } else if sessions.count < maxSessions || ref == selection {
                    let session = BotSession(ref: ref, profile: b, deviceName: deviceName, server: s)
                    session.onNews = { [weak self] sess, text, kind in self?.handleNews(sess, text, kind) }
                    sessions[ref] = session
                    session.start()
                }
            }
        }
        // 设备离线时保留会话（它会自己重连）；Bot 被删除时才断开
        let removed = sessions.keys.filter { ref in
            ref.server == s.id && !alive.contains(ref) && !s.devices.contains { $0.id == ref.device && !$0.online }
        }
        for ref in removed {
            sessions[ref]?.stop()
            sessions[ref] = nil
            unread[ref] = nil
            LocalCacheStore.shared.deleteBotSession(ref: ref)
        }
    }

    func stopSessions(of s: ServerEntry) {
        for (ref, session) in sessions where ref.server == s.id { session.stop() }
    }

    /// 添加主机或更新连接设置。输入 froge2ee://、vless:// 或 frogp2p:// 时直接走端到端加密隧道。
    func connect(existing: ServerEntry?, name: String, address: String, username: String, password: String) async throws {
        if ServerConfig.extractTunnelURI(address) != nil {
            try await connectWithPairCode(address, existing: existing, customName: name)
            return
        }
        guard let url = ServerConfig.normalize(address) else {
            throw APIError.invalid("请输入有效的 froge2ee://、vless://、frogp2p:// 或 https:// 地址")
        }
        let user = username.trimmingCharacters(in: .whitespaces)
        var config = ServerConfig(
            id: existing?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespaces),
            url: url.absoluteString,
            username: user.isEmpty ? "admin" : user,
            tunnelURI: nil
        )
        let client = ServerClient(config: config)
        let me = try await client.me()
        if me.enabled && me.authenticated != true {
            guard !password.isEmpty else { throw APIError.invalid("请输入密码") }
            try await client.login(username: config.username, password: password)
        }
        try await finishConnect(existing: existing, config: &config, client: client, authEnabled: me.enabled, fallbackHost: url.host)
        syncTunnels()
    }

    /// 扫码或粘贴 froge2ee:// / vless:// / frogp2p:// 连接码，直连主机内网。
    func connectWithPairCode(_ raw: String, existing: ServerEntry? = nil, customName: String = "") async throws {
        guard let extracted = ServerConfig.extractTunnelURI(raw) else {
            throw APIError.invalid("未识别到有效的 froge2ee://、vless:// 或 frogp2p:// 连接码")
        }
        let preferredName = customName.trimmingCharacters(in: .whitespaces)
        let resolvedName: String
        let tunnelUser: String
        if extracted.uri.lowercased().hasPrefix("froge2ee://") {
            let parsed = try E2EEConfig.parse(extracted.uri)
            resolvedName = !preferredName.isEmpty ? preferredName : (extracted.serverName ?? parsed.serverName)
            tunnelUser = "e2ee"
        } else {
            let tun = try FrogBoxManager.shared.acquire(uri: extracted.uri)
            resolvedName = !preferredName.isEmpty ? preferredName : (extracted.serverName ?? tun.serverName)
            tunnelUser = "sing-box"
        }

        var config = ServerConfig(
            id: existing?.id ?? UUID(),
            name: resolvedName,
            url: "http://frog.internal",
            username: tunnelUser,
            tunnelURI: extracted.uri
        )
        let client = ServerClient(config: config)
        do {
            try await finishConnect(existing: existing, config: &config, client: client, authEnabled: false, fallbackHost: resolvedName.isEmpty ? "frog" : resolvedName)
            syncTunnels()
        } catch {
            client.close()
            syncTunnels()
            throw error
        }
    }

    private func syncTunnels() {
        let frogBoxURIs = servers.compactMap(\.config.tunnelURI).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("froge2ee://")
        }
        FrogBoxManager.shared.sync(keeping: Set(frogBoxURIs))
    }

    private func finishConnect(existing: ServerEntry?, config: inout ServerConfig, client: ServerClient, authEnabled: Bool, fallbackHost: String?) async throws {
        var groups: [DeviceGroup]
        do {
            groups = try await client.get("/api/devices")
        } catch let e as APIError where e.status == 404 {
            let bots: [BotProfile] = try await client.get("/api/bots")
            groups = [DeviceGroup(id: "local", name: fallbackHost ?? "本机", online: true, bots: bots)]
        }
        if config.name.isEmpty {
            config.name = groups.first?.name ?? fallbackHost ?? "frog"
        }
        client.update(config: config)

        if let s = existing {
            stopSessions(of: s)
            for ref in sessions.keys where ref.server == s.id { sessions[ref] = nil }
            s.client.close()
            s.config = config
            s.client = client
            s.authEnabled = authEnabled
            s.devices = groups
            s.status = .online
            persist()
            syncSessions(s)
            startPolling(s)
            relay.apply()
        } else {
            let s = ServerEntry(config: config)
            s.client = client
            s.authEnabled = authEnabled
            s.devices = groups
            s.status = .online
            servers.append(s)
            persist()
            wire(s)
            syncSessions(s)
            relay.apply()
            if let g = groups.first, let b = g.bots.first {
                selection = BotRef(server: s.id, device: g.id, bot: b.id)
            }
        }
    }

    func remove(_ s: ServerEntry) {
        relay.forget(s)
        s.pollTask?.cancel()
        stopSessions(of: s)
        for ref in sessions.keys where ref.server == s.id {
            sessions[ref] = nil
            unread[ref] = nil
        }
        workspaces[s.id] = nil
        LocalCacheStore.shared.clearServer(s.id)
        let client = s.client
        Task {
            if !s.config.isTunneled {
                _ = try? await client.post("/api/auth/logout")
            }
            client.close()
        }
        client.forgetSession()
        servers.removeAll { $0.id == s.id }
        syncTunnels()
        persist()
        if selection?.server == s.id {
            selection = nil
            selectFirst()
        }
    }

    /// 改密码：服务器会让所有旧会话失效，这里用新密码立刻重新登录。
    func changePassword(_ s: ServerEntry, old: String, new: String) async throws {
        try await s.client.post("/api/auth/password", body: ["old_password": old, "new_password": new])
        try await s.client.login(username: s.config.username, password: new)
        s.status = .connecting
        for (ref, session) in sessions where ref.server == s.id { session.stop(); session.start() }
        await refresh(s)
    }

    func logout(_ s: ServerEntry) async {
        _ = try? await s.client.post("/api/auth/logout")
        s.client.forgetSession()
        stopSessions(of: s)
        s.markNeedsLogin()
        relay.apply()
    }

    func checkUpdate(_ s: ServerEntry, channel: String? = nil) async throws -> UpdateStatus {
        var q: [URLQueryItem] = []
        if let channel, !channel.isEmpty {
            q.append(URLQueryItem(name: "channel", value: channel))
        }
        return try await s.client.get("/api/update", query: q)
    }

    func applyUpdate(_ s: ServerEntry, channel: String, version: String = "", password: String = "") async throws -> JSON {
        try await s.client.post("/api/update/apply", body: [
            "channel": channel,
            "version": version,
            "password": password,
        ])
    }

    func rename(_ s: ServerEntry, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        s.config.name = n
        s.client.update(config: s.config)
        persist()
        syncSessions(s)
        relay.apply()
    }

    func move(from: IndexSet, to: Int) {
        servers.move(fromOffsets: from, toOffset: to)
        persist()
    }

    // MARK: Bot

    func saveBot(server s: ServerEntry, device: String, existing: BotProfile?, name: String, instructions: String) async throws {
        let body: [String: Any] = ["name": name, "instructions": instructions]
        if let existing {
            try await s.client.post("/api/bots/\(existing.id)", body: body, method: "PATCH")
        } else {
            let path = device == "local" ? "/api/bots" : "/api/devices/\(device)/bots"
            let out = try await s.client.post(path, body: body)
            let id = out["id"].str
            if !id.isEmpty { selection = BotRef(server: s.id, device: device, bot: id) }
        }
        await refresh(s)
    }

    func deleteBot(_ ref: BotRef, purge: Bool) async throws {
        guard let s = server(ref.server) else { return }
        try await s.client.post("/api/bots/\(ref.bot)", method: "DELETE", query: purge ? [URLQueryItem(name: "purge", value: "1")] : [])
        sessions[ref]?.stop()
        sessions[ref] = nil
        if selection == ref { selection = nil }
        await refresh(s)
        if selection == nil { selectFirst() }
    }

    // MARK: 提醒

    private func handleNews(_ session: BotSession, _ text: String, _ kind: NewsKind) {
        let visible = UIApplication.shared.applicationState == .active && chatOnScreen
            && selection == session.ref && route == .chat
        if visible { return }
        unread[session.ref, default: 0] += 1
        let wanted: Bool
        switch kind {
        case .reply: wanted = Prefs.bool(Prefs.notifyReply)
        case .task: wanted = Prefs.bool(Prefs.notifyTask)
        case .approval: wanted = Prefs.bool(Prefs.notifyApproval)
        }
        guard wanted else { return }
        let title = session.ref.device == "local" && servers.count == 1
            ? session.profile.name
            : "\(session.profile.name) · \(session.deviceName)"
        Notifier.post(title: title, body: text, ref: session.ref)
    }

    // MARK: 前后台

    @ObservationIgnored private var backgroundAt: Date?

    /// 退到后台：刷盘持久化所有缓存快照与草稿；互联暂停；事件流交给系统挂起
    func enterBackground() {
        backgroundAt = Date()
        for sess in sessions.values { sess.persistSnapshot() }
        for ws in workspaces.values { ws.persistSnapshot() }
        LocalCacheStore.shared.flushAll()
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "relay-pause") {
            UIApplication.shared.endBackgroundTask(bg)
        }
        relay.paused = true
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            UIApplication.shared.endBackgroundTask(bg)
        }
    }

    /// 回到前台：刷新服务器列表；离开超过 20 秒的话，挂起期间的连接多半已经断了，全部重连（带 after= 续传，不会丢消息）
    func becameActive() {
        let away = backgroundAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundAt = nil
        relay.paused = false
        if away > 20 {
            for session in sessions.values where session.server.isOnline {
                session.stop()
                session.start()
            }
        }
        for s in servers { Task { await refresh(s) } }
        updateBadge()
    }

    func updateBadge() {
        let n = Prefs.bool(Prefs.appBadge) ? totalUnread : 0
        UNUserNotificationCenter.current().setBadgeCount(n) { _ in }
    }

    func clearUnreadForSelection() {
        if let selection { unread[selection] = nil }
    }

    func open(_ ref: BotRef) {
        selection = ref
        route = .chat
        pendingOpen = ref
    }
}
