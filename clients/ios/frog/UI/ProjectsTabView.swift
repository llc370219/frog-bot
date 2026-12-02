import SwiftUI

// MARK: - 项目筛选条件

enum ProjectListFilter: String, CaseIterable, Hashable {
    case all = "全部项目"
    case dirty = "有未提交改动"
    case linkedBots = "已关联 Bot"
}

// MARK: - 项目列表主视图（直连 AgyStore + HostWorkspaceStore 真实接口）

struct ProjectsTabFeed: View {
    let server: ServerEntry
    let workspace: HostWorkspaceStore
    let searchText: String
    let filter: ProjectListFilter
    @Binding var path: [Nav]
    var onRequestAddProject: () -> Void

    @State private var actionError: String?

    private var agy: AgyStore { workspace.agy }

    private func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func sessionsForProject(_ proj: AgyProject) -> [AgySessionSummary] {
        let normPath = normalizedPath(proj.path)
        let normRepo = normalizedPath(proj.git_repo_root ?? "")
        return agy.sessions.filter { s in
            let sRepo = normalizedPath(s.git_repo_root ?? "")
            let sCwd = normalizedPath(s.cwd)
            if !proj.id.hasPrefix("cwd:"), !s.project_id.isEmpty, s.project_id == proj.id { return true }
            if !normRepo.isEmpty, !sRepo.isEmpty, sRepo == normRepo { return true }
            if !normPath.isEmpty, (sCwd == normPath || sRepo == normPath) { return true }
            return false
        }
    }

    /// 汇总已登记项目 + 宿主机发现的 Git 仓库/会话项目（与 Coding 列表一致）
    private var allProjects: [AgyProject] {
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
            guard !key.isEmpty, !knownKeys.contains(key) else { continue }
            // 忽略 Bot 内部 data/brain 目录
            if key.hasSuffix("/data/brain") { continue }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(s)
        }
        for key in order {
            guard let list = buckets[key], !list.isEmpty else { continue }
            let branch: String? = {
                if let mainS = list.first(where: { normalizedPath($0.cwd) == key && !($0.git_branch ?? "").isEmpty }) {
                    return mainS.git_branch
                }
                return list.first(where: { !($0.git_branch ?? "").isEmpty })?.git_branch
            }()
            let repoRoot = list.first(where: { !($0.git_repo_root ?? "").isEmpty })?.git_repo_root
            result.append(
                AgyProject(
                    id: "cwd:\(key)",
                    name: Fmt.base(key),
                    path: key,
                    managed: false,
                    branch: branch,
                    git_repo_root: repoRoot
                )
            )
        }
        return result
    }

    private var filteredProjects: [AgyProject] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allProjects.filter { p in
            switch filter {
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
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let err = actionError ?? agy.error {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                }

                let list = filteredProjects
                if agy.loading && agy.projects.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }.padding(.top, 80)
                } else if list.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "folder")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Theme.fg4)
                        Text(agy.projects.isEmpty ? "还没有关联项目文件夹" : "没有匹配的项目")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                        if agy.projects.isEmpty {
                            Button("添加项目文件夹") {
                                Haptics.tap()
                                onRequestAddProject()
                            }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 96)
                } else {
                    rowDivider
                    ForEach(list) { proj in
                        projectRow(proj)
                        rowDivider
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await workspace.refreshWorkspace()
        }
        .task(id: server.id) {
            await workspace.refreshWorkspace()
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 0.5)
            .padding(.horizontal, 18)
    }

    private func projectRow(_ proj: AgyProject) -> some View {
        let projSessions = sessionsForProject(proj)
        let runningInProject = projSessions.contains(where: \.busy)
        let activeAgentIDs: [String] = {
            var seen = Set<String>()
            var out: [String] = []
            for s in projSessions {
                let aid = (s.agent ?? "agy").lowercased()
                let key = aid.isEmpty ? "agy" : aid
                if seen.insert(key).inserted { out.append(key) }
            }
            return out
        }()
        let linkedBots = workspace.linkedBots(forProjectID: proj.id)
        let latestTime: String = {
            if let first = projSessions.first { return Fmt.chatListTime(Stamp.ms(first.updated_at)) }
            if let created = proj.created_at { return Fmt.chatListTime(Stamp.ms(created)) }
            return ""
        }()
        let changedCount = proj.changed_files ?? 0

        let hasBottomMeta = !activeAgentIDs.isEmpty || !linkedBots.isEmpty || !projSessions.isEmpty

        return Button {
            Haptics.tap()
            path.append(.projectDetail(server: server.id, projectID: proj.id))
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 11) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 36, height: 36)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        if runningInProject {
                            Circle()
                                .fill(Theme.statusOnline)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 1.8))
                                .offset(x: 1, y: 1)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(proj.name)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)

                            if let branch = proj.branch, !branch.isEmpty {
                                Text(branch)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.fg3)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 1.5)
                                    .background(Theme.s2, in: Capsule())
                            }
                        }

                        Text(proj.path)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    VStack(alignment: .trailing, spacing: 4) {
                        if !latestTime.isEmpty {
                            Text(latestTime)
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(Theme.fg4)
                        }
                        if changedCount > 0 {
                            Text("\(changedCount) 处改动")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                        }
                    }

                    if !hasBottomMeta {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .padding(.leading, 2)
                    }
                }

                if hasBottomMeta {
                    HStack(spacing: 10) {
                        if !activeAgentIDs.isEmpty {
                            HStack(spacing: 5) {
                                ForEach(activeAgentIDs.prefix(5), id: \.self) { aid in
                                    AgentIcon(id: aid, size: 18)
                                }
                            }
                        }

                        if !activeAgentIDs.isEmpty && !linkedBots.isEmpty {
                            Rectangle()
                                .fill(Theme.line2)
                                .frame(width: 1, height: 12)
                        }

                        if !linkedBots.isEmpty {
                            HStack(spacing: 4) {
                                ForEach(linkedBots.prefix(4), id: \.profile.id) { item in
                                    BotAvatar(client: server.client, profile: item.profile, size: 20)
                                }
                            }
                        }

                        Spacer()

                        if !projSessions.isEmpty {
                            Text("\(projSessions.count) 条对话")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg3)
                        }

                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            Button {
                path.append(.projectDetail(server: server.id, projectID: proj.id))
            } label: { Label("打开项目详情", systemImage: "folder") }
            if !proj.id.hasPrefix("cwd:") && agy.projects.count > 1 {
                Divider()
                Button(role: .destructive) {
                    Task {
                        do { try await agy.deleteProject(proj, deleteFiles: false) }
                        catch { actionError = error.localizedDescription }
                    }
                } label: { Label("从列表移除", systemImage: "trash") }
            }
        }
    }
}

// MARK: - 项目详情页（真实工作区状态 + 真实项目树 QuickLook 预览 + 关联 Bot 持久化开关 + 同项目 Coding 对话）

struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    let projectID: String
    @Binding var path: [Nav]

    private struct ProjectBranchGroup: Identifiable {
        let id: String
        let branchName: String
        let worktreePath: String
        let isMain: Bool
        let sessions: [AgySessionSummary]
    }

    @State private var showingNewSession = false
    @State private var actionError: String?
    @State private var worktrees: [AgyGitWorktree] = []
    @State private var selectedWorktreePath: String = ""
    @State private var groupSessionsByBranch = false
    @State private var collapsedBranches: Set<String> = []

    private var workspace: HostWorkspaceStore { model.workspace(for: server) }

    private func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private var isSyntheticCwdProject: Bool { projectID.hasPrefix("cwd:") }

    private var project: AgyProject {
        if let found = workspace.agy.projects.first(where: { $0.id == projectID }) {
            return found
        }
        if isSyntheticCwdProject {
            let cwd = normalizedPath(String(projectID.dropFirst(4)))
            let matched = workspace.agy.sessions.filter {
                normalizedPath($0.git_repo_root ?? "") == cwd || normalizedPath($0.cwd) == cwd
            }
            let branch = matched.first(where: { normalizedPath($0.cwd) == cwd && !($0.git_branch ?? "").isEmpty })?.git_branch
                ?? matched.first(where: { !($0.git_branch ?? "").isEmpty })?.git_branch
            let repoRoot = matched.first(where: { !($0.git_repo_root ?? "").isEmpty })?.git_repo_root
            return AgyProject(
                id: projectID,
                name: Fmt.base(cwd),
                path: cwd,
                managed: false,
                branch: branch,
                git_repo_root: repoRoot
            )
        }
        return AgyProject(id: projectID, name: "项目", path: "", managed: false)
    }

    private var activeTreeRoot: String {
        let picked = normalizedPath(selectedWorktreePath)
        if !picked.isEmpty { return picked }
        return normalizedPath(project.path)
    }

    private var projectSessions: [AgySessionSummary] {
        let normPath = normalizedPath(project.path)
        let normRepo = normalizedPath(project.git_repo_root ?? "")
        return workspace.agy.sessions.filter { s in
            let sRepo = normalizedPath(s.git_repo_root ?? "")
            let sCwd = normalizedPath(s.cwd)
            if !isSyntheticCwdProject, !s.project_id.isEmpty, s.project_id == projectID { return true }
            if !normRepo.isEmpty, !sRepo.isEmpty, sRepo == normRepo { return true }
            if !normPath.isEmpty, (sCwd == normPath || sRepo == normPath) { return true }
            return false
        }
        .sorted { $0.updated_at > $1.updated_at }
    }

    private var sessionBranchGroups: [ProjectBranchGroup] {
        let repoKey = normalizedPath(project.git_repo_root ?? project.path)
        var buckets: [String: (branch: String, wtPath: String, isMain: Bool, items: [AgySessionSummary])] = [:]
        var order: [String] = []
        for s in projectSessions {
            let wtPath = normalizedPath((s.git_worktree?.isEmpty == false ? s.git_worktree! : s.cwd))
            let branch = (s.git_branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = !wtPath.isEmpty ? wtPath : (!branch.isEmpty ? "branch:\(branch)" : "__default__")
            let label = !branch.isEmpty ? branch : (!wtPath.isEmpty ? Fmt.base(wtPath) : "默认")
            let isMain = (!repoKey.isEmpty && wtPath == repoKey) || branch == "main" || branch == "master"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (branch: label, wtPath: wtPath, isMain: isMain, items: [])
            }
            buckets[key]?.items.append(s)
        }
        return order.compactMap { k in
            guard let b = buckets[k], !b.items.isEmpty else { return nil }
            return ProjectBranchGroup(id: k, branchName: b.branch, worktreePath: b.wtPath, isMain: b.isMain, sessions: b.items.sorted { $0.updated_at > $1.updated_at })
        }.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            return (a.sessions.first?.updated_at ?? "") > (b.sessions.first?.updated_at ?? "")
        }
    }

    private var hasSessionBranches: Bool {
        sessionBranchGroups.count > 1 || sessionBranchGroups.contains(where: { !$0.isMain && !$0.branchName.isEmpty })
    }

    var body: some View {
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let actionError {
                            Text(actionError)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.danger)
                        }
                        workspaceSummaryCard
                        if !worktrees.isEmpty {
                            gitWorktreesSection
                        }
                        projectTreeSection
                        if !isSyntheticCwdProject {
                            linkedBotsSection
                        }
                        codingSessionsSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    await refreshProjectDetail()
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePop()
        .sheet(isPresented: $showingNewSession) {
            let targetPID = activeTreeRoot.isEmpty ? projectID : (isSyntheticCwdProject || activeTreeRoot != normalizedPath(project.path) ? "cwd:\(activeTreeRoot)" : projectID)
            NewCodingSessionSheet(workspace: workspace, initialProjectID: targetPID, initialAgentID: nil) { created in
                path.append(.agyChat(server: server.id, sessionID: created.id, projectID: created.project_id, title: created.title))
            }
        }
        .task(id: projectID) {
            await refreshProjectDetail()
        }
    }

    private func refreshProjectDetail() async {
        await workspace.refreshWorkspace()
        let root = normalizedPath(project.path)
        let fetched = await workspace.agy.loadWorktrees(projectID: isSyntheticCwdProject ? "" : projectID, path: root)
        worktrees = fetched
        if selectedWorktreePath.isEmpty, let first = fetched.first {
            selectedWorktreePath = normalizedPath(first.path)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                if !path.isEmpty { path.removeLast() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.fg2)
                Text(project.name)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 15)
            .frame(height: 44)
            .glassControl(shape: .capsule, elevated: false)

            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                showingNewSession = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("在该项目新建 Coding 对话")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var workspaceSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(project.path)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.fg2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                if let branch = project.branch, !branch.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 10.5))
                        Text(branch)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.s3, in: Capsule())
                }
            }

            HStack(spacing: 12) {
                if let count = project.changed_files, count > 0 {
                    Text(project.diff_summary ?? "\(count) 个未提交变更")
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Theme.fg3)
                } else {
                    Text(project.branch == nil ? (project.managed ? "托管工作区" : "本机目录") : "工作区干净")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg4)
                }
                Spacer()
                Text("\(projectSessions.count) 条对话")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg4)
            }
        }
        .padding(14)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }

    private var gitWorktreesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Git 分区")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                Text("\(worktrees.count)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(worktrees.enumerated()), id: \.element.id) { idx, wt in
                    let isSelected = normalizedPath(wt.path) == activeTreeRoot
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.18)) {
                            selectedWorktreePath = normalizedPath(wt.path)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(isSelected ? Theme.fg : Theme.fg3)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(wt.branch)
                                        .font(.system(size: 14, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(isSelected ? Theme.fg : Theme.fg2)
                                        .lineLimit(1)
                                    if wt.is_main {
                                        Text("主分支")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(Theme.fg3)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Theme.s3, in: Capsule())
                                    }
                                }
                                Text(wt.path)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.fg4)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 4)

                            if let changed = wt.changed_files, changed > 0 {
                                Text("\(changed) 处改动")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                            }

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(Theme.fg)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < worktrees.count - 1 {
                        Divider().overlay(Theme.line).padding(.leading, 46)
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var projectTreeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("项目树")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                if let activeWT = worktrees.first(where: { normalizedPath($0.path) == activeTreeRoot }) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9.5))
                        Text(activeWT.branch)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.fg4)
                }
            }
            .padding(.horizontal, 4)

            LiveProjectTreeView(workspace: workspace, projectID: isSyntheticCwdProject ? "" : projectID, rootPath: activeTreeRoot) { entry in
                let rel = entry.path ?? entry.name
                FilePreview.shared.openProjectFile(agy: workspace.agy, projectID: isSyntheticCwdProject ? "" : projectID, rootPath: activeTreeRoot, path: rel, name: entry.name)
            }
            .padding(10)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var linkedBotsSection: some View {
        let bots = workspace.localBots

        return VStack(alignment: .leading, spacing: 8) {
            Text("关联 Bot")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if bots.isEmpty {
                    Text("当前主机暂无 Bot")
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.fg3)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(bots) { bot in
                        let isLinked = workspace.isBotLinked(bot.id, toProjectID: projectID)
                        let ref = BotRef(server: server.id, device: "local", bot: bot.id)
                        HStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                path.append(.chat(ref))
                            } label: {
                                HStack(spacing: 10) {
                                    BotAvatar(client: server.client, profile: bot, size: 30)
                                    Text(bot.name)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(Theme.fg)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { isLinked },
                                    set: { val in
                                        Task {
                                            do { try await workspace.setBotProjectLink(botID: bot.id, projectID: projectID, linked: val) }
                                            catch { actionError = error.localizedDescription }
                                        }
                                    }
                                )
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9.5)

                        if bot.id != bots.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 54)
                        }
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var codingSessionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Coding 对话")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                if hasSessionBranches {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) {
                            groupSessionsByBranch.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(groupSessionsByBranch ? Theme.onAccent : Theme.fg3)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(groupSessionsByBranch ? Theme.accent : Theme.s2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("按 Git 分区展开对话")
                }
                Spacer()
                Button("新建") {
                    Haptics.tap()
                    showingNewSession = true
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.fg2)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if projectSessions.isEmpty {
                Text("暂无对话，点右上角 + 开始")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.fg4)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if groupSessionsByBranch && hasSessionBranches {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(sessionBranchGroups) { bg in
                        let isOpen = !collapsedBranches.contains(bg.id)
                        VStack(spacing: 0) {
                            Button {
                                Haptics.tap()
                                withAnimation(.snappy(duration: 0.18)) {
                                    if isOpen { collapsedBranches.insert(bg.id) }
                                    else { collapsedBranches.remove(bg.id) }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Theme.fg4)
                                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                                        .frame(width: 12)
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Theme.fg2)
                                    Text(bg.branchName)
                                        .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.fg)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(bg.sessions.count)")
                                        .font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(Theme.fg4)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10.5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isOpen {
                                Divider().overlay(Theme.line)
                                ForEach(bg.sessions) { sess in
                                    projectSessionRow(sess, showBranchBadge: false)
                                    if sess.id != bg.sessions.last?.id {
                                        Divider().overlay(Theme.line).padding(.leading, 46)
                                    }
                                }
                            }
                        }
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(projectSessions) { sess in
                        projectSessionRow(sess, showBranchBadge: hasSessionBranches)
                        if sess.id != projectSessions.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 46)
                        }
                    }
                }
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }
        }
    }

    private func projectSessionRow(_ sess: AgySessionSummary, showBranchBadge: Bool) -> some View {
        let aid = (sess.agent ?? "agy").lowercased()
        let branch = (sess.git_branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            Haptics.tap()
            path.append(.agyChat(server: server.id, sessionID: sess.id, projectID: sess.project_id, title: sess.title))
        } label: {
            HStack(spacing: 10) {
                AgentIcon(id: aid.isEmpty ? "agy" : aid, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sess.title.isEmpty ? "新对话" : sess.title)
                        .font(.system(size: 14.5))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if showBranchBadge && !branch.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9))
                            Text(branch)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.fg4)
                    }
                }
                Spacer()
                Text(Fmt.chatListTime(Stamp.ms(sess.updated_at)))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
