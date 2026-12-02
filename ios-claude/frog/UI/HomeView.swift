import SwiftUI

/// 顶部主导航栏选项卡（顺序固定：Bot / Coding / 日程 / 项目）
enum HomeTab: String, CaseIterable, Hashable, Identifiable {
    case bot
    case coding
    case schedule
    case projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bot: return "Bot"
        case .coding: return "Coding"
        case .schedule: return "日程"
        case .projects: return "项目"
        }
    }

    func icon(selected: Bool) -> String {
        switch self {
        case .bot: return selected ? "message.fill" : "message"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .schedule: return "calendar"
        case .projects: return selected ? "folder.fill" : "folder"
        }
    }
}

/// 底部选项菜单的对话筛选条件
enum BotListFilter: String, CaseIterable, Hashable {
    case all = "全部对话"
    case unread = "仅看未读"
    case active = "运行中"
}

/// 首页：顶部设置圆钮 + 展开式胶囊导航菜单（Bot / Coding / 日程 / 项目），
/// 四个主标签全部直连真实后端接口。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [Nav]

    @AppStorage("home.tab") private var activeTab: HomeTab = .bot
    @AppStorage("home.server") private var selectedServerID = ""
    @AppStorage("home.grouped") private var groupedByPinned = true
    @AppStorage("home.pinnedBots") private var pinnedKeysRaw = ""
    @AppStorage(Prefs.developerMode) private var developerMode = false
    @AppStorage(Prefs.sshEnabled) private var sshEnabled = false

    @State private var searchText = ""
    @State private var filter: BotListFilter = .all
    @State private var codingAgentFilter: String? = nil
    @State private var codingStatusFilter: CodingStatusFilter = .all
    @State private var projectFilter: ProjectListFilter = .all
    @State private var scheduleSourceFilter: ScheduleSourceFilter = .all
    @State private var scheduleDisplayMode: ScheduleDisplayMode = .agenda
    @State private var scheduleSelectedDate = Date()
    @State private var scheduleSearchText = ""
    @State private var showingScheduleSearch = false
    @State private var editingOccurrence: ScheduleOccurrence? = nil
    @State private var showingNewSchedule = false
    @State private var newScheduleDate = Date()

    @State private var pinnedExpanded = true
    @State private var recentExpanded = true

    @State private var showingNewCodingSession = false
    @State private var newCodingProjectID: String? = nil
    @State private var newCodingAgentID: String? = nil
    @State private var showingNewProjectAlert = false
    @State private var newProjectName = ""
    @State private var newProjectPath = ""
    @State private var homeError: String?
    @FocusState private var searchFocused: Bool

    private var activeServer: ServerEntry? {
        model.servers.first { $0.id.uuidString == selectedServerID } ?? model.primaryServer
    }

    private var pinnedKeys: Set<String> {
        Set(pinnedKeysRaw.split(separator: "\n").map(String.init))
    }

    private func togglePin(_ key: String) {
        var set = pinnedKeys
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        pinnedKeysRaw = set.sorted().joined(separator: "\n")
    }

    var body: some View {
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topNavigationBar

                if let server = activeServer {
                    let workspace = model.workspace(for: server)
                    Group {
                        switch activeTab {
                        case .bot:
                            botChatListContent(server: server)
                        case .coding:
                            CodingTabFeed(
                                server: server,
                                workspace: workspace,
                                searchText: searchText,
                                agentFilter: codingAgentFilter,
                                statusFilter: codingStatusFilter,
                                path: $path
                            ) { projectID, agentID in
                                newCodingProjectID = projectID
                                newCodingAgentID = agentID
                                showingNewCodingSession = true
                            }
                        case .schedule:
                            ScheduleTabView(
                                server: server,
                                workspace: workspace,
                                sourceFilter: $scheduleSourceFilter,
                                displayMode: $scheduleDisplayMode,
                                selectedDate: $scheduleSelectedDate,
                                searchText: $scheduleSearchText,
                                showingSearch: $showingScheduleSearch,
                                onEditOccurrence: { occ in
                                    editingOccurrence = occ
                                },
                                onCreateForDate: { date in
                                    newScheduleDate = date
                                    showingNewSchedule = true
                                }
                            )
                        case .projects:
                            ProjectsTabFeed(
                                server: server,
                                workspace: workspace,
                                searchText: searchText,
                                filter: projectFilter,
                                path: $path,
                                onRequestAddProject: {
                                    showingNewProjectAlert = true
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    FirstRunView()
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if activeServer != nil {
                if activeTab == .schedule {
                    ScheduleBottomBar(
                        sourceFilter: $scheduleSourceFilter,
                        displayMode: $scheduleDisplayMode
                    ) {
                        newScheduleDate = scheduleSelectedDate
                        showingNewSchedule = true
                    }
                } else {
                    bottomFloatingBar
                }
            }
        }
        .onAppear {
            if DebugFlags.scheduleGrid {
                DebugFlags.scheduleGrid = false
                scheduleDisplayMode = .grid
            }
        }
        .task(id: activeServer?.id) {
            guard let server = activeServer else { return }
            let ws = model.workspace(for: server)
            await ws.refreshUsage()
        }
        .alert("操作失败", isPresented: Binding(get: { homeError != nil }, set: { if !$0 { homeError = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(homeError ?? "")
        }
        .alert("关联项目文件夹", isPresented: $showingNewProjectAlert) {
            TextField("项目名称（如 my-app）", text: $newProjectName)
            TextField("宿主机路径（留空自动托管）", text: $newProjectPath)
            Button("取消", role: .cancel) {
                newProjectName = ""
                newProjectPath = ""
            }
            Button("添加") {
                createRealProject()
            }
        }
        .sheet(isPresented: $showingNewCodingSession) {
            if let server = activeServer {
                NewCodingSessionSheet(
                    workspace: model.workspace(for: server),
                    initialProjectID: newCodingProjectID,
                    initialAgentID: newCodingAgentID
                ) { created in
                    path.append(.agyChat(server: server.id, sessionID: created.id, projectID: created.project_id, title: created.title))
                }
            }
        }
        .sheet(isPresented: $showingNewSchedule) {
            if let server = activeServer {
                ScheduleEditorSheet(
                    workspace: model.workspace(for: server),
                    existing: nil,
                    defaultDate: newScheduleDate
                )
            }
        }
        .sheet(item: $editingOccurrence) { occ in
            if let server = activeServer {
                ScheduleEditorSheet(
                    workspace: model.workspace(for: server),
                    existing: occ
                )
            }
        }
    }

    private func createRealProject() {
        guard let server = activeServer else { return }
        let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let pathText = newProjectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        newProjectName = ""
        newProjectPath = ""
        guard !name.isEmpty || !pathText.isEmpty else { return }
        let ws = model.workspace(for: server)
        Task {
            do {
                _ = try await ws.agy.createProject(name: name, path: pathText)
                Haptics.success()
            } catch {
                homeError = error.localizedDescription
            }
        }
    }

    // MARK: - 顶部菜单栏（左上设置 + Bot / Coding / 日程 / 项目）

    private var topNavigationBar: some View {
        HStack(spacing: 8) {
            settingsButton

            ForEach(HomeTab.allCases) { tab in
                let isSelected = (activeTab == tab)
                Button {
                    guard activeTab != tab else { return }
                    Haptics.tap()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon(selected: isSelected))
                            .font(.system(size: tab == .coding ? 14.5 : 16, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Theme.fg : Theme.fg2)

                        if isSelected {
                            Text(tab.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                        }
                    }
                    .frame(maxWidth: isSelected ? .infinity : nil)
                    .frame(width: isSelected ? nil : 44, height: 44)
                    .padding(.horizontal, isSelected ? 14 : 0)
                    .glassControl(shape: isSelected ? .capsule : .circle, elevated: isSelected)
                    .contentShape(Capsule())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var settingsButton: some View {
        Button {
            Haptics.tap()
            path.append(.settings)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 16.5, weight: .medium))
                .foregroundStyle(Theme.fg)
                .frame(width: 44, height: 44)
                .glassControl(shape: .circle, elevated: false)
        }
        .buttonStyle(GlassPressStyle())
        .contextMenu {
            Button { path.append(.settings) } label: {
                Label("打开设置", systemImage: "gearshape")
            }
            if developerMode && sshEnabled {
                Button { path.append(.sshHosts) } label: {
                    Label("SSH 终端", systemImage: "terminal")
                }
            }
            Button { model.sheet = .addServer } label: {
                Label("连接新主机", systemImage: "qrcode.viewfinder")
            }
        }
        .accessibilityLabel("设置")
    }

    // MARK: - Bot 聊天列表（纯真实后端）

    private func botChatListContent(server: ServerEntry) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                serverConnectionBanner(server)
                liveBotSections(server: server)
            }
            .padding(.top, 4)
            .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await model.refresh(server)
            await model.workspace(for: server).refreshUsage()
        }
    }

    @ViewBuilder
    private func serverConnectionBanner(_ server: ServerEntry) -> some View {
        if server.status == .needsLogin {
            Button { model.sheet = .login(server.id) } label: {
                Label("「\(server.name)」授权已失效，点击重新登录", systemImage: "person.badge.key.fill")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.warnSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .buttonStyle(.plain)
        } else if case .offline(let why) = server.status {
            VStack(alignment: .leading, spacing: 3) {
                Label("暂时连不上「\(server.name)」", systemImage: "wifi.exclamationmark")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text(why)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        } else if server.status == .connecting && server.devices.isEmpty {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在连接「\(server.name)」…")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.fg3)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 70)
        }
    }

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

            switch filter {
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
    private func liveBotSections(server: ServerEntry) -> some View {
        let items = liveBots(for: server)
        if items.isEmpty {
            if server.status != .connecting {
                emptyListState
            }
        } else {
            let pinnedSet = pinnedKeys
            let pinned = groupedByPinned ? items.filter { pinnedSet.contains($0.id) } : []
            let recent = groupedByPinned ? items.filter { !pinnedSet.contains($0.id) } : items

            if !pinned.isEmpty {
                CollapsibleSectionHeader(title: "置顶", expanded: $pinnedExpanded, showMore: false)
                if pinnedExpanded {
                    ForEach(pinned) { item in
                        liveBotRowButton(server: server, item: item)
                    }
                }
            }

            if groupedByPinned || filter != .all {
                CollapsibleSectionHeader(
                    title: filter == .all ? "最近" : filter.rawValue,
                    expanded: $recentExpanded,
                    showMore: true,
                    moreMenu: {
                        if server.isOnline {
                            Button { model.sheet = .newBot(server: server.id, device: "local") } label: {
                                Label("新建 Bot", systemImage: "plus.bubble")
                            }
                        }
                        Button { path.append(.server(server.id)) } label: {
                            Label("主机设置", systemImage: "server.rack")
                        }
                    }
                )
                .padding(.top, pinned.isEmpty ? 0 : 12)
            }

            if (!groupedByPinned && filter == .all) || recentExpanded {
                ForEach(recent) { item in
                    liveBotRowButton(server: server, item: item)
                }
            }
        }
    }

    private func liveBotRowButton(server: ServerEntry, item: LiveBotItem) -> some View {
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

        return Button {
            Haptics.tap()
            path.append(.chat(item.ref))
        } label: {
            BotChatRowView(
                client: server.client,
                profile: item.profile,
                subtitle: subText,
                subtitleTone: subTone,
                timeText: timeStr,
                unreadCount: unread,
                isWorking: isWorking,
                pendingApprovals: pending,
                peerDeviceName: item.isPeer ? item.deviceName : nil,
                online: item.online
            )
        }
        .buttonStyle(BotRowPressStyle())
        .contextMenu {
            let isPinned = pinnedKeys.contains(item.id)
            Button {
                withAnimation(.snappy(duration: 0.22)) { togglePin(item.id) }
            } label: {
                Label(isPinned ? "取消置顶" : "置顶对话", systemImage: isPinned ? "pin.slash" : "pin")
            }
            Button { path.append(.bot(item.ref)) } label: { Label("Bot 设置", systemImage: "slider.horizontal.3") }
            Button { path.append(.scheduler(item.ref)) } label: { Label("自动调度器", systemImage: "calendar.badge.clock") }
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

    private var emptyListState: some View {
        VStack(spacing: 10) {
            Image(systemName: searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.fg4)
            Text(searchText.isEmpty ? "没有符合条件的 Bot 对话" : "没有找到匹配的 Bot")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.fg3)
            if filter != .all || !searchText.isEmpty {
                Button("重置筛选") {
                    withAnimation(.snappy(duration: 0.2)) {
                        filter = .all
                        searchText = ""
                    }
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.fg)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
    }

    // MARK: - 底部悬浮栏（选项菜单含真实用量与余额 + 搜索胶囊 + 黑白灰高对比新建圆钮）

    private var bottomFloatingBar: some View {
        HStack(spacing: 10) {
            optionsMenuButton
            searchCapsule
            addButton
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Theme.homeCanvas.opacity(0), location: 0),
                    .init(color: Theme.homeCanvas.opacity(0.88), location: 0.42),
                    .init(color: Theme.homeCanvas, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private var optionsMenuButton: some View {
        let hasActiveFilter: Bool = {
            switch activeTab {
            case .coding: return codingAgentFilter != nil || codingStatusFilter != .all
            case .projects: return projectFilter != .all
            default: return filter != .all
            }
        }()
        let workspace = activeServer.map { model.workspace(for: $0) }
        let agentList: [AgyAgentCLI] = workspace?.agy.status?.agents ?? CodingAgentMeta.orderedIDs.map {
            AgyAgentCLI(id: $0, name: CodingAgentMeta.displayName($0), installed: true)
        }
        let usageItems = workspace?.usageItems ?? []

        return Menu {
            if activeTab == .projects {
                Section("筛选项目") {
                    ForEach(ProjectListFilter.allCases, id: \.self) { pf in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { projectFilter = pf }
                        } label: {
                            if projectFilter == pf { Label(pf.rawValue, systemImage: "checkmark") }
                            else { Text(pf.rawValue) }
                        }
                    }
                }
            } else if activeTab == .coding {
                Section("按 CLI Agent 筛选") {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) { codingAgentFilter = nil }
                    } label: {
                        if codingAgentFilter == nil { Label("全部 Agent", systemImage: "checkmark") }
                        else { Text("全部 Agent") }
                    }
                    ForEach(agentList) { agent in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { codingAgentFilter = agent.id }
                        } label: {
                            if codingAgentFilter == agent.id { Label(agent.name, systemImage: "checkmark") }
                            else { Text(agent.name) }
                        }
                    }
                }

                Section("状态筛选") {
                    ForEach(CodingStatusFilter.allCases, id: \.self) { st in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { codingStatusFilter = st }
                        } label: {
                            if codingStatusFilter == st { Label(st.rawValue, systemImage: "checkmark") }
                            else { Text(st.rawValue) }
                        }
                    }
                }
            } else {
                Section("筛选对话") {
                    ForEach(BotListFilter.allCases, id: \.self) { option in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { filter = option }
                        } label: {
                            if filter == option { Label(option.rawValue, systemImage: "checkmark") }
                            else { Text(option.rawValue) }
                        }
                    }
                }

                Section("列表显示") {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.22)) { groupedByPinned.toggle() }
                    } label: {
                        if groupedByPinned { Label("按置顶分组", systemImage: "checkmark") }
                        else { Text("按置顶分组") }
                    }
                }
            }

            Section("用量与余额") {
                if usageItems.isEmpty {
                    Button {
                        if let ws = workspace { Task { await ws.refreshUsage() } }
                    } label: {
                        Label("刷新订阅与额度", systemImage: "arrow.clockwise")
                    }
                } else {
                    ForEach(usageItems.prefix(6)) { item in
                        Button {
                            if let ws = workspace { Task { await ws.refreshUsage() } }
                        } label: {
                            let icon = item.kind == "channel" ? "creditcard" : "gauge.with.dots.needle.67percent"
                            Label("\(item.name) · \(item.used_text)", systemImage: icon)
                        }
                    }
                }
            }

            if model.servers.count > 1 {
                Section("切换主机") {
                    ForEach(model.servers) { srv in
                        Button {
                            Haptics.tap()
                            selectedServerID = srv.id.uuidString
                        } label: {
                            if srv.id == activeServer?.id { Label(srv.name, systemImage: "checkmark") }
                            else { Text(srv.name) }
                        }
                    }
                }
            }

            if developerMode && sshEnabled {
                Section("开发者") {
                    Button {
                        Haptics.tap()
                        path.append(.sshHosts)
                    } label: {
                        Label("SSH 终端", systemImage: "terminal")
                    }
                }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 48, height: 48)
                    .glassControl(shape: .circle, elevated: false)

                if hasActiveFilter {
                    Circle()
                        .fill(Theme.unreadBadge)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 1.5))
                        .offset(x: -2, y: 2)
                }
            }
        }
        .accessibilityLabel("选项菜单")
    }

    private var searchCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.fg3)

            TextField(
                "",
                text: $searchText,
                prompt: Text(
                    activeTab == .coding
                        ? "搜索项目、Agent 或对话"
                        : activeTab == .projects ? "搜索项目名称或路径" : "搜索"
                ).foregroundStyle(Theme.fg3)
            )
            .font(.system(size: 16))
            .foregroundStyle(Theme.fg)
            .focused($searchFocused)
            .submitLabel(.search)

            if !searchText.isEmpty {
                Button {
                    Haptics.tap()
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.fg4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .glassControl(shape: .capsule, elevated: false)
    }

    private var addButton: some View {
        Menu {
            if activeTab == .projects {
                Button {
                    Haptics.tap()
                    showingNewProjectAlert = true
                } label: { Label("关联项目文件夹", systemImage: "folder.badge.plus") }
            } else if activeTab == .coding {
                Button {
                    Haptics.tap()
                    newCodingProjectID = nil
                    newCodingAgentID = nil
                    showingNewCodingSession = true
                } label: { Label("新建 Coding 对话", systemImage: "plus.message") }

                Button {
                    Haptics.tap()
                    showingNewProjectAlert = true
                } label: { Label("关联项目文件夹", systemImage: "folder.badge.plus") }
            } else {
                if let server = activeServer {
                    Button {
                        Haptics.tap()
                        model.sheet = .newBot(server: server.id, device: "local")
                    } label: { Label("新建 Bot 对话", systemImage: "plus.bubble") }
                }

                Button {
                    Haptics.tap()
                    model.sheet = .addServer
                } label: { Label("连接新主机 / 扫码配对", systemImage: "qrcode.viewfinder") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 48, height: 48)
                .background(
                    Circle()
                        .fill(Theme.accent)
                        .shadow(color: .black.opacity(0.22), radius: 10, x: 0, y: 4)
                )
                .overlay(Circle().strokeBorder(Theme.glassStrokeTop, lineWidth: 0.75))
        } primaryAction: {
            Haptics.tap()
            if activeTab == .projects {
                showingNewProjectAlert = true
            } else if activeTab == .coding {
                newCodingProjectID = nil
                newCodingAgentID = nil
                showingNewCodingSession = true
            } else if let server = activeServer {
                model.sheet = .newBot(server: server.id, device: "local")
            } else {
                model.sheet = .addServer
            }
        }
        .accessibilityLabel("新建")
    }
}

// MARK: - 可折叠分组标题

private struct CollapsibleSectionHeader<MenuContent: View>: View {
    let title: String
    @Binding var expanded: Bool
    var showMore: Bool = false
    @ViewBuilder var moreMenu: () -> MenuContent

    init(
        title: String,
        expanded: Binding<Bool>,
        showMore: Bool = false,
        @ViewBuilder moreMenu: @escaping () -> MenuContent = { EmptyView() }
    ) {
        self.title = title
        self._expanded = expanded
        self.showMore = showMore
        self.moreMenu = moreMenu
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                Haptics.tap()
                withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            if showMore {
                Menu {
                    moreMenu()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 30, height: 28)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }
}

// MARK: - 单个 Bot 聊天行（纯圆形头像 + 语义状态圆点与未读蓝标）

enum BotSubtitleTone {
    case muted, normal, accent, warning
}

private struct BotChatRowView: View {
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

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                BotAvatar(client: client, profile: profile, size: 46)
                    .opacity(online ? 1 : 0.48)

                if pendingApprovals > 0 {
                    Circle()
                        .fill(Theme.warnDot)
                        .frame(width: 15, height: 15)
                        .overlay {
                            Image(systemName: "exclamationmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 2))
                        .offset(x: 1, y: 1)
                } else if isWorking {
                    Circle()
                        .fill(Theme.statusOnline)
                        .frame(width: 12.5, height: 12.5)
                        .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 2.2))
                        .offset(x: 1, y: 1)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(profile.name)
                        .font(.system(size: 16.5, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)

                    if let peerDeviceName {
                        Text(peerDeviceName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fg4)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                    }

                    Spacer(minLength: 6)

                    if !timeText.isEmpty {
                        Text(timeText)
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    Text(subtitle)
                        .font(.system(size: 14, weight: subtitleTone == .warning ? .medium : .regular))
                        .foregroundStyle(subtitleColor)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    if unreadCount > 0 {
                        Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, unreadCount > 9 ? 6 : 0)
                            .frame(minWidth: 19, minHeight: 19)
                            .background(Theme.unreadBadge, in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10.5)
        .contentShape(Rectangle())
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

private struct BotRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(configuration.isPressed ? Theme.s2.opacity(0.7) : Color.clear)
                    .padding(.horizontal, 8)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.s2.opacity(0.85) : Color.clear)
            .contentShape(Rectangle())
    }
}
