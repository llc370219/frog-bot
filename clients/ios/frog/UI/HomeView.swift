import SwiftUI

/// 顶部主导航栏选项卡（默认：Bot / 日程 / 备忘录；开启开发者模式后显示 Coding）
enum HomeTab: String, CaseIterable, Hashable, Identifiable {
    case bot
    case coding
    case schedule
    case memos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bot: return "Bot"
        case .coding: return "Coding"
        case .schedule: return "日程"
        case .memos: return "备忘录"
        }
    }

    func icon(selected: Bool) -> String {
        switch self {
        case .bot: return selected ? "message.fill" : "message"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .schedule: return "calendar"
        case .memos: return "note.text"
        }
    }
}

/// 底部选项菜单的对话筛选条件
enum BotListFilter: String, CaseIterable, Hashable {
    case all = "全部对话"
    case unread = "仅看未读"
    case active = "运行中"
}

/// 首页：顶部设置圆钮 + 展开式胶囊导航菜单（默认 Bot / 日程 / 备忘录，开发者模式可开启 Coding），
/// 主标签全部直连真实后端接口。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [Nav]

    @AppStorage("home.tab") private var activeTab: HomeTab = .bot
    @AppStorage("home.server") private var selectedServerID = ""
    @AppStorage("home.grouped") private var groupedByPinned = true
    @AppStorage("home.pinnedBots") private var pinnedKeysRaw = ""
    @AppStorage(Prefs.developerMode) private var developerMode = false
    @AppStorage(Prefs.codingModeEnabled) private var codingModeEnabled = true
    @AppStorage(Prefs.sshEnabled) private var sshEnabled = false

    @State private var searchText = ""
    @State private var filter: BotListFilter = .all
    @State private var codingAgentFilter: String? = nil
    @State private var codingStatusFilter: CodingStatusFilter = .all
    @State private var memoFilter: MemoListFilter = .all
    @State private var scheduleSection: ScheduleTabSection = .personal
    @State private var scheduleBotFilter: String? = nil
    @State private var scheduleDisplayMode: ScheduleDisplayMode = .agenda
    @State private var scheduleSelectedDate = Date()
    @State private var scheduleSearchText = ""
    @State private var showingScheduleSearch = false
    @State private var editingPersonalEvent: PersonalCalendarEvent? = nil
    @State private var showingNewPersonalEvent = false
    @State private var newPersonalDate = Date()
    @State private var newPersonalHour: Int? = nil
    @State private var editingBotSchedule: AggregatedSchedule? = nil
    @State private var showingNewBotSchedule = false

    @State private var pinnedExpanded = true
    @State private var recentExpanded = true

    @State private var showingOptionsMenu = false
    @State private var showingNewCodingSession = false
    @State private var newCodingProjectID: String? = nil
    @State private var newCodingAgentID: String? = nil
    @State private var showingNewProjectSheet = false
    @State private var homeError: String?
    @FocusState private var searchFocused: Bool

    private var showCodingTab: Bool {
        developerMode && codingModeEnabled
    }

    private var visibleTabs: [HomeTab] {
        HomeTab.allCases.filter { $0 != .coding || showCodingTab }
    }

    private var effectiveTab: HomeTab {
        (activeTab == .coding && !showCodingTab) ? .bot : activeTab
    }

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

    private func serverMemoRevision(for server: ServerEntry) -> Int {
        model.sessions(of: server).reduce(0) { $0 + $1.memoRevision }
    }

    private func serverScheduleRevision(for server: ServerEntry) -> Int {
        model.sessions(of: server).reduce(0) { $0 + $1.scheduleRevision }
    }

    private func anyBotBusy(for server: ServerEntry) -> Bool {
        model.sessions(of: server).contains(where: \.busy)
    }

    var body: some View {
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topNavigationBar

                if let server = activeServer {
                    let workspace = model.workspace(for: server)
                    Group {
                        switch effectiveTab {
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
                                section: $scheduleSection,
                                botFilter: $scheduleBotFilter,
                                displayMode: $scheduleDisplayMode,
                                selectedDate: $scheduleSelectedDate,
                                searchText: $scheduleSearchText,
                                showingSearch: $showingScheduleSearch,
                                scheduleRevision: serverScheduleRevision(for: server),
                                anyBotBusy: anyBotBusy(for: server),
                                onEditPersonalEvent: { ev in
                                    editingPersonalEvent = ev
                                },
                                onCreatePersonalEvent: { date, hour in
                                    newPersonalDate = date
                                    newPersonalHour = hour
                                    showingNewPersonalEvent = true
                                },
                                onEditBotSchedule: { agg in
                                    editingBotSchedule = agg
                                },
                                onCreateBotSchedule: {
                                    showingNewBotSchedule = true
                                }
                            )
                        case .memos:
                            MemosTabFeed(
                                server: server,
                                workspace: workspace,
                                searchText: searchText,
                                filter: memoFilter,
                                memoRevision: serverMemoRevision(for: server),
                                path: $path,
                                onCreateMemo: {
                                    path.append(.memoEditor(server: server.id, memoID: nil))
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    FirstRunView()
                }
            }

            if showingOptionsMenu, let server = activeServer {
                Color.black.opacity(0.08)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                            showingOptionsMenu = false
                        }
                    }
                    .transition(.opacity)
                    .zIndex(30)

                VStack {
                    Spacer(minLength: 80)
                    HStack {
                        HomeFloatingOptionsMenu(
                            activeTab: effectiveTab,
                            activeServer: server,
                            allServers: model.servers,
                            selectedServerID: $selectedServerID,
                            workspace: model.workspace(for: server),
                            botFilter: $filter,
                            groupedByPinned: $groupedByPinned,
                            codingAgentFilter: $codingAgentFilter,
                            codingStatusFilter: $codingStatusFilter,
                            memoFilter: $memoFilter,
                            showSSH: developerMode && sshEnabled,
                            onDismiss: {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                                    showingOptionsMenu = false
                                }
                            },
                            onOpenSSH: {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                                    showingOptionsMenu = false
                                }
                                path.append(.sshHosts)
                            }
                        )
                        Spacer(minLength: 16)
                    }
                    .padding(.leading, 16)
                    .padding(.bottom, 10)
                }
                .transition(.scale(scale: 0.88, anchor: .bottomLeading).combined(with: .opacity))
                .zIndex(31)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let server = activeServer {
                if effectiveTab == .schedule {
                    ScheduleBottomBar(
                        section: $scheduleSection,
                        botFilter: $scheduleBotFilter,
                        displayMode: $scheduleDisplayMode,
                        localBots: model.workspace(for: server).localBots,
                        onCreatePersonal: {
                            newPersonalDate = scheduleSelectedDate
                            newPersonalHour = nil
                            showingNewPersonalEvent = true
                        },
                        onCreateAutomation: {
                            showingNewBotSchedule = true
                        }
                    )
                } else {
                    bottomFloatingBar
                }
            }
        }
        .onChange(of: activeTab) {
            showingOptionsMenu = false
        }
        .onChange(of: showCodingTab) { _, visible in
            if !visible {
                showingNewCodingSession = false
                codingAgentFilter = nil
                codingStatusFilter = .all
                if activeTab == .coding {
                    activeTab = .bot
                }
            }
        }
        .onAppear {
            if !showCodingTab && activeTab == .coding {
                activeTab = .bot
            }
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
        .sheet(isPresented: $showingNewProjectSheet) {
            if let server = activeServer {
                RemoteFolderPickerSheet(workspace: model.workspace(for: server))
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
        .sheet(isPresented: $showingNewPersonalEvent) {
            if let server = activeServer {
                PersonalEventEditorSheet(
                    workspace: model.workspace(for: server),
                    existing: nil,
                    defaultDate: newPersonalDate,
                    defaultHour: newPersonalHour
                )
            }
        }
        .sheet(item: $editingPersonalEvent) { ev in
            if let server = activeServer {
                PersonalEventEditorSheet(
                    workspace: model.workspace(for: server),
                    existing: ev
                )
            }
        }
        .sheet(isPresented: $showingNewBotSchedule) {
            if let server = activeServer {
                BotAutomationEditorSheet(
                    backend: .workspace(model.workspace(for: server), defaultBotID: scheduleBotFilter),
                    existing: nil
                )
            }
        }
        .sheet(item: $editingBotSchedule) { agg in
            if let server = activeServer {
                BotAutomationEditorSheet(
                    backend: .workspace(model.workspace(for: server), defaultBotID: agg.bot_id),
                    existing: BotAutomationEditable(from: agg)
                )
            }
        }
    }

    // MARK: - 顶部菜单栏（左上设置 + Bot / [Coding] / 日程 / 备忘录）

    private var topNavigationBar: some View {
        HStack(spacing: 8) {
            settingsButton

            ForEach(visibleTabs) { tab in
                let isSelected = (effectiveTab == tab)
                Button {
                    guard effectiveTab != tab else { return }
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
            Button { path.append(.knowledge(item.ref)) } label: { Label("专属资料库", systemImage: "books.vertical") }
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
            switch effectiveTab {
            case .coding: return codingAgentFilter != nil || codingStatusFilter != .all
            case .memos: return memoFilter != .all
            default: return filter != .all
            }
        }()

        return Button {
            Haptics.tap()
            searchFocused = false
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                showingOptionsMenu.toggle()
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
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel("筛选与剩余额度")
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
                    effectiveTab == .coding
                        ? "搜索项目、Agent 或对话"
                        : effectiveTab == .memos ? "搜索备忘录标题或内容" : "搜索"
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
            if effectiveTab == .memos {
                if let server = activeServer {
                    Button {
                        Haptics.tap()
                        path.append(.memoEditor(server: server.id, memoID: nil))
                    } label: { Label("新建备忘录", systemImage: "square.and.pencil") }
                }
            } else if effectiveTab == .coding {
                Button {
                    Haptics.tap()
                    newCodingProjectID = nil
                    newCodingAgentID = nil
                    showingNewCodingSession = true
                } label: { Label("新建 Coding 对话", systemImage: "plus.message") }

                Button {
                    Haptics.tap()
                    showingNewProjectSheet = true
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
            if effectiveTab == .memos, let server = activeServer {
                path.append(.memoEditor(server: server.id, memoID: nil))
            } else if effectiveTab == .coding {
                newCodingProjectID = nil
                newCodingAgentID = nil
                showingNewCodingSession = true
            } else if let server = activeServer {
                model.sheet = .newBot(server: server.id, device: "local")
            } else {
                model.sheet = .addServer
            }
        }
        .accessibilityLabel(effectiveTab == .memos ? "新建备忘录" : "新建")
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

// MARK: - 首页左下角浮层菜单（保持原生轻便弹出样式 + macOS 状态栏圆环百分比剩余额度 + 严格有什么显示什么）

private struct HomeFloatingOptionsMenu: View {
    let activeTab: HomeTab
    let activeServer: ServerEntry
    let allServers: [ServerEntry]
    @Binding var selectedServerID: String
    let workspace: HostWorkspaceStore
    @Binding var botFilter: BotListFilter
    @Binding var groupedByPinned: Bool
    @Binding var codingAgentFilter: String?
    @Binding var codingStatusFilter: CodingStatusFilter
    @Binding var memoFilter: MemoListFilter
    let showSSH: Bool
    let onDismiss: () -> Void
    let onOpenSSH: () -> Void

    private var visibleUsage: [UsageSummaryItem] {
        workspace.usageItems.filter { !$0.isPlaceholderUnavailable }
    }

    /// 严格「有什么显示什么」：只展示宿主机实际已安装的 CLI，加上已有历史会话的 CLI
    private var visibleCodingAgents: [AgyAgentCLI] {
        var result: [AgyAgentCLI] = []
        var seen = Set<String>()
        for agent in workspace.agy.installedAgents {
            if seen.insert(agent.id).inserted {
                result.append(agent)
            }
        }
        for s in workspace.agy.sessions {
            let aid = (s.agent ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !aid.isEmpty, seen.insert(aid).inserted else { continue }
            result.append(AgyAgentCLI(
                id: aid,
                name: CodingAgentMeta.displayName(aid, fallback: s.agent_name),
                installed: true
            ))
        }
        if let activeID = codingAgentFilter, !activeID.isEmpty, seen.insert(activeID).inserted {
            result.append(AgyAgentCLI(
                id: activeID,
                name: CodingAgentMeta.displayName(activeID),
                installed: false
            ))
        }
        return result
    }

    private var menuContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            filterMenuSections
            groupDivider
            quotaMenuSection
            if allServers.count > 1 {
                groupDivider
                serverMenuSection
            }
            if showSSH {
                groupDivider
                menuActionRow(title: "SSH 终端", systemImage: "terminal", selected: false) {
                    onOpenSSH()
                }
            }
        }
        .padding(.vertical, 5)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            menuContent
            ScrollView(showsIndicators: false) {
                menuContent
            }
            .frame(maxHeight: 470)
        }
        .frame(width: 288)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.homeCanvas.opacity(0.68))
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.line2, lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.16), radius: 22, x: 0, y: 8)
        .task {
            async let u: Void = workspace.refreshUsage()
            if activeTab == .coding && workspace.agy.status == nil {
                async let a: Void = workspace.agy.loadAll()
                _ = await (u, a)
            } else {
                await u
            }
        }
    }

    // MARK: - 顶部筛选项（沿用原生轻便单行菜单）

    @ViewBuilder
    private var filterMenuSections: some View {
        switch activeTab {
        case .memos:
            sectionHeader("筛选备忘录")
            ForEach(Array(MemoListFilter.allCases.enumerated()), id: \.element) { idx, mf in
                menuCheckRow(title: mf.rawValue, selected: memoFilter == mf) {
                    withAnimation(.snappy(duration: 0.2)) { memoFilter = mf }
                    onDismiss()
                }
                if idx < MemoListFilter.allCases.count - 1 { rowHairline }
            }

        case .coding:
            if !visibleCodingAgents.isEmpty {
                sectionHeader("Agent")
                menuCheckRow(title: "全部 Agent", selected: codingAgentFilter == nil) {
                    withAnimation(.snappy(duration: 0.2)) { codingAgentFilter = nil }
                    onDismiss()
                }
                ForEach(visibleCodingAgents) { agent in
                    rowHairline
                    menuAgentRow(agent: agent, selected: codingAgentFilter == agent.id) {
                        withAnimation(.snappy(duration: 0.2)) { codingAgentFilter = agent.id }
                        onDismiss()
                    }
                }
                groupDivider
            }

            sectionHeader("状态")
            ForEach(Array(CodingStatusFilter.allCases.enumerated()), id: \.element) { idx, st in
                menuCheckRow(title: st.rawValue, selected: codingStatusFilter == st) {
                    withAnimation(.snappy(duration: 0.2)) { codingStatusFilter = st }
                    onDismiss()
                }
                if idx < CodingStatusFilter.allCases.count - 1 { rowHairline }
            }

        default:
            sectionHeader("筛选对话")
            ForEach(Array(BotListFilter.allCases.enumerated()), id: \.element) { idx, opt in
                menuCheckRow(title: opt.rawValue, selected: botFilter == opt) {
                    withAnimation(.snappy(duration: 0.2)) { botFilter = opt }
                    onDismiss()
                }
                if idx < BotListFilter.allCases.count - 1 { rowHairline }
            }
            groupDivider
            menuCheckRow(title: "按置顶分组", selected: groupedByPinned) {
                withAnimation(.snappy(duration: 0.22)) { groupedByPinned.toggle() }
                onDismiss()
            }
        }
    }

    // MARK: - 剩余额度区（macOS 状态栏式圆环 + 百分号：有 5h/周 用俩，有多模型池/多窗口用多种）

    private var quotaMenuSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("剩余额度")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                Button {
                    Haptics.tap()
                    Task { await workspace.refreshUsage() }
                } label: {
                    if workspace.loadingUsage {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                    }
                }
                .buttonStyle(.plain)
                .disabled(workspace.loadingUsage)
            }
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, 4)

            if visibleUsage.isEmpty {
                Button {
                    Haptics.tap()
                    Task { await workspace.refreshUsage() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg3)
                        Text(workspace.loadingUsage ? "正在获取额度…" : "刷新订阅与额度")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.fg2)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
            } else {
                ForEach(Array(visibleUsage.enumerated()), id: \.element.id) { idx, item in
                    Button {
                        Haptics.tap()
                        Task { await workspace.refreshUsage() }
                    } label: {
                        MenuBarQuotaRow(item: item)
                    }
                    .buttonStyle(RowPressStyle())

                    if idx < visibleUsage.count - 1 {
                        rowHairline
                    }
                }
            }
        }
    }

    // MARK: - 多主机切换

    private var serverMenuSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("切换主机")
            ForEach(Array(allServers.enumerated()), id: \.element.id) { idx, srv in
                menuCheckRow(title: srv.name, selected: srv.id == activeServer.id) {
                    selectedServerID = srv.id.uuidString
                    onDismiss()
                }
                if idx < allServers.count - 1 { rowHairline }
            }
        }
    }

    // MARK: - 原生菜单基础行组件

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Theme.fg3)
            .padding(.horizontal, 14)
            .padding(.top, 7)
            .padding(.bottom, 3)
    }

    private var rowHairline: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    private var groupDivider: some View {
        Rectangle()
            .fill(Theme.s3.opacity(0.85))
            .frame(height: 5)
            .padding(.vertical, 2)
    }

    private func menuCheckRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 14)
                    .opacity(selected ? 1 : 0)

                Text(title)
                    .font(.system(size: 14.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func menuAgentRow(agent: AgyAgentCLI, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 14)
                    .opacity(selected ? 1 : 0)

                AgentIcon(id: agent.id, size: 18)

                Text(agent.name)
                    .font(.system(size: 14.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func menuActionRow(title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 14.5))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

/// 单行 macOS 状态栏风格剩余额度：官方图标 + 简称 + 右侧圆环百分比（1 / 2 / 多窗口自适应）
private struct MenuBarQuotaRow: View {
    let item: UsageSummaryItem

    /// 从 `cli:agy` 或 `cli:agy:0` 提取规范 CLI ID（如 `agy`）
    private var cliAgentID: String? {
        guard item.id.hasPrefix("cli:") else { return nil }
        let parts = item.id.split(separator: ":")
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    private var windows: [UsageQuotaWindow] {
        item.displayWindows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                leadingIcon

                Text(item.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if windows.count == 1 || windows.count == 2 {
                    HStack(spacing: 9) {
                        ForEach(windows) { win in
                            MenuBarQuotaRing(window: win)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                } else if windows.isEmpty {
                    fallbackStatusBadge
                }
            }

            if windows.count >= 3 {
                HStack(spacing: 10) {
                    ForEach(windows) { win in
                        MenuBarQuotaRing(window: win)
                    }
                }
                .padding(.leading, 25)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var leadingIcon: some View {
        if let agentID = cliAgentID {
            AgentIcon(id: agentID, size: 18)
        } else {
            Image(systemName: item.kind == "channel" ? "key.horizontal" : "gauge.with.dots.needle.67percent")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .frame(width: 18, height: 18)
        }
    }

    @ViewBuilder
    private var fallbackStatusBadge: some View {
        if !item.healthy {
            let isCooldown = item.used_text.contains("冷却") || item.used_text.contains("限流") || item.used_text.contains("额度")
            HStack(spacing: 4) {
                Circle()
                    .fill(isCooldown ? Theme.warnDot : Theme.danger)
                    .frame(width: 6, height: 6)
                Text(item.used_text.isEmpty ? (isCooldown ? "冷却中" : "异常") : item.used_text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isCooldown ? Theme.warn : Theme.danger)
            }
        } else {
            HStack(spacing: 4) {
                Circle()
                    .fill(Theme.statusOnline)
                    .frame(width: 6, height: 6)
                Text(item.used_text.isEmpty ? "已就绪" : item.used_text)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)
            }
        }
    }
}

/// macOS 菜单栏式圆环进度 + 百分号 + 极简周期标注（如 ◔ 78% 5h）
private struct MenuBarQuotaRing: View {
    let window: UsageQuotaWindow

    private var clampedPct: Double {
        min(100, max(0, window.remaining_pct))
    }

    private var ringColor: Color {
        if clampedPct < 15 { return Theme.danger }
        if clampedPct <= 30 { return Theme.warnDot }
        return Theme.statusOnline
    }

    private var textColor: Color {
        if clampedPct < 15 { return Theme.danger }
        if clampedPct <= 30 { return Theme.warn }
        return Theme.fg
    }

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle()
                    .stroke(Theme.line2, lineWidth: 2.2)
                Circle()
                    .trim(from: 0, to: CGFloat(clampedPct / 100.0))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 15, height: 15)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int(round(clampedPct)))%")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(textColor)

                if !window.label.isEmpty {
                    Text(window.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                }
            }
        }
    }
}
