import AppKit
import SwiftUI

// MARK: - 列表筛选枚举

enum MacBotListFilter: String, CaseIterable, Hashable {
    case all = "全部对话"
    case unread = "仅看未读"
    case active = "运行中"
}

enum MacCodingStatusFilter: String, CaseIterable, Hashable {
    case all = "全部对话"
    case running = "运行中"
    case waiting = "待确认"
}

// MARK: - 顶部 Bot / Coding 模式切换器（对齐截图中的深灰圆角内嵌胶囊样式）

@MainActor
struct WorkspaceModeSwitcher: View {
    @Environment(AppModel.self) private var model
    @Namespace private var pillNS

    var body: some View {
        HStack(spacing: 2) {
            segment(
                mode: .bot,
                symbol: "bubble.left.and.bubble.right",
                iconSize: 13,
                help: "Bot 对话模式（⌘1）"
            )
            segment(
                mode: .coding,
                symbol: "chevron.left.forwardslash.chevron.right",
                iconSize: 12,
                help: "Coding 工作台（⌘2）"
            )
        }
        .padding(2.5)
        .background(Theme.segmentTrack, in: RoundedRectangle(cornerRadius: 10.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 0.5)
        )
    }

    private func segment(mode: WorkspaceMode, symbol: String, iconSize: CGFloat, help: String) -> some View {
        let active = model.workspaceMode == mode
        return Button {
            guard model.workspaceMode != mode else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                model.workspaceMode = mode
            }
        } label: {
            ZStack {
                if active {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.segmentActive)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.segmentActiveBorder, lineWidth: 0.75)
                        )
                        .shadow(color: Theme.shadow.opacity(0.35), radius: 1.5, y: 0.5)
                        .matchedGeometryEffect(id: "mode-pill", in: pillNS)
                }
                Image(systemName: symbol)
                    .font(.system(size: iconSize, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Theme.fg : Theme.fg3)
            }
            .frame(width: 38, height: 26)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - 顶部通用导航控件（侧栏折叠 + 前进后退，对齐截图红绿灯右侧）

@MainActor
struct TitlebarNavControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.leftSidebarVisible.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13.5, weight: .regular))
            }
            .buttonStyle(TitlebarIconButtonStyle(active: model.leftSidebarVisible))
            .help(model.leftSidebarVisible ? "隐藏左侧栏（⌘⌥S）" : "显示左侧栏（⌘⌥S）")

            Button {
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(TitlebarIconButtonStyle(active: false))
            .disabled(!model.canGoBack)
            .help("后退（⌘[）")

            Button {
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(TitlebarIconButtonStyle(active: false))
            .disabled(!model.canGoForward)
            .help("前进（⌘]）")
        }
    }
}

struct TitlebarIconButtonStyle: ButtonStyle {
    var active: Bool = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(
                !enabled ? Theme.fg4.opacity(0.45) :
                (active || hovering || configuration.isPressed) ? Theme.fg : Theme.fg3
            )
            .frame(width: 26, height: 26)
            .background(
                (configuration.isPressed ? Theme.s3 : (hovering ? Theme.hover : .clear)),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovering = $0 }
    }
}

// MARK: - 左侧栏主视图（iOS 风格 Bot 列表 + 截图样式顶部模式切换 + Coding 三级树）

@MainActor
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    @AppStorage("mac.home.pinnedBots") private var pinnedKeysRaw = ""
    @AppStorage("mac.home.groupedByPinned") private var groupedByPinned = true

    @State private var searchText = ""
    @State private var botFilter: MacBotListFilter = .all
    @State private var codingStatusFilter: MacCodingStatusFilter = .all
    @State private var pinnedExpanded = true
    @State private var recentExpanded = true
    @State private var showFilterPopover = false

    private var pinnedKeys: Set<String> {
        Set(pinnedKeysRaw.split(separator: "\n").map(String.init))
    }

    private func togglePin(_ key: String) {
        var set = pinnedKeys
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        pinnedKeysRaw = set.sorted().joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            searchAndActionsStrip

            if model.workspaceMode == .coding {
                CodingSidebarBody(
                    searchText: searchText,
                    statusFilter: codingStatusFilter
                )
            } else {
                botListContent
            }

            footer
        }
        .background(Theme.sidebarCanvas)
    }

    // MARK: 1. 顶部标题栏（红绿灯留空 + 侧栏折叠 + 前进后退 + 截图同款 Bot/Coding 胶囊切换器）

    private var titleBar: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                // 为 macOS 26/27 原生红黄绿窗口按钮（zoomMaxX ≈ 72pt）预留同心间距
                Spacer().frame(width: 74)

                TitlebarNavControls()

                Spacer(minLength: 6)

                WorkspaceModeSwitcher()
            }
            .padding(.trailing, 10)
        }
        .frame(height: Theme.topBarHeight)
    }

    // MARK: 2. 顶部极简搜索 + 筛选 + 新建条（主机切换已移至侧栏底部）

    private var searchAndActionsStrip: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.fg4)

                    TextField(
                        "",
                        text: $searchText,
                        prompt: Text(model.workspaceMode == .coding ? "搜索项目、Agent 或对话" : "搜索")
                            .foregroundStyle(Theme.fg4)
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.fg)

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 0.5)
                )

                filterAndQuotaButton
                quickAddButton
            }

            if let msg = model.localScanMessage {
                HStack(spacing: 5) {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(2)
                    Spacer(minLength: 2)
                    Button { model.localScanMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private var hostSwitcher: some View {
        Menu {
            if !model.servers.isEmpty {
                Section("切换机器 / 服务") {
                    ForEach(model.servers) { s in
                        Button {
                            model.selectServer(s)
                        } label: {
                            let labelText = hostMenuTitle(for: s)
                            if model.activeServer?.id == s.id {
                                Label(labelText, systemImage: "checkmark")
                            } else {
                                Text(labelText)
                            }
                        }
                    }
                }
                Divider()
            }
            Button {
                Task { await model.discoverLocalHost(manual: true) }
            } label: {
                Label("扫描本机 Frog Bot", systemImage: "desktopcomputer.and.arrow.down")
            }
            Button {
                model.sheet = .addServer
            } label: {
                Label("添加主机 / 粘贴连接码…", systemImage: "plus")
            }
            if let s = model.activeServer {
                Divider()
                Button {
                    Task {
                        await model.refresh(s)
                        await model.workspace(for: s).refreshAll()
                    }
                } label: {
                    Label("刷新当前主机", systemImage: "arrow.clockwise")
                }
                if s.authEnabled {
                    Button {
                        model.sheet = .login(s.id)
                    } label: {
                        Label("重新登录…", systemImage: "key")
                    }
                }
                Button {
                    model.sheet = .cliAuth(s.id)
                } label: {
                    Label("官方 CLI 账号登录…", systemImage: "terminal")
                }
                .disabled(!s.isOnline)
                Button {
                    model.sheet = .proxyGateway(s.id)
                } label: {
                    Label("前置 Bot 账号反代网关…", systemImage: "arrow.triangle.branch")
                }
                .disabled(!s.isOnline)
                Button {
                    model.settingsServer = s.id
                    openSettings()
                } label: {
                    Label("当前主机设置…", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(activeHostDotColor)
                    .frame(width: 7, height: 7)
                Text(model.activeServer?.name ?? "未连接主机")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if model.scanningLocal {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Theme.segmentTrack.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(activeHostTooltip)
    }

    private var hasActiveFilter: Bool {
        if model.workspaceMode == .coding {
            let agentFiltered: Bool = {
                guard let s = model.activeServer else { return false }
                let f = model.agyStore(for: s).effectiveAgentFilter
                return !f.isEmpty && f != AgyStore.allAgentsID
            }()
            return codingStatusFilter != .all || agentFiltered
        }
        return botFilter != .all
    }

    private var filterAndQuotaButton: some View {
        Button {
            showFilterPopover.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .medium))
                if hasActiveFilter {
                    Circle()
                        .fill(Theme.unreadBadge)
                        .frame(width: 6, height: 6)
                        .offset(x: 2, y: -1)
                }
            }
        }
        .buttonStyle(IconButtonStyle(size: 24))
        .help("筛选与剩余额度")
        .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
            SidebarOptionsPopover(
                mode: model.workspaceMode,
                server: model.activeServer,
                workspace: model.activeServer.map { model.workspace(for: $0) },
                botFilter: $botFilter,
                groupedByPinned: $groupedByPinned,
                codingStatusFilter: $codingStatusFilter
            )
        }
    }

    private var quickAddButton: some View {
        Button {
            if model.workspaceMode == .bot {
                if let s = model.activeServer, s.isOnline {
                    model.sheet = .newBot(server: s.id, device: "local")
                } else if let s = model.servers.first(where: \.isOnline) {
                    model.sheet = .newBot(server: s.id, device: "local")
                } else {
                    model.sheet = .addServer
                }
            } else {
                guard let s = model.activeServer, s.isOnline else { return }
                let store = model.agyStore(for: s)
                Task {
                    if store.defaultTargetProject == nil {
                        model.sheet = .newProject(s.id)
                    } else if let summary = try? await store.createSession() {
                        model.selectCodingSession(server: s, summary: summary)
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.fg)
                .frame(width: 24, height: 24)
                .background(Theme.segmentTrack, in: Circle())
                .overlay(Circle().strokeBorder(Theme.line2, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(model.workspaceMode == .coding && model.activeServer?.isOnline != true)
        .help(model.workspaceMode == .bot ? "新建 Bot（⌘N）" : "新建 Coding 会话")
    }

    private func hostMenuTitle(for s: ServerEntry) -> String {
        var tags: [String] = []
        if s.config.isLocalHost && s.name != "本机" {
            tags.append("本机")
        } else if let badge = s.config.tunnelBadge {
            tags.append(badge)
        }
        switch s.status {
        case .online: tags.append("在线")
        case .connecting: tags.append("连接中")
        case .needsLogin: tags.append("需登录")
        case .offline: tags.append("离线")
        }
        return tags.isEmpty ? s.name : "\(s.name)（\(tags.joined(separator: " · "))）"
    }

    private var activeHostDotColor: Color {
        guard let s = model.activeServer else { return Theme.fg4 }
        switch s.status {
        case .online: return Theme.statusOnline
        case .connecting: return Theme.fg4
        case .needsLogin: return Theme.warnDot
        case .offline: return Theme.danger
        }
    }

    private var activeHostTooltip: String {
        guard let s = model.activeServer else { return "点击扫描本机或添加主机" }
        switch s.status {
        case .online: return "\(s.name) · 在线"
        case .connecting: return "\(s.name) · 正在连接"
        case .needsLogin: return "\(s.name) · 需要登录"
        case .offline: return "\(s.name) · 暂时离线"
        }
    }

    // MARK: 3. Bot 模式列表（iOS 风格：可折叠置顶/最近 + 圆形头像 + 状态点 + 最后消息预览 + 时间 + 未读蓝标）

    private struct LiveBotItem: Identifiable {
        let ref: BotRef
        let profile: BotProfile
        let deviceName: String
        let isPeer: Bool
        let online: Bool
        var id: String { ref.key }
    }

    private func liveBots(for server: ServerEntry) -> [LiveBotItem] {
        var all: [LiveBotItem] = []
        for g in server.devices {
            for b in g.bots {
                let ref = BotRef(server: server.id, device: g.id, bot: b.id)
                all.append(LiveBotItem(
                    ref: ref,
                    profile: b,
                    deviceName: g.name,
                    isPeer: g.id != "local",
                    online: g.online
                ))
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { item in
            let session = model.session(item.ref)
            let unread = model.unread[item.ref] ?? 0
            let working = (session?.busy == true) || (session?.running.isEmpty == false)
            let pending = session?.pendingApprovals ?? 0

            switch botFilter {
            case .all: break
            case .unread:
                if unread == 0 { return false }
            case .active:
                if !working && pending == 0 { return false }
            }

            guard !q.isEmpty else { return true }
            if item.profile.name.lowercased().contains(q) { return true }
            if let ins = item.profile.instructions?.lowercased(), ins.contains(q) { return true }
            if let session {
                for tl in session.items.reversed().prefix(5) where tl.kind == .msg {
                    if let m = session.msgs[tl.id], m.text.lowercased().contains(q) { return true }
                }
            }
            return false
        }
    }

    @ViewBuilder
    private var botListContent: some View {
        if let server = model.activeServer {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    serverConnectionBanner(server)

                    if server.status == .connecting && server.devices.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在连接「\(server.name)」…")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 52)
                    } else {
                        let items = liveBots(for: server)
                        if items.isEmpty {
                            emptyBotState(server: server)
                        } else {
                            let pinnedSet = pinnedKeys
                            let pinned = groupedByPinned ? items.filter { pinnedSet.contains($0.id) } : []
                            let recent = groupedByPinned ? items.filter { !pinnedSet.contains($0.id) } : items

                            if !pinned.isEmpty {
                                MacCollapsibleSectionHeader(title: "置顶", expanded: $pinnedExpanded)
                                if pinnedExpanded {
                                    ForEach(pinned) { item in
                                        botRowButton(server: server, item: item)
                                    }
                                }
                            }

                            if groupedByPinned || botFilter != .all {
                                MacCollapsibleSectionHeader(
                                    title: botFilter == .all ? "最近" : botFilter.rawValue,
                                    expanded: $recentExpanded
                                )
                                .padding(.top, pinned.isEmpty ? 0 : 8)
                            }

                            if (!groupedByPinned && botFilter == .all) || recentExpanded {
                                ForEach(recent) { item in
                                    botRowButton(server: server, item: item)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
        } else {
            VStack(spacing: 10) {
                Text("请先连接本机或远端主机")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)
                Button("扫描本机 Frog Bot") {
                    Task { await model.discoverLocalHost(manual: true) }
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func serverConnectionBanner(_ server: ServerEntry) -> some View {
        if server.status == .needsLogin {
            Button { model.sheet = .login(server.id) } label: {
                Label("「\(server.name)」登录已过期，点击重登", systemImage: "person.badge.key.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Theme.warnSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            .buttonStyle(.plain)
        } else if case .offline(let e) = server.status {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label("暂时连不上「\(server.name)」", systemImage: "wifi.exclamationmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.danger)
                    Spacer()
                    Button("重试") { Task { await model.refresh(server) } }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .buttonStyle(.plain)
                }
                Text(e)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
    }

    private func emptyBotState(server: ServerEntry) -> some View {
        VStack(spacing: 9) {
            Image(systemName: searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.fg4)
            Text(searchText.isEmpty && botFilter == .all ? "这台主机还没有 Bot" : "没有找到匹配的 Bot")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.fg3)
            if botFilter != .all || !searchText.isEmpty {
                Button("重置筛选") {
                    botFilter = .all
                    searchText = ""
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            } else if server.isOnline {
                Button("新建 Bot…") {
                    model.sheet = .newBot(server: server.id, device: "local")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
    }

    private func botRowButton(server: ServerEntry, item: LiveBotItem) -> some View {
        let session = model.session(item.ref)
        let unread = model.unread[item.ref] ?? 0
        let pending = session?.pendingApprovals ?? 0
        let isWorking = (session?.busy == true) || (session?.running.isEmpty == false)
        let (subText, subTone) = liveSubtitle(profile: item.profile, session: session, online: item.online)
        let timeStr: String = {
            if let t = lastMessage(session)?.created, t > 0 {
                return Fmt.chatListTime(t)
            }
            return ""
        }()
        let selected = model.route == .chat && model.selection == item.ref

        return MacBotChatRow(
            client: server.client,
            profile: item.profile,
            subtitle: subText,
            subtitleTone: subTone,
            timeText: timeStr,
            unreadCount: unread,
            isWorking: isWorking,
            pendingApprovals: pending,
            peerDeviceName: item.isPeer ? item.deviceName : nil,
            online: item.online,
            selected: selected,
            isPinned: pinnedKeys.contains(item.id)
        ) {
            model.selection = item.ref
            model.route = .chat
            model.workspaceMode = .bot
        }
        .contextMenu {
            let isPinned = pinnedKeys.contains(item.id)
            Button {
                withAnimation(.snappy(duration: 0.2)) { togglePin(item.id) }
            } label: {
                Label(isPinned ? "取消置顶" : "置顶对话", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button { model.sheet = .editBot(item.ref) } label: {
                Label("编辑 Bot…", systemImage: "slider.horizontal.3")
            }
        }
    }

    private func lastMessage(_ session: BotSession?) -> Msg? {
        guard let session else { return nil }
        for item in session.items.reversed() where item.kind == .msg {
            if let m = session.msgs[item.id] { return m }
        }
        return nil
    }

    private func liveSubtitle(profile: BotProfile, session: BotSession?, online: Bool) -> (String, BotSubtitleTone) {
        if let session, session.pendingApprovals > 0 {
            return ("\(session.pendingApprovals) 个操作等你确认", .warning)
        }
        if let session, session.busy {
            return ("正在回复…", .accent)
        }
        if let session, let lead = session.running.first {
            return ("正在执行：\(lead.title)", .normal)
        }
        if !online {
            return ("设备离线", .muted)
        }
        guard let m = lastMessage(session) else {
            if let ins = profile.instructions?.trimmingCharacters(in: .whitespacesAndNewlines), !ins.isEmpty {
                return (ins, .muted)
            }
            return (session?.ready == false ? "正在同步…" : "开始新对话…", .muted)
        }
        let cleaned = m.text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "[*`#>]", with: "", options: .regularExpression)
        let body = cleaned.isEmpty ? (m.files.isEmpty ? "…" : "[附件]") : cleaned
        return (body, .muted)
    }

    // MARK: 4. 侧栏底部栏（左：切换机器 / 服务，右：设置）

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 0.5)
            HStack(spacing: 6) {
                hostSwitcher

                Button {
                    model.settingsServer = model.activeServer?.id
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .regular))
                }
                .buttonStyle(TitlebarIconButtonStyle(active: false))
                .frame(width: 30, height: 30)
                .background(Theme.segmentTrack.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 0.5)
                )
                .help("设置（⌘,）")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }
}

// MARK: - iOS 风格可折叠分组标题

@MainActor
private struct MacCollapsibleSectionHeader: View {
    let title: String
    @Binding var expanded: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { expanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.fg4)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - iOS 风格单行 Bot 聊天项（纯圆形头像 + 状态点 + 最后消息 + 时间 + 未读蓝标）

enum BotSubtitleTone {
    case muted, normal, accent, warning
}

@MainActor
private struct MacBotChatRow: View {
    let client: ServerClient?
    let profile: BotProfile
    let subtitle: String
    let subtitleTone: BotSubtitleTone
    let timeText: String
    let unreadCount: Int
    let isWorking: Bool
    let pendingApprovals: Int
    let peerDeviceName: String?
    let online: Bool
    let selected: Bool
    let isPinned: Bool
    let onSelect: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 11) {
                ZStack(alignment: .bottomTrailing) {
                    BotAvatar(client: client, profile: profile, size: 38)
                        .opacity(online ? 1 : 0.48)

                    if pendingApprovals > 0 {
                        Circle()
                            .fill(Theme.warnDot)
                            .frame(width: 13, height: 13)
                            .overlay {
                                Image(systemName: "exclamationmark")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            .overlay(Circle().strokeBorder(Theme.sidebarCanvas, lineWidth: 1.8))
                            .offset(x: 1, y: 1)
                    } else if isWorking {
                        Circle()
                            .fill(Theme.statusOnline)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().strokeBorder(Theme.sidebarCanvas, lineWidth: 2))
                            .offset(x: 1, y: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(profile.name)
                            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)

                        if let peerDeviceName {
                            Text(peerDeviceName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg4)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.s2, in: Capsule())
                        }

                        Spacer(minLength: 4)

                        if !timeText.isEmpty {
                            Text(timeText)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.fg4)
                        }
                    }

                    HStack(alignment: .center, spacing: 6) {
                        Text(subtitle)
                            .font(.system(size: 12, weight: subtitleTone == .warning ? .medium : .regular))
                            .foregroundStyle(subtitleColor)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if unreadCount > 0 {
                            Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, unreadCount > 9 ? 5 : 0)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(Theme.unreadBadge, in: Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Theme.s3 : (hovering ? Theme.hover : Color.clear))
            )
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var subtitleColor: Color {
        switch subtitleTone {
        case .muted: return Theme.fg3
        case .normal: return Theme.fg2
        case .accent: return Theme.unreadBadge
        case .warning: return Theme.warn
        }
    }
}

// MARK: - Coding 模式侧栏（与 iOS 同步：CLI 快捷筛选 + 项目文件夹 → Agent → 对话 三级树）

@MainActor
private struct CodingSidebarBody: View {
    @Environment(AppModel.self) private var model
    let searchText: String
    let statusFilter: MacCodingStatusFilter

    var body: some View {
        if let server = model.activeServer {
            CodingServerSidebar(
                server: server,
                store: model.agyStore(for: server),
                searchText: searchText,
                statusFilter: statusFilter
            )
            .id(server.id)
        } else {
            VStack(spacing: 10) {
                Text("请先连接本机或远端主机")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)
                Button("扫描本机 Frog Bot") {
                    Task { await model.discoverLocalHost(manual: true) }
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

@MainActor
private struct CodingServerSidebar: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    @Bindable var store: AgyStore
    let searchText: String
    let statusFilter: MacCodingStatusFilter

    @State private var collapsedProjects: Set<String> = []
    @State private var collapsedAgentGroups: Set<String> = []
    @State private var branchGroupedProjects: Set<String> = []
    @State private var collapsedBranchGroups: Set<String> = []
    @State private var creatingSessionKey: String? = nil

    private struct GitBranchGroup: Identifiable {
        let id: String
        let branchName: String
        let worktreePath: String
        let isMain: Bool
        let sessions: [AgySessionSummary]
    }

    private func normalizedAgent(_ s: AgySessionSummary) -> String {
        let raw = (s.agent ?? "agy").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw.isEmpty ? "agy" : raw
    }

    private func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func sessionMatchesFilters(_ s: AgySessionSummary) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ag = normalizedAgent(s)
        let activeFilter = store.effectiveAgentFilter.lowercased()
        if activeFilter != AgyStore.allAgentsID && !activeFilter.isEmpty && ag != activeFilter {
            return false
        }
        switch statusFilter {
        case .all: break
        case .running:
            if !s.busy { return false }
        case .waiting:
            if s.pending_permissions == 0 { return false }
        }
        guard !q.isEmpty else { return true }
        return s.title.lowercased().contains(q)
            || CodingAgentMeta.displayName(ag, fallback: s.agent_name).lowercased().contains(q)
            || (s.model?.lowercased().contains(q) ?? false)
            || (s.git_branch?.lowercased().contains(q) ?? false)
            || s.cwd.lowercased().contains(q)
    }

    private func groupedAgents(for sessions: [AgySessionSummary]) -> [(agentID: String, items: [AgySessionSummary])] {
        var bucket: [String: [AgySessionSummary]] = [:]
        for s in sessions {
            bucket[normalizedAgent(s), default: []].append(s)
        }
        var result: [(String, [AgySessionSummary])] = []
        for id in CodingAgentMeta.orderedIDs {
            if let items = bucket.removeValue(forKey: id), !items.isEmpty {
                result.append((id, items))
            }
        }
        for (id, items) in bucket.sorted(by: { $0.key < $1.key }) where !items.isEmpty {
            result.append((id, items))
        }
        return result
    }

    private func gitBranchGroups(for sessions: [AgySessionSummary], project: AgyProject) -> [GitBranchGroup] {
        let projRepoKey = normalizedPath(project.git_repo_root ?? project.path)
        var buckets: [String: (branch: String, wtPath: String, isMain: Bool, items: [AgySessionSummary])] = [:]
        var order: [String] = []

        for s in sessions {
            let wtPath = normalizedPath((s.git_worktree?.isEmpty == false ? s.git_worktree! : s.cwd))
            let branch = (s.git_branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key: String
            let label: String
            if !wtPath.isEmpty {
                key = wtPath
                label = branch.isEmpty ? Fmt.base(wtPath) : branch
            } else if !branch.isEmpty {
                key = "branch:\(branch)"
                label = branch
            } else {
                key = "__default__"
                label = "默认"
            }
            let isMain = (!projRepoKey.isEmpty && wtPath == projRepoKey)
                || branch == "main" || branch == "master"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (branch: label, wtPath: wtPath, isMain: isMain, items: [])
            }
            buckets[key]?.items.append(s)
        }

        let built = order.compactMap { key -> GitBranchGroup? in
            guard let b = buckets[key], !b.items.isEmpty else { return nil }
            let sorted = b.items.sorted { $0.updated_at > $1.updated_at }
            return GitBranchGroup(
                id: key,
                branchName: b.branch,
                worktreePath: b.wtPath,
                isMain: b.isMain,
                sessions: sorted
            )
        }
        return built.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            let ta = a.sessions.first?.updated_at ?? ""
            let tb = b.sessions.first?.updated_at ?? ""
            if ta != tb { return ta > tb }
            return a.branchName.localizedStandardCompare(b.branchName) == .orderedAscending
        }
    }

    private var visibleProjects: [(project: AgyProject, sessions: [AgySessionSummary])] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var matchedSessionIDs = Set<String>()
        var result: [(project: AgyProject, sessions: [AgySessionSummary])] = []

        for proj in store.projects {
            let normProjPath = normalizedPath(proj.path)
            let normProjRepo = normalizedPath(proj.git_repo_root ?? "")
            let list = store.sessions.filter { s in
                let sRepo = normalizedPath(s.git_repo_root ?? "")
                let sameProj = (!s.project_id.isEmpty && s.project_id == proj.id)
                    || (!normProjPath.isEmpty && normalizedPath(s.cwd) == normProjPath)
                    || (!normProjRepo.isEmpty && !sRepo.isEmpty && sRepo == normProjRepo)
                    || (!normProjPath.isEmpty && !sRepo.isEmpty && sRepo == normProjPath)
                guard sameProj else { return false }
                return sessionMatchesFilters(s)
            }
            for s in list { matchedSessionIDs.insert(s.id) }
            let projectMatches = q.isEmpty
                || proj.name.lowercased().contains(q)
                || proj.path.lowercased().contains(q)
                || (proj.branch?.lowercased().contains(q) ?? false)
            if list.isEmpty && (statusFilter != .all || !projectMatches) {
                continue
            }
            result.append((proj, list))
        }

        // 宿主机原生历史会话：同一 Git 仓库的多个 worktree 按 git_repo_root 自动聚合到主项目下
        var orphanBuckets: [String: [AgySessionSummary]] = [:]
        var orphanOrder: [String] = []
        for s in store.sessions where !matchedSessionIDs.contains(s.id) && sessionMatchesFilters(s) {
            let repoKey = normalizedPath(s.git_repo_root ?? "")
            let cwdKey = normalizedPath(s.cwd)
            let key = !repoKey.isEmpty ? repoKey : (cwdKey.isEmpty ? "__native__" : cwdKey)
            if orphanBuckets[key] == nil { orphanOrder.append(key) }
            orphanBuckets[key, default: []].append(s)
        }
        for key in orphanOrder {
            guard let list = orphanBuckets[key], !list.isEmpty else { continue }
            let title = key == "__native__" ? "本机历史会话" : Fmt.base(key)
            let primaryBranch: String? = {
                if let mainS = list.first(where: { normalizedPath($0.cwd) == key && !($0.git_branch ?? "").isEmpty }) {
                    return mainS.git_branch
                }
                return list.first(where: { !($0.git_branch ?? "").isEmpty })?.git_branch
            }()
            let synth = AgyProject(
                id: "cwd:\(key)",
                name: title,
                path: key == "__native__" ? "" : key,
                managed: false,
                branch: primaryBranch,
                git_repo_root: list.first(where: { !($0.git_repo_root ?? "").isEmpty })?.git_repo_root
            )
            result.append((synth, list))
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            if !server.isOnline {
                VStack(spacing: 8) {
                    Text(server.status == .needsLogin ? "主机需要重新登录" : "当前主机离线")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                    Button(server.status == .needsLogin ? "重新登录" : "重试连接") {
                        if server.status == .needsLogin {
                            model.sheet = .login(server.id)
                        } else {
                            Task { await model.refresh(server) }
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        let groups = visibleProjects
                        if store.loading && store.projects.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("加载项目与会话…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.fg3)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                        } else if groups.isEmpty {
                            VStack(spacing: 9) {
                                Image(systemName: "folder")
                                    .font(.system(size: 22, weight: .light))
                                    .foregroundStyle(Theme.fg4)
                                Text(store.projects.isEmpty ? "还没有关联项目文件夹" : "暂无匹配的 Coding 对话")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                                if store.projects.isEmpty {
                                    Button("关联项目目录…") {
                                        model.sheet = .newProject(server.id)
                                    }
                                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                                } else if store.effectiveAgentFilter != AgyStore.allAgentsID {
                                    Button("查看全部 Agent") {
                                        store.setAgentFilter(AgyStore.allAgentsID)
                                    }
                                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                        } else {
                            ForEach(groups, id: \.project.id) { group in
                                projectSection(project: group.project, sessions: group.sessions)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .task(id: server.id) {
            guard server.isOnline else { return }
            if store.selectedAgentFilter.isEmpty {
                store.setAgentFilter(AgyStore.allAgentsID)
            }
            if !store.isAllProjects {
                store.selectProject(AgyStore.allProjectsID)
            }
            await store.loadAll()
            if model.codingSelection == nil || model.codingSelection?.server != server.id,
               let first = store.filteredSessions.first ?? store.sessions.first {
                model.selectCodingSession(server: server, summary: first)
            }
        }
    }

    // MARK: 一级：项目目录

    private func projectSection(project: AgyProject, sessions: [AgySessionSummary]) -> some View {
        let isExpanded = !collapsedProjects.contains(project.id)
        let agentGroups = groupedAgents(for: sessions)
        let branchGroups = gitBranchGroups(for: sessions, project: project)
        let hasGitBranches = branchGroups.count > 1 || branchGroups.contains(where: { !$0.isMain && !$0.branchName.isEmpty })
        let groupByBranch = hasGitBranches && branchGroupedProjects.contains(project.id)
        let isSynthetic = project.id.hasPrefix("cwd:")

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        if isExpanded { collapsedProjects.insert(project.id) }
                        else { collapsedProjects.remove(project.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                            .frame(width: 10)

                        Image(systemName: isExpanded ? "folder.fill" : "folder")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg2)

                        Text(project.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)

                        if !hasGitBranches, let branch = project.branch, !branch.isEmpty {
                            Text(branch)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.s2, in: Capsule())
                        }

                        Text("\(sessions.count)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)

                        Spacer(minLength: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if hasGitBranches {
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            if groupByBranch {
                                branchGroupedProjects.remove(project.id)
                            } else {
                                branchGroupedProjects.insert(project.id)
                                collapsedProjects.remove(project.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(branchGroups.count)")
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(groupByBranch ? Theme.onAccent : Theme.fg3)
                        .padding(.horizontal, 5.5)
                        .frame(height: 19)
                        .background(groupByBranch ? Theme.accent : Theme.s2, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(groupByBranch ? "切换为所有分支合并展示" : "按 Git 分支展开二级目录")
                }

                if !isSynthetic {
                    Button {
                        createSession(projectID: project.id, agentID: nil)
                    } label: {
                        if creatingSessionKey == project.id {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(IconButtonStyle(size: 20))
                    .help("在「\(project.name)」新建对话")
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            if isExpanded {
                if sessions.isEmpty {
                    if !isSynthetic {
                        Button {
                            createSession(projectID: project.id, agentID: nil)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.bubble")
                                    .font(.system(size: 11))
                                Text("在此项目开始新对话")
                                    .font(.system(size: 11.5))
                            }
                            .foregroundStyle(Theme.fg4)
                            .padding(.leading, 22)
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                } else if groupByBranch {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(branchGroups) { bg in
                            branchGroupView(projectID: project.id, group: bg)
                        }
                    }
                    .padding(.leading, 8)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(agentGroups, id: \.agentID) { ag in
                            agentGroupView(
                                projectID: project.id,
                                isSynthetic: isSynthetic,
                                agentID: ag.agentID,
                                sessions: ag.items,
                                showBranchTag: hasGitBranches
                            )
                        }
                    }
                    .padding(.leading, 8)
                }
            }
        }
    }

    // MARK: 二级：Git 分支目录（点击项目后的 Git 图标展开）

    private func branchGroupView(projectID: String, group: GitBranchGroup) -> some View {
        let groupKey = "\(projectID)|branch:\(group.id)"
        let isExpanded = !collapsedBranchGroups.contains(groupKey)

        return VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(.snappy(duration: 0.16)) {
                    if isExpanded { collapsedBranchGroups.insert(groupKey) }
                    else { collapsedBranchGroups.remove(groupKey) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(group.isMain ? Theme.accent : Theme.fg3)
                        .frame(width: 15)
                    Text(group.branchName)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                    Text("\(group.sessions.count)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            if isExpanded {
                VStack(spacing: 1.5) {
                    ForEach(group.sessions) { sess in
                        codingSessionRow(sess, showAgentIcon: true, showBranchTag: false)
                    }
                }
                .padding(.leading, 11)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(width: 1)
                        .padding(.leading, 11)
                        .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: 二级：CLI Agent 分组

    private func agentGroupView(projectID: String, isSynthetic: Bool, agentID: String, sessions: [AgySessionSummary], showBranchTag: Bool = false) -> some View {
        let groupKey = "\(projectID)|\(agentID)"
        let isExpanded = !collapsedAgentGroups.contains(groupKey)
        let displayName = CodingAgentMeta.displayName(agentID, fallback: sessions.first?.agent_name)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.16)) {
                        if isExpanded { collapsedAgentGroups.insert(groupKey) }
                        else { collapsedAgentGroups.remove(groupKey) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        AgentIcon(id: agentID, size: 15)
                        Text(displayName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                            .lineLimit(1)
                        Text("\(sessions.count)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        Spacer(minLength: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !isSynthetic {
                    Button {
                        createSession(projectID: projectID, agentID: agentID)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .buttonStyle(IconButtonStyle(size: 18))
                    .help("用 \(displayName) 新建对话")
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            if isExpanded {
                VStack(spacing: 1.5) {
                    ForEach(sessions) { sess in
                        codingSessionRow(sess, showAgentIcon: false, showBranchTag: showBranchTag)
                    }
                }
                .padding(.leading, 11)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(width: 1)
                        .padding(.leading, 11)
                        .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: 三级：单条 Coding 会话

    private func codingSessionRow(_ s: AgySessionSummary, showAgentIcon: Bool = false, showBranchTag: Bool = false) -> some View {
        let selected = model.codingSelection?.server == server.id && model.codingSelection?.sessionID == s.id
        let isWaiting = s.pending_permissions > 0
        let timeStr = Fmt.isoListTime(s.updated_at)

        return CodingSessionRowButton(
            summary: s,
            selected: selected,
            isWaiting: isWaiting,
            timeStr: timeStr,
            showAgentIcon: showAgentIcon,
            showBranchTag: showBranchTag
        ) {
            model.selectCodingSession(server: server, summary: s)
        }
        .contextMenu {
            Button("删除会话", role: .destructive) {
                Task {
                    try? await store.deleteSession(s.id)
                    if model.codingSelection?.sessionID == s.id {
                        model.codingSelection = nil
                    }
                }
            }
        }
    }

    private func createSession(projectID: String, agentID: String?) {
        let key = agentID.map { "\(projectID)|\($0)" } ?? projectID
        creatingSessionKey = key
        Task {
            if let created = try? await store.createSession(projectID: projectID, agent: agentID ?? "") {
                model.selectCodingSession(server: server, summary: created)
            }
            creatingSessionKey = nil
        }
    }
}

@MainActor
private struct CodingSessionRowButton: View {
    let summary: AgySessionSummary
    let selected: Bool
    let isWaiting: Bool
    let timeStr: String
    var showAgentIcon: Bool = false
    var showBranchTag: Bool = false
    let action: () -> Void

    @State private var hovering = false

    private var shortBranch: String {
        let raw = (summary.git_branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if let last = raw.split(separator: "/").last, !last.isEmpty {
            return String(last)
        }
        return raw
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if summary.busy {
                    Spinner(size: 10, tint: Theme.fg)
                        .frame(width: 13, height: 13)
                } else if isWaiting {
                    Circle().fill(Theme.warnDot).frame(width: 6.5, height: 6.5)
                        .frame(width: 13, height: 13)
                } else if showAgentIcon {
                    AgentIcon(id: (summary.agent?.isEmpty == false ? summary.agent! : "agy"), size: 13)
                } else {
                    Circle()
                        .fill(selected ? Theme.fg : Theme.fg4.opacity(0.45))
                        .frame(width: 5, height: 5)
                        .frame(width: 10, height: 10)
                }

                Text(summary.title.isEmpty ? "新对话" : summary.title)
                    .font(.system(size: 12.5, weight: (selected || summary.busy || isWaiting) ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.fg : Theme.fg2)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if showBranchTag && !shortBranch.isEmpty {
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 8))
                        Text(shortBranch)
                            .font(.system(size: 9.5, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.fg4)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Theme.s2.opacity(0.85), in: Capsule())
                }

                if !timeStr.isEmpty {
                    Text(timeStr)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Theme.s3 : (hovering ? Theme.hover : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - 侧栏筛选 & 真实剩余额度弹出层（同步 iOS HomeFloatingOptionsMenu）

@MainActor
private struct SidebarOptionsPopover: View {
    let mode: WorkspaceMode
    let server: ServerEntry?
    let workspace: MacHostWorkspaceStore?
    @Binding var botFilter: MacBotListFilter
    @Binding var groupedByPinned: Bool
    @Binding var codingStatusFilter: MacCodingStatusFilter

    private var visibleUsage: [UsageSummaryItem] {
        (workspace?.usageItems ?? []).filter { !$0.isPlaceholderUnavailable }
    }

    private var visibleCodingAgents: [AgyAgentCLI] {
        guard let agy = workspace?.agy else { return [] }
        var result: [AgyAgentCLI] = []
        var seen = Set<String>()
        for agent in agy.installedAgents {
            if seen.insert(agent.id.lowercased()).inserted {
                result.append(agent)
            }
        }
        for s in agy.sessions {
            let aid = (s.agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !aid.isEmpty, seen.insert(aid).inserted else { continue }
            result.append(AgyAgentCLI(
                id: aid,
                name: CodingAgentMeta.displayName(aid, fallback: s.agent_name),
                installed: true
            ))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if mode == .coding {
                if let agy = workspace?.agy, !visibleCodingAgents.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Agent")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        popoverCheckRow(
                            title: "全部 Agent",
                            selected: agy.effectiveAgentFilter == AgyStore.allAgentsID
                        ) {
                            agy.setAgentFilter(AgyStore.allAgentsID)
                        }

                        ForEach(visibleCodingAgents) { cli in
                            popoverAgentRow(
                                agent: cli,
                                selected: agy.effectiveAgentFilter.lowercased() == cli.id.lowercased()
                            ) {
                                Task { await agy.selectAgent(cli.id) }
                            }
                        }
                    }

                    Rectangle().fill(Theme.line).frame(height: 0.5)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("会话状态")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    ForEach(MacCodingStatusFilter.allCases, id: \.self) { opt in
                        popoverCheckRow(title: opt.rawValue, selected: codingStatusFilter == opt) {
                            codingStatusFilter = opt
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("筛选对话")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    ForEach(MacBotListFilter.allCases, id: \.self) { opt in
                        popoverCheckRow(title: opt.rawValue, selected: botFilter == opt) {
                            botFilter = opt
                        }
                    }
                }

                Rectangle().fill(Theme.line).frame(height: 0.5)

                popoverCheckRow(title: "按置顶分组", selected: groupedByPinned) {
                    groupedByPinned.toggle()
                }
            }

            if let workspace {
                Rectangle().fill(Theme.line).frame(height: 0.5)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("剩余额度")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                        Button {
                            Task { await workspace.refreshUsage() }
                        } label: {
                            if workspace.loadingUsage {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Theme.fg3)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(workspace.loadingUsage)
                    }

                    if visibleUsage.isEmpty {
                        Text(workspace.loadingUsage ? "正在获取额度…" : "暂无可展示的额度数据")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg4)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(visibleUsage) { item in
                                MacQuotaRow(item: item)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 260)
        .task {
            await workspace?.refreshUsage()
        }
    }

    private func popoverCheckRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 12)
                    .opacity(selected ? 1 : 0)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(Theme.fg)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(selected ? Theme.s2 : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func popoverAgentRow(agent: AgyAgentCLI, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 12)
                    .opacity(selected ? 1 : 0)
                AgentIcon(id: agent.id, size: 15)
                Text(agent.name)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(selected ? Theme.s2 : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private struct MacQuotaRow: View {
    let item: UsageSummaryItem

    private var cliAgentID: String? {
        guard item.id.hasPrefix("cli:") else { return nil }
        let parts = item.id.split(separator: ":")
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    var body: some View {
        let windows = item.displayWindows
        HStack(spacing: 7) {
            if let aid = cliAgentID {
                AgentIcon(id: aid, size: 15)
            } else {
                Image(systemName: item.kind == "channel" ? "key.horizontal" : "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 15, height: 15)
            }
            Text(item.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !windows.isEmpty {
                HStack(spacing: 7) {
                    ForEach(windows.prefix(2)) { win in
                        MacQuotaRing(window: win)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    Circle().fill(item.healthy ? Theme.statusOnline : Theme.warnDot).frame(width: 5.5, height: 5.5)
                    Text(item.used_text.isEmpty ? (item.healthy ? "已就绪" : "冷却中") : item.used_text)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fg3)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

@MainActor
private struct MacQuotaRing: View {
    let window: UsageQuotaWindow

    private var pct: Double { min(100, max(0, window.remaining_pct)) }
    private var ringColor: Color {
        if pct < 15 { return Theme.danger }
        if pct <= 30 { return Theme.warnDot }
        return Theme.statusOnline
    }

    var body: some View {
        HStack(spacing: 3.5) {
            ZStack {
                Circle().stroke(Theme.line2, lineWidth: 2)
                Circle()
                    .trim(from: 0, to: CGFloat(pct / 100.0))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 13, height: 13)
            Text("\(Int(round(pct)))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.fg)
            if !window.label.isEmpty {
                Text(window.label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.fg4)
            }
        }
    }
}

// MARK: - 侧栏底部按钮行

@MainActor
private struct FooterRow: View {
    let title: String
    let symbol: String
    var shortcut: String? = nil
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 16)
                Text(title).font(.system(size: 12.5)).foregroundStyle(Theme.fg)
                Spacer(minLength: 4)
                if let shortcut { Text(shortcut).font(.system(size: 10.5)).foregroundStyle(Theme.fg4) }
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(
                (selected ? Theme.s3 : (hovering ? Theme.hover : .clear)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
