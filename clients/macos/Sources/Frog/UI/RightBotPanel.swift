import AppKit
import SwiftUI

// MARK: - Bot 模式右侧栏上半区：日程 / 关联项目 / 资料库（三 Tab 切换，对齐 RightCodingPanel 视觉）

@MainActor
struct RightBotInspectorPanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?

    @State private var scheduleCreateTrigger = 0
    @State private var treeRefreshNonce = UUID()
    @State private var knowledgeCreateTrigger = 0
    @State private var knowledgeRefreshNonce = UUID()
    @State private var knowledgeLoading = false

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Rectangle().fill(Theme.line).frame(height: 0.5)

            Group {
                switch model.rightBotTab {
                case .schedule:
                    RightSchedulePanel(
                        server: server,
                        showHeader: false,
                        createTrigger: scheduleCreateTrigger
                    )
                case .projects:
                    RightBotProjectsPane(
                        server: server,
                        treeRefreshNonce: $treeRefreshNonce
                    )
                case .knowledge:
                    RightBotKnowledgePane(
                        server: server,
                        refreshNonce: knowledgeRefreshNonce,
                        createTrigger: knowledgeCreateTrigger,
                        isLoading: $knowledgeLoading
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.inspectorCanvas)
        .task(id: server?.id) {
            if let ws = workspace {
                await ws.refreshWorkspace()
            }
        }
    }

    // MARK: 顶栏（对齐 46pt 高度与 Coding 模式分段胶囊）

    private var topHeader: some View {
        @Bindable var model = model
        return ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                AppleSegmentedControl(
                    options: RightBotTab.allCases,
                    selection: $model.rightBotTab,
                    compact: true,
                    icon: {
                        switch $0 {
                        case .schedule: return "calendar"
                        case .projects: return "folder"
                        case .knowledge: return "books.vertical"
                        }
                    },
                    title: { $0.rawValue }
                )

                Spacer(minLength: 4)

                if let server, let ws = workspace {
                    switch model.rightBotTab {
                    case .schedule:
                        Button {
                            Task { await ws.refreshSchedules() }
                        } label: {
                            if ws.loadingSchedules {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .help("刷新日程")

                        Button {
                            scheduleCreateTrigger &+= 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline)
                        .help("新建日程或 Bot 自动化")

                    case .projects:
                        Button {
                            treeRefreshNonce = UUID()
                            Task { await ws.refreshWorkspace() }
                        } label: {
                            if ws.agy.loading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .help("刷新关联项目与目录")

                        Button {
                            model.sheet = .newProject(server.id)
                        } label: {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline)
                        .help("新建或关联项目目录")

                    case .knowledge:
                        Button {
                            knowledgeRefreshNonce = UUID()
                        } label: {
                            if knowledgeLoading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .help("刷新当前 Bot 资料库")

                        Button {
                            knowledgeCreateTrigger &+= 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline || model.selection == nil)
                        .help("新建资料库文档")
                    }
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: Theme.topBarHeight)
    }
}

// MARK: - Bot 模式关联项目面板（查看/管理当前 Bot 的关联项目、读写权限、文件树预览与跳转 Coding）

@MainActor
struct RightBotProjectsPane: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    @Binding var treeRefreshNonce: UUID

    @State private var searchText = ""
    @State private var fileFilterText = ""
    @State private var browsingProjectID: String? = nil
    @State private var previewTarget: FilePreviewTarget? = nil
    @State private var showUnlinkedSection = true
    @State private var actionError: String?

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private struct ActiveBotContext {
        let ref: BotRef
        let profile: BotProfile
        let deviceName: String
        let isLocal: Bool
        let session: BotSession?
    }

    private func activeBot(in server: ServerEntry) -> ActiveBotContext? {
        guard let ref = model.selection, ref.server == server.id else { return nil }
        for g in server.devices where g.id == ref.device {
            if let b = g.bots.first(where: { $0.id == ref.bot }) {
                return ActiveBotContext(
                    ref: ref,
                    profile: b,
                    deviceName: g.id == "local" ? server.name : g.name,
                    isLocal: g.id == "local",
                    session: model.session(ref)
                )
            }
        }
        if let sess = model.session(ref) {
            return ActiveBotContext(
                ref: ref,
                profile: sess.profile,
                deviceName: sess.deviceName,
                isLocal: sess.isLocalDevice,
                session: sess
            )
        }
        return nil
    }

    var body: some View {
        Group {
            if let server, let ws = workspace {
                let bot = activeBot(in: server)
                Group {
                    if let pid = browsingProjectID,
                       let proj = ws.agy.projects.first(where: { $0.id == pid }) {
                        fileTreeDrilldown(server: server, workspace: ws, bot: bot, project: proj)
                    } else {
                        projectsOverview(server: server, workspace: ws, bot: bot)
                    }
                }
                .task(id: "\(server.id.uuidString)|\(model.selection?.key ?? "")") {
                    actionError = nil
                    if ws.agy.projects.isEmpty || ws.workspaceConfigs.isEmpty {
                        await ws.refreshWorkspace()
                    }
                    if let bot, !bot.isLocal, let sess = bot.session {
                        await sess.loadWorkspaceConfig()
                    }
                }
                .onChange(of: model.selection) { _, _ in
                    browsingProjectID = nil
                    fileFilterText = ""
                    actionError = nil
                }
                .sheet(item: $previewTarget) { target in
                    MacFilePreviewSheet(server: server, agy: ws.agy, target: target)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后查看 Bot 关联的项目")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    // MARK: 1. 关联项目总览

    @ViewBuilder
    private func projectsOverview(server: ServerEntry, workspace: MacHostWorkspaceStore, bot: ActiveBotContext?) -> some View {
        let agy = workspace.agy
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let botCfg: BotWorkspaceConfig = {
            guard let bot else { return .default }
            if bot.isLocal {
                return workspace.config(forBotID: bot.profile.id)
            }
            return bot.session?.workspaceConfig ?? .default
        }()

        let linkByProjID: [String: BotProjectLink] = Dictionary(
            uniqueKeysWithValues: botCfg.linked_projects.map { ($0.project_id, $0) }
        )

        let filteredProjects = agy.projects.filter { p in
            guard !q.isEmpty else { return true }
            return p.name.lowercased().contains(q)
                || p.path.lowercased().contains(q)
                || (p.branch?.lowercased().contains(q) ?? false)
        }

        let linkedProjects = filteredProjects.compactMap { p -> (project: AgyProject, link: BotProjectLink)? in
            guard let link = linkByProjID[p.id] else { return nil }
            return (p, link)
        }
        let unlinkedProjects = filteredProjects.filter { linkByProjID[$0.id] == nil }

        VStack(spacing: 0) {
            // 当前 Bot 上下文与搜索条
            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    if let bot {
                        BotAvatar(client: server.client, profile: bot.profile, size: 20)
                        Text(bot.profile.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)
                        if !bot.isLocal {
                            Text(bot.deviceName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Theme.s2, in: Capsule())
                        }
                        Spacer(minLength: 4)
                        Text("已关联 \(botCfg.linked_projects.count)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(botCfg.linked_projects.isEmpty ? Theme.fg4 : Theme.fg2)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.s2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                    } else {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg3)
                        Text("主机项目（先在左侧选择 Bot）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                        Spacer()
                    }
                }

                if bot == nil || bot?.isLocal == true {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.fg4)
                        TextField("搜索项目名、路径或分支…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Theme.s2.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            if let actionError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                    Text(actionError)
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button { self.actionError = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9.5))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.dangerSoft)
            }

            if let bot, !bot.isLocal {
                peerBotProjectsList(bot: bot, config: botCfg)
            } else if agy.projects.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("主机还没有添加项目目录")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                    Button("添加项目目录…") {
                        model.sheet = .newProject(server.id)
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                    .disabled(!server.isOnline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let bot {
                            // 区块 1：当前 Bot 已关联项目
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("已关联项目")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.fg3)
                                    Spacer()
                                    if !linkedProjects.isEmpty {
                                        Text("\(linkedProjects.count)")
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundStyle(Theme.fg4)
                                    }
                                }
                                .padding(.horizontal, 4)

                                if linkedProjects.isEmpty {
                                    HStack(spacing: 8) {
                                        Image(systemName: "link.badge.plus")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.fg4)
                                        Text(q.isEmpty ? "「\(bot.profile.name)」暂未关联项目，可在下方一键添加" : "没有匹配的已关联项目")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Theme.fg4)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.s2.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 0.6, dash: [4, 3]))
                                    )
                                } else {
                                    ForEach(linkedProjects, id: \.project.id) { item in
                                        BotLinkedProjectCard(
                                            server: server,
                                            workspace: workspace,
                                            project: item.project,
                                            link: item.link,
                                            onOpenFiles: {
                                                fileFilterText = ""
                                                withAnimation(.snappy(duration: 0.16)) {
                                                    browsingProjectID = item.project.id
                                                }
                                            },
                                            onOpenCoding: { openInCoding(server: server, workspace: workspace, project: item.project) },
                                            onNewCodingSession: { newCodingSession(server: server, workspace: workspace, project: item.project) },
                                            onToggleWritable: { nextWritable in
                                                setProjectWritable(workspace: workspace, botID: bot.profile.id, projectID: item.project.id, writable: nextWritable)
                                            },
                                            onUnlink: {
                                                setProjectLink(workspace: workspace, botID: bot.profile.id, projectID: item.project.id, linked: false)
                                            }
                                        )
                                    }
                                }
                            }

                            // 区块 2：其他可关联的主机项目
                            if !unlinkedProjects.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Button {
                                        withAnimation(.snappy(duration: 0.18)) { showUnlinkedSection.toggle() }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("其他主机项目")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Theme.fg3)
                                            Text("(\(unlinkedProjects.count))")
                                                .font(.system(size: 10.5).monospacedDigit())
                                                .foregroundStyle(Theme.fg4)
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .foregroundStyle(Theme.fg4)
                                                .rotationEffect(.degrees(showUnlinkedSection ? 0 : -90))
                                            Spacer()
                                        }
                                        .padding(.horizontal, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if showUnlinkedSection || linkedProjects.isEmpty {
                                        ForEach(unlinkedProjects) { proj in
                                            BotUnlinkedProjectRow(
                                                server: server,
                                                project: proj,
                                                onLink: { writable in
                                                    setProjectLink(workspace: workspace, botID: bot.profile.id, projectID: proj.id, linked: true, writable: writable)
                                                },
                                                onOpenFiles: {
                                                    fileFilterText = ""
                                                    withAnimation(.snappy(duration: 0.16)) {
                                                        browsingProjectID = proj.id
                                                    }
                                                },
                                                onOpenCoding: { openInCoding(server: server, workspace: workspace, project: proj) }
                                            )
                                        }
                                    }
                                }
                                .padding(.top, 2)
                            }
                        } else {
                            // 未选中 Bot 时展示主机全部项目，点击可预览文件或跳转 Coding
                            ForEach(filteredProjects) { proj in
                                BotUnlinkedProjectRow(
                                    server: server,
                                    project: proj,
                                    onLink: nil,
                                    onOpenFiles: {
                                        fileFilterText = ""
                                        withAnimation(.snappy(duration: 0.16)) {
                                            browsingProjectID = proj.id
                                        }
                                    },
                                    onOpenCoding: { openInCoding(server: server, workspace: workspace, project: proj) }
                                )
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func peerBotProjectsList(bot: ActiveBotContext, config: BotWorkspaceConfig) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if config.linked_projects.isEmpty {
                    Text("该互联 Bot 暂未配置关联项目。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                        .padding(.top, 12)
                } else {
                    ForEach(config.linked_projects) { link in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg2)
                            Text(link.project_id)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            Spacer()
                            Text(link.writable ? "读写" : "只读")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(link.writable ? Theme.fg : Theme.fg3)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Theme.s2, in: Capsule())
                        }
                        .padding(9)
                        .background(Theme.s2.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                }
                Text("「\(bot.profile.name)」位于互联设备「\(bot.deviceName)」，新增或浏览项目目录请切换到对应主机。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: 2. 项目文件树下钻视图（复用 MacLiveProjectTreeView 与 MacFilePreviewSheet）

    private func fileTreeDrilldown(
        server: ServerEntry,
        workspace: MacHostWorkspaceStore,
        bot: ActiveBotContext?,
        project: AgyProject
    ) -> some View {
        let link: BotProjectLink? = bot.flatMap { b in
            guard b.isLocal else { return nil }
            return workspace.config(forBotID: b.profile.id).linked_projects.first(where: { $0.project_id == project.id })
        }

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.16)) {
                        browsingProjectID = nil
                        fileFilterText = ""
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("项目")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 7)
                    .frame(height: 23)
                    .background(Theme.segmentTrack, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("返回关联项目列表")

                Text(project.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                if let link {
                    Text(link.writable ? "读写" : "只读")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(link.writable ? Theme.fg2 : Theme.fg4)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Theme.s2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                }

                Spacer(minLength: 2)

                Button {
                    openInCoding(server: server, workspace: workspace, project: project)
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .help("在 Coding 工作台打开此项目")

                if server.config.isLocalHost, !project.path.isEmpty {
                    Button {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
                    } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("在访达中打开目录")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg4)
                TextField("过滤文件名…", text: $fileFilterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !fileFilterText.isEmpty {
                    Button { fileFilterText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.fg4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Theme.s2.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 10)
            .padding(.bottom, 7)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            ScrollView {
                MacLiveProjectTreeView(
                    workspace: workspace,
                    projectID: project.id,
                    filterText: fileFilterText,
                    refreshNonce: treeRefreshNonce
                ) { entry in
                    let rel = entry.path ?? entry.name
                    previewTarget = FilePreviewTarget(
                        projectID: project.id,
                        projectName: project.name,
                        projectPath: project.path,
                        relativePath: rel,
                        fileName: entry.name
                    )
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: 动作

    private func setProjectLink(
        workspace: MacHostWorkspaceStore,
        botID: String,
        projectID: String,
        linked: Bool,
        writable: Bool = true
    ) {
        actionError = nil
        Task {
            do {
                try await workspace.setBotProjectLink(botID: botID, projectID: projectID, linked: linked, writable: writable)
                if let ref = model.selection, ref.device == "local", ref.bot == botID,
                   let sess = model.session(ref) {
                    sess.workspaceConfig = workspace.config(forBotID: botID)
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func setProjectWritable(
        workspace: MacHostWorkspaceStore,
        botID: String,
        projectID: String,
        writable: Bool
    ) {
        actionError = nil
        Task {
            do {
                try await workspace.setBotProjectWritable(botID: botID, projectID: projectID, writable: writable)
                if let ref = model.selection, ref.device == "local", ref.bot == botID,
                   let sess = model.session(ref) {
                    sess.workspaceConfig = workspace.config(forBotID: botID)
                }
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func openInCoding(server: ServerEntry, workspace: MacHostWorkspaceStore, project: AgyProject) {
        model.activeServerID = server.id
        workspace.agy.selectProject(project.id)
        model.rightCodingTab = .fileTree
        if let firstSess = workspace.agy.sessions.first(where: { $0.project_id == project.id }) {
            model.selectCodingSession(server: server, summary: firstSess)
        } else {
            model.workspaceMode = .coding
        }
    }

    private func newCodingSession(server: ServerEntry, workspace: MacHostWorkspaceStore, project: AgyProject) {
        Task {
            do {
                let s = try await workspace.agy.createSession(projectID: project.id)
                model.selectCodingSession(server: server, summary: s)
            } catch {
                actionError = error.localizedDescription
            }
        }
    }
}

// MARK: - 已关联项目卡片

@MainActor
private struct BotLinkedProjectCard: View {
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    let project: AgyProject
    let link: BotProjectLink
    let onOpenFiles: () -> Void
    let onOpenCoding: () -> Void
    let onNewCodingSession: () -> Void
    let onToggleWritable: (Bool) -> Void
    let onUnlink: () -> Void

    @State private var hovering = false

    private var projSessions: [AgySessionSummary] {
        workspace.agy.sessions.filter { $0.project_id == project.id }
    }

    private var activeAgentIDs: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in projSessions {
            let aid = (s.agent ?? "agy").lowercased()
            let key = aid.isEmpty ? "agy" : aid
            if seen.insert(key).inserted { out.append(key) }
        }
        return out
    }

    var body: some View {
        let runningInProject = projSessions.contains(where: \.busy)
        let changedCount = project.changed_files ?? 0

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 26, height: 26)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    if runningInProject {
                        Circle()
                            .fill(Theme.statusOnline)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(Theme.inspectorCanvas, lineWidth: 1.5))
                            .offset(x: 1, y: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(project.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)

                        if let branch = project.branch, !branch.isEmpty {
                            Text(branch)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.s3, in: Capsule())
                        }
                    }

                    Text(project.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 2)

                if changedCount > 0 {
                    Text("\(changedCount)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.warn)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Theme.warnSoft, in: Capsule())
                        .help("\(changedCount) 个未提交变更")
                }
            }

            HStack(spacing: 6) {
                Button {
                    onToggleWritable(!link.writable)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: link.writable ? "pencil" : "eye")
                            .font(.system(size: 9, weight: .semibold))
                        Text(link.writable ? "读写" : "只读")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(link.writable ? Theme.fg : Theme.fg3)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(link.writable ? Theme.segmentActive : Theme.s3, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(link.writable ? Theme.segmentActiveBorder : Theme.line, lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .help(link.writable ? "当前为读写权限，点击切换为只读" : "当前为只读权限，点击切换为读写")

                if !activeAgentIDs.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(activeAgentIDs.prefix(3), id: \.self) { aid in
                            AgentIcon(id: aid, size: 13)
                        }
                    }
                }

                Spacer(minLength: 4)

                Button(action: onOpenFiles) {
                    HStack(spacing: 3) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 9.5))
                        Text("文件")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .background(Theme.s2, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("在右侧栏查看项目文件树")

                Button(action: onOpenCoding) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 20))
                .help("在 Coding 工作台打开")

                if hovering {
                    Button(action: onUnlink) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(IconButtonStyle(size: 18))
                    .help("取消关联此项目")
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Theme.hover : Theme.s2.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.line2.opacity(0.75), lineWidth: 0.6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onOpenFiles)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("查看文件树", action: onOpenFiles)
            Button(link.writable ? "切换为只读权限" : "切换为读写权限") {
                onToggleWritable(!link.writable)
            }
            Button("在 Coding 工作台打开", action: onOpenCoding)
            Button("在此项目新建 Coding 对话", action: onNewCodingSession)
            if server.config.isLocalHost, !project.path.isEmpty {
                Button("在访达中打开") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
                }
            }
            Divider()
            Button("取消关联此项目", role: .destructive, action: onUnlink)
        }
    }
}

// MARK: - 未关联项目紧凑行（一键关联）

@MainActor
private struct BotUnlinkedProjectRow: View {
    let server: ServerEntry
    let project: AgyProject
    let onLink: ((Bool) -> Void)?
    let onOpenFiles: () -> Void
    let onOpenCoding: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(Theme.fg3)
                .frame(width: 24, height: 24)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(project.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)

                    if let branch = project.branch, !branch.isEmpty {
                        Text(branch)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(Theme.fg4)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 0.5)
                            .background(Theme.s3, in: Capsule())
                    }
                }

                Text(project.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.fg4)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if let onLink {
                Button {
                    onLink(true)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                        Text("关联")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(Theme.s2, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("将此项目关联到当前 Bot（读写权限）")
            } else {
                Button(action: onOpenFiles) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Theme.hover : Theme.s2.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture(perform: onOpenFiles)
        .onHover { hovering = $0 }
        .contextMenu {
            if let onLink {
                Button("关联此项目（读写）") { onLink(true) }
                Button("关联此项目（只读）") { onLink(false) }
                Divider()
            }
            Button("查看文件树", action: onOpenFiles)
            Button("在 Coding 工作台打开", action: onOpenCoding)
            if server.config.isLocalHost, !project.path.isEmpty {
                Button("在访达中打开") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
                }
            }
        }
    }
}
