import AppKit
import SwiftUI

// MARK: - Coding 模式右侧栏上半区：文件树 / 项目列表（可切换）

enum MacProjectListFilter: String, CaseIterable, Hashable {
    case all = "全部"
    case dirty = "有改动"
    case linkedBots = "已关联 Bot"
}

@MainActor
struct RightCodingPanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?

    @State private var inspectedProjectID: String = ""
    @State private var selectedWorktreePath: String = ""
    @State private var worktrees: [AgyGitWorktree] = []
    @State private var projectFilter: MacProjectListFilter = .all
    @State private var searchText = ""
    @State private var previewTarget: FilePreviewTarget? = nil
    @State private var treeRefreshNonce = UUID()

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// 合并已登记项目 + 宿主机发现的 Git 仓库/会话项目（与左侧 Coding 列表一致）
    private func allProjects(in agy: AgyStore) -> [AgyProject] {
        var result = agy.projects
        var knownKeys = Set<String>()
        for p in agy.projects {
            let np = normalizedPath(p.path)
            if !np.isEmpty { knownKeys.insert(np) }
            let nr = normalizedPath(p.git_repo_root ?? "")
            if !nr.isEmpty { knownKeys.insert(nr) }
        }
        var buckets: [String: [AgySessionSummary]] = [:]
        var order: [String] = []
        for s in agy.sessions {
            let repoKey = normalizedPath(s.git_repo_root ?? "")
            let cwdKey = normalizedPath(s.cwd)
            let key = !repoKey.isEmpty ? repoKey : cwdKey
            guard !key.isEmpty, !knownKeys.contains(key), !key.hasSuffix("/data/brain") else { continue }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(s)
        }
        for key in order {
            guard let list = buckets[key], !list.isEmpty else { continue }
            let branch = list.first(where: { normalizedPath($0.cwd) == key && !($0.git_branch ?? "").isEmpty })?.git_branch
                ?? list.first(where: { !($0.git_branch ?? "").isEmpty })?.git_branch
            let repoRoot = list.first(where: { !($0.git_repo_root ?? "").isEmpty })?.git_repo_root
            result.append(AgyProject(id: "cwd:\(key)", name: Fmt.base(key), path: key, managed: false, branch: branch, git_repo_root: repoRoot))
        }
        return result
    }

    private func resolvedProject(in agy: AgyStore) -> AgyProject? {
        let projects = allProjects(in: agy)
        if !inspectedProjectID.isEmpty,
           let p = projects.first(where: { $0.id == inspectedProjectID }) {
            return p
        }
        if let sel = model.codingSelection {
            if !sel.projectID.isEmpty,
               let p = projects.first(where: { $0.id == sel.projectID }) {
                return p
            }
            if let sess = agy.sessions.first(where: { $0.id == sel.sessionID }) {
                let sRepo = normalizedPath(sess.git_repo_root ?? "")
                let sCwd = normalizedPath(sess.cwd)
                if let p = projects.first(where: {
                    let pp = normalizedPath($0.path)
                    let pr = normalizedPath($0.git_repo_root ?? "")
                    return (!sRepo.isEmpty && (pr == sRepo || pp == sRepo))
                        || (!sCwd.isEmpty && pp == sCwd)
                }) {
                    return p
                }
            }
        }
        return agy.activeProject ?? projects.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Rectangle().fill(Theme.line).frame(height: 0.5)

            if let server, let ws = workspace {
                Group {
                    switch model.rightCodingTab {
                    case .fileTree:
                        fileTreePane(server: server, workspace: ws)
                    case .projects:
                        projectListPane(server: server, workspace: ws)
                    }
                }
                .task(id: server.id) {
                    await ws.refreshWorkspace()
                }
                .onChange(of: model.codingSelection?.sessionID) { _, newSID in
                    if let newSID, let sess = ws.agy.sessions.first(where: { $0.id == newSID }) {
                        let wt = normalizedPath((sess.git_worktree?.isEmpty == false ? sess.git_worktree! : sess.cwd))
                        if !wt.isEmpty { selectedWorktreePath = wt }
                        let sRepo = normalizedPath(sess.git_repo_root ?? "")
                        if let match = allProjects(in: ws.agy).first(where: {
                            (!sess.project_id.isEmpty && $0.id == sess.project_id)
                                || (!sRepo.isEmpty && (normalizedPath($0.git_repo_root ?? "") == sRepo || normalizedPath($0.path) == sRepo))
                                || (!wt.isEmpty && normalizedPath($0.path) == wt)
                        }) {
                            inspectedProjectID = match.id
                        }
                    }
                }
                .onChange(of: model.codingSelection?.projectID) { _, newPID in
                    if let newPID, !newPID.isEmpty, allProjects(in: ws.agy).contains(where: { $0.id == newPID }) {
                        inspectedProjectID = newPID
                    }
                }
                .onChange(of: ws.agy.selectedProjectID) { _, newPID in
                    if !newPID.isEmpty, newPID != AgyStore.allProjectsID, ws.agy.projects.contains(where: { $0.id == newPID }) {
                        inspectedProjectID = newPID
                    }
                }
                .sheet(item: $previewTarget) { target in
                    MacFilePreviewSheet(server: server, agy: ws.agy, target: target)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后浏览文件树与项目")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    // MARK: 顶部切换栏（文件树 / 项目列表 — 苹果美学平滑分段胶囊）

    private var topHeader: some View {
        @Bindable var model = model
        return ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                AppleSegmentedControl(
                    options: RightCodingTab.allCases,
                    selection: $model.rightCodingTab,
                    compact: true,
                    icon: { $0 == .fileTree ? "list.bullet.indent" : "folder" },
                    title: { $0.rawValue }
                )

                Spacer(minLength: 4)

                if let server, let ws = workspace {
                    Button {
                        treeRefreshNonce = UUID()
                        Task { await ws.refreshWorkspace() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help("刷新项目与目录")

                    Button {
                        model.sheet = .newProject(server.id)
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .disabled(!server.isOnline)
                    .help("新建或关联项目目录")
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: Theme.topBarHeight)
    }

    // MARK: 1. 文件树面板

    @ViewBuilder
    private func fileTreePane(server: ServerEntry, workspace: MacHostWorkspaceStore) -> some View {
        let agy = workspace.agy
        let projects = allProjects(in: agy)
        if let project = resolvedProject(in: agy) {
            let activeRoot: String = {
                let picked = normalizedPath(selectedWorktreePath)
                if !picked.isEmpty, worktrees.contains(where: { normalizedPath($0.path) == picked }) {
                    return picked
                }
                if let selSID = model.codingSelection?.sessionID,
                   let sess = agy.sessions.first(where: { $0.id == selSID }) {
                    let sRepo = normalizedPath(sess.git_repo_root ?? "")
                    let pRepo = normalizedPath(project.git_repo_root ?? project.path)
                    if !sRepo.isEmpty && sRepo == pRepo {
                        let sWT = normalizedPath((sess.git_worktree?.isEmpty == false ? sess.git_worktree! : sess.cwd))
                        if !sWT.isEmpty { return sWT }
                    }
                }
                return normalizedPath(project.path)
            }()
            let activeWT = worktrees.first(where: { normalizedPath($0.path) == activeRoot })

            VStack(spacing: 0) {
                // 当前项目切换栏 + Git 状态
                HStack(spacing: 6) {
                    Menu {
                        ForEach(projects) { p in
                            Button {
                                inspectedProjectID = p.id
                                selectedWorktreePath = normalizedPath(p.path)
                            } label: {
                                if p.id == project.id {
                                    Label(p.name, systemImage: "checkmark")
                                } else {
                                    Text(p.name)
                                }
                            }
                        }
                        Divider()
                        Button {
                            model.sheet = .newProject(server.id)
                        } label: {
                            Label("关联项目文件夹…", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.fg2)
                            Text(project.name)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 25)
                        .background(Theme.segmentTrack, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)

                    if let branch = activeWT?.branch ?? project.branch, !branch.isEmpty {
                        if worktrees.count > 1 {
                            Menu {
                                ForEach(worktrees) { wt in
                                    let isCur = normalizedPath(wt.path) == activeRoot
                                    Button {
                                        selectedWorktreePath = normalizedPath(wt.path)
                                    } label: {
                                        let label = wt.is_main ? "\(wt.branch) · 主分支" : wt.branch
                                        if isCur {
                                            Label(label, systemImage: "checkmark")
                                        } else {
                                            Text(label)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 9))
                                    Text(branch)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .lineLimit(1)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .foregroundStyle(Theme.fg2)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2.5)
                                .background(Theme.s2, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .help("切换当前项目的 Git 分区")
                        } else {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 9))
                                Text(branch)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Theme.s2, in: Capsule())
                        }
                    }

                    Spacer(minLength: 2)

                    if let changed = activeWT?.changed_files ?? project.changed_files, changed > 0 {
                        Text("\(changed) 改动")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.warn)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.warnSoft, in: Capsule())
                    }

                    if server.config.isLocalHost, !activeRoot.isEmpty {
                        Button {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: activeRoot)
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

                // Git 分区快捷条（多 worktree 时直接展示可切换）
                if worktrees.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(worktrees) { wt in
                                let isSel = normalizedPath(wt.path) == activeRoot
                                Button {
                                    selectedWorktreePath = normalizedPath(wt.path)
                                } label: {
                                    HStack(spacing: 3.5) {
                                        Image(systemName: "arrow.triangle.branch")
                                            .font(.system(size: 9))
                                        Text(wt.branch)
                                            .font(.system(size: 10.5, weight: isSel ? .semibold : .regular, design: .monospaced))
                                            .lineLimit(1)
                                        if let c = wt.changed_files, c > 0 {
                                            Text("\(c)")
                                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(isSel ? Theme.onAccent.opacity(0.85) : Theme.fg4)
                                        }
                                    }
                                    .foregroundStyle(isSel ? Theme.onAccent : Theme.fg2)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(isSel ? Theme.accent : Theme.s2, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: isSel ? 0 : 0.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    .padding(.bottom, 6)
                }

                // 树内快速过滤
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg4)
                    TextField("过滤文件名…", text: $searchText)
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
                .padding(.horizontal, 10)
                .padding(.bottom, 7)

                Rectangle().fill(Theme.line).frame(height: 0.5)

                ScrollView {
                    MacLiveProjectTreeView(
                        workspace: workspace,
                        projectID: project.id.hasPrefix("cwd:") ? "" : project.id,
                        rootPath: activeRoot,
                        filterText: searchText,
                        refreshNonce: treeRefreshNonce
                    ) { entry in
                        let rel = entry.path ?? entry.name
                        previewTarget = FilePreviewTarget(
                            projectID: project.id.hasPrefix("cwd:") ? "" : project.id,
                            projectName: project.name,
                            projectPath: activeRoot,
                            relativePath: rel,
                            fileName: entry.name
                        )
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
            }
            .task(id: "\(project.id)|\(treeRefreshNonce.uuidString)") {
                let fetched = await agy.loadWorktrees(
                    projectID: project.id.hasPrefix("cwd:") ? "" : project.id,
                    path: normalizedPath(project.path)
                )
                worktrees = fetched
            }
        } else {
            VStack(spacing: 9) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Theme.fg4)
                Text("还没有关联项目目录")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)
                Button("关联项目目录…") {
                    model.sheet = .newProject(server.id)
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                .disabled(!server.isOnline)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: 2. 项目列表面板

    private func projectListPane(server: ServerEntry, workspace: MacHostWorkspaceStore) -> some View {
        let agy = workspace.agy
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = allProjects(in: agy).filter { p in
            switch projectFilter {
            case .all: break
            case .dirty:
                if (p.changed_files ?? 0) == 0 { return false }
            case .linkedBots:
                if workspace.linkedBots(forProjectID: p.id).isEmpty { return false }
            }
            guard !q.isEmpty else { return true }
            return p.name.lowercased().contains(q)
                || p.path.lowercased().contains(q)
                || (p.branch?.lowercased().contains(q) ?? false)
        }

        return VStack(spacing: 0) {
            // 筛选条 + 搜索
            VStack(spacing: 7) {
                HStack(spacing: 4) {
                    AppleSegmentedControl(
                        options: MacProjectListFilter.allCases,
                        selection: $projectFilter,
                        compact: true,
                        title: { $0.rawValue }
                    )
                    Spacer()
                }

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
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text(agy.projects.isEmpty ? "还没有项目" : "没有匹配的项目")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                    if agy.projects.isEmpty {
                        Button("关联项目目录…") { model.sheet = .newProject(server.id) }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { proj in
                            MacProjectListCard(
                                server: server,
                                workspace: workspace,
                                project: proj,
                                isCurrent: resolvedProject(in: agy)?.id == proj.id,
                                onOpenTree: {
                                    inspectedProjectID = proj.id
                                    withAnimation(.snappy(duration: 0.16)) {
                                        model.rightCodingTab = .fileTree
                                    }
                                },
                                onNewSession: {
                                    Task {
                                        if let s = try? await agy.createSession(projectID: proj.id) {
                                            model.selectCodingSession(server: server, summary: s)
                                        }
                                    }
                                },
                                onRemove: {
                                    Task { try? await agy.deleteProject(proj, deleteFiles: false) }
                                }
                            )
                        }
                    }
                    .padding(8)
                }
            }
        }
    }
}

// MARK: - 单个项目卡片（同步 iOS ProjectsTabFeed：Git 分支 / 改动数 / 活跃 Agent / 关联 Bot）

@MainActor
private struct MacProjectListCard: View {
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    let project: AgyProject
    let isCurrent: Bool
    let onOpenTree: () -> Void
    let onNewSession: () -> Void
    let onRemove: () -> Void

    @State private var hovering = false
    @State private var showBotLinksPopover = false

    private var projSessions: [AgySessionSummary] {
        let normPath = project.path.trimmingCharacters(in: .whitespacesAndNewlines)
        let normRepo = (project.git_repo_root ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return workspace.agy.sessions.filter { s in
            if !project.id.hasPrefix("cwd:"), !s.project_id.isEmpty, s.project_id == project.id { return true }
            let sr = (s.git_repo_root ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !normRepo.isEmpty, !sr.isEmpty, sr == normRepo { return true }
            if !normPath.isEmpty, (s.cwd == normPath || sr == normPath) { return true }
            return false
        }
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
        let linkedBots = workspace.linkedBots(forProjectID: project.id)
        let changedCount = project.changed_files ?? 0

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 28, height: 28)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    if runningInProject {
                        Circle()
                            .fill(Theme.statusOnline)
                            .frame(width: 7.5, height: 7.5)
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

            HStack(spacing: 7) {
                if !activeAgentIDs.isEmpty {
                    HStack(spacing: 3.5) {
                        ForEach(activeAgentIDs.prefix(4), id: \.self) { aid in
                            AgentIcon(id: aid, size: 14)
                        }
                    }
                }

                if !project.id.hasPrefix("cwd:") {
                    if !activeAgentIDs.isEmpty && !linkedBots.isEmpty {
                        Rectangle().fill(Theme.line2).frame(width: 1, height: 10)
                    }

                    Button {
                        showBotLinksPopover.toggle()
                    } label: {
                        if !linkedBots.isEmpty {
                            HStack(spacing: 3) {
                                ForEach(linkedBots.prefix(3), id: \.profile.id) { item in
                                    BotAvatar(client: server.client, profile: item.profile, size: 15)
                                }
                            }
                        } else {
                            Label("关联 Bot", systemImage: "link")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.fg4)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("管理关联到此项目的 Bot（也会同步到下方关系网）")
                    .popover(isPresented: $showBotLinksPopover, arrowEdge: .leading) {
                        ProjectLinkedBotsPopover(workspace: workspace, project: project)
                    }
                }

                Spacer(minLength: 4)

                Text("\(projSessions.count) 对话")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg4)

                if hovering {
                    Button(action: onNewSession) {
                        Image(systemName: "plus.bubble")
                            .font(.system(size: 10.5))
                    }
                    .buttonStyle(IconButtonStyle(size: 18))
                    .help("在此项目新建 Coding 对话")
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isCurrent ? Theme.s3 : (hovering ? Theme.hover : Theme.s2.opacity(0.55)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isCurrent ? Theme.line2 : Theme.line, lineWidth: 0.6)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onOpenTree)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("查看文件树", action: onOpenTree)
            Button("新建 Coding 对话", action: onNewSession)
            if !project.id.hasPrefix("cwd:") {
                Button("管理关联 Bot…") { showBotLinksPopover = true }
            }
            if server.config.isLocalHost, !project.path.isEmpty {
                Button("在访达中打开") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
                }
            }
            if !project.id.hasPrefix("cwd:") && workspace.agy.projects.count > 1 {
                Divider()
                Button("移除项目关联", role: .destructive, action: onRemove)
            }
        }
    }
}

@MainActor
private struct ProjectLinkedBotsPopover: View {
    let workspace: MacHostWorkspaceStore
    let project: AgyProject
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("关联 Bot · \(project.name)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.fg)

            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Theme.danger)
            }

            if workspace.localBots.isEmpty {
                Text("当前主机暂无 Bot")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg4)
            } else {
                ForEach(workspace.localBots) { bot in
                    let linked = workspace.isBotLinked(bot.id, toProjectID: project.id)
                    HStack(spacing: 8) {
                        BotAvatar(client: workspace.client, profile: bot, size: 22)
                        Text(bot.name)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)
                        Spacer()
                        MonochromeSwitch(isOn: Binding(
                            get: { linked },
                            set: { val in
                                Task {
                                    do {
                                        try await workspace.setBotProjectLink(botID: bot.id, projectID: project.id, linked: val)
                                    } catch {
                                        self.error = error.localizedDescription
                                    }
                                }
                            }
                        ))
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 230)
    }
}

// MARK: - 真实可展开项目文件树（懒加载 + Git 状态角标 M/A/D）

@MainActor
struct MacLiveProjectTreeView: View {
    let workspace: MacHostWorkspaceStore
    let projectID: String
    var rootPath: String = ""
    let filterText: String
    let refreshNonce: UUID
    var onSelectFile: (AgyFileEntry) -> Void

    @State private var cache: [String: [AgyFileEntry]] = [:]
    @State private var expandedDirs: Set<String> = []
    @State private var loadingDirs: Set<String> = []
    @State private var loadError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if projectID.isEmpty && rootPath.isEmpty {
                Text("暂未绑定工作目录")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg4)
                    .padding(8)
            } else if let loadError, cache[""] == nil {
                Text(loadError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.danger)
                    .padding(8)
            } else if loadingDirs.contains("") && cache[""] == nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("读取目录中…").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                }
                .padding(8)
            } else if let roots = cache[""], roots.isEmpty {
                Text("项目目录为空")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg4)
                    .padding(8)
            } else if let roots = cache[""] {
                let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let visible = q.isEmpty ? roots : roots.filter { matchesFilter($0, query: q) }
                ForEach(visible) { entry in
                    nodeView(entry, depth: 0, query: q)
                }
            }
        }
        .task(id: "\(projectID)|\(rootPath)|\(refreshNonce.uuidString)") {
            expandedDirs = []
            loadError = nil
            if let cached = workspace.cachedFiles(projectID: projectID, rootPath: rootPath, dir: "") {
                cache = ["": cached]
            } else {
                cache = [:]
            }
            await loadDirectory("")
        }
    }

    private func matchesFilter(_ entry: AgyFileEntry, query: String) -> Bool {
        if entry.name.lowercased().contains(query) { return true }
        if entry.is_dir, let children = cache[entry.path ?? entry.name] {
            return children.contains { matchesFilter($0, query: query) }
        }
        return false
    }

    private func loadDirectory(_ dir: String) async {
        guard !projectID.isEmpty || !rootPath.isEmpty else { return }
        if cache[dir] == nil, let cached = workspace.cachedFiles(projectID: projectID, rootPath: rootPath, dir: dir) {
            cache[dir] = cached
        }
        loadingDirs.insert(dir)
        defer { loadingDirs.remove(dir) }
        do {
            let list = try await workspace.loadAndCacheFiles(projectID: projectID, rootPath: rootPath, dir: dir)
            cache[dir] = list
            loadError = nil
        } catch where error.isCancellation {
            return
        } catch {
            if dir.isEmpty && cache[""] == nil { loadError = error.localizedDescription }
        }
    }

    private func nodeView(_ entry: AgyFileEntry, depth: Int, query: String) -> AnyView {
        let relPath = entry.path ?? entry.name
        let isOpen = expandedDirs.contains(relPath)
        let isLoading = loadingDirs.contains(relPath) && cache[relPath] == nil

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                FileTreeRowButton(
                    entry: entry,
                    depth: depth,
                    isOpen: isOpen,
                    isLoading: isLoading
                ) {
                    if entry.is_dir {
                        withAnimation(.snappy(duration: 0.16)) {
                            if isOpen { expandedDirs.remove(relPath) }
                            else { expandedDirs.insert(relPath) }
                        }
                        if !isOpen {
                            Task { await loadDirectory(relPath) }
                        }
                    } else {
                        onSelectFile(entry)
                    }
                }

                if entry.is_dir && isOpen, let children = cache[relPath] {
                    let visibleChildren = query.isEmpty ? children : children.filter { matchesFilter($0, query: query) }
                    ForEach(visibleChildren) { child in
                        nodeView(child, depth: depth + 1, query: query)
                    }
                }
            }
        )
    }
}

@MainActor
private struct FileTreeRowButton: View {
    let entry: AgyFileEntry
    let depth: Int
    let isOpen: Bool
    let isLoading: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if entry.is_dir {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.fg4)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 10)
                    Image(systemName: isOpen ? "folder.fill" : "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg2)
                } else {
                    Color.clear.frame(width: 10)
                    Image(systemName: fileSymbol(for: entry.name))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fg3)
                }

                Text(entry.name)
                    .font(.system(size: 12, design: entry.is_dir ? .default : .monospaced))
                    .foregroundStyle(entry.is_dir ? Theme.fg : Theme.fg2)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isLoading {
                    ProgressView().controlSize(.mini)
                } else if let mark = entry.git_status, !mark.isEmpty {
                    Text(mark)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(gitStatusColor(mark))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 0.5)
                        .background(gitStatusColor(mark).opacity(0.14), in: Capsule())
                } else if hovering, !entry.is_dir, let sz = entry.size {
                    Text(Fmt.size(sz))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                }
            }
            .padding(.leading, CGFloat(depth) * 13 + 5)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? Theme.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private func fileSymbol(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift", "go", "ts", "tsx", "js", "jsx", "py", "rs", "c", "h", "kt", "java":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "rst":
            return "doc.plaintext"
        case "json", "yaml", "yml", "toml", "plist", "xml":
            return "curlybraces"
        case "png", "jpg", "jpeg", "webp", "svg", "gif":
            return "photo"
        case "sh", "zsh", "bash":
            return "terminal"
        default:
            return "doc"
        }
    }

    private func gitStatusColor(_ mark: String) -> Color {
        if mark.contains("M") { return Theme.warn }
        if mark.contains("A") || mark.contains("?") { return Theme.statusOnline }
        if mark.contains("D") { return Theme.danger }
        return Theme.fg3
    }
}

// MARK: - 文件快速预览弹窗

struct FilePreviewTarget: Identifiable, Hashable {
    let projectID: String
    let projectName: String
    let projectPath: String
    let relativePath: String
    let fileName: String
    var id: String { "\(projectID)|\(relativePath)" }
}

@MainActor
struct MacFilePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let server: ServerEntry
    let agy: AgyStore
    let target: FilePreviewTarget

    @State private var content: String?
    @State private var binaryNote: String?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(target.fileName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                    Text("\(target.projectName)/\(target.relativePath)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if let content {
                    Button {
                        copy(content)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                }
                if server.config.isLocalHost, !target.projectPath.isEmpty {
                    Button("用默认应用打开") {
                        let full = (target.projectPath as NSString).appendingPathComponent(target.relativePath)
                        NSWorkspace.shared.open(URL(fileURLWithPath: full))
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                }
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Theme.s1)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            Group {
                if loading {
                    ProgressView("读取文件…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let binaryNote {
                    Text(binaryNote)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg3)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let content {
                    ScrollView([.vertical, .horizontal]) {
                        Text(content)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.fg)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .background(Theme.code)
                }
            }
        }
        .frame(width: 680, height: 520)
        .task(id: target.id) {
            loading = true
            error = nil
            binaryNote = nil
            do {
                let data = try await agy.readFile(projectID: target.projectID, rootPath: target.projectPath, path: target.relativePath)
                if data.count > 1_000_000 {
                    binaryNote = "文件较大（\(Fmt.size(data.count))），请使用默认应用打开查看"
                } else if let str = String(data: data, encoding: .utf8) {
                    content = str
                } else {
                    binaryNote = "二进制文件（\(Fmt.size(data.count))），无法以文本预览"
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}
