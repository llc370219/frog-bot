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

    private var filteredProjects: [AgyProject] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return agy.projects.filter { p in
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
        let projSessions = agy.sessions.filter { $0.project_id == proj.id }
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
            if agy.projects.count > 1 {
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

    @State private var showingNewSession = false
    @State private var actionError: String?

    private var workspace: HostWorkspaceStore { model.workspace(for: server) }

    private var project: AgyProject {
        workspace.agy.projects.first(where: { $0.id == projectID })
            ?? AgyProject(id: projectID, name: "项目", path: "", managed: false)
    }

    private var projectSessions: [AgySessionSummary] {
        workspace.agy.sessions.filter { $0.project_id == projectID }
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
                        projectTreeSection
                        linkedBotsSection
                        codingSessionsSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
                .refreshable {
                    await workspace.refreshWorkspace()
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePop()
        .sheet(isPresented: $showingNewSession) {
            NewCodingSessionSheet(workspace: workspace, initialProjectID: projectID, initialAgentID: nil) { created in
                path.append(.agyChat(server: server.id, sessionID: created.id, projectID: created.project_id, title: created.title))
            }
        }
        .task(id: projectID) {
            await workspace.refreshWorkspace()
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

    private var projectTreeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("项目树")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 4)

            LiveProjectTreeView(workspace: workspace, projectID: projectID) { entry in
                let rel = entry.path ?? entry.name
                FilePreview.shared.openProjectFile(agy: workspace.agy, projectID: projectID, path: rel, name: entry.name)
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
            HStack {
                Text("Coding 对话")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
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
            } else {
                VStack(spacing: 0) {
                    ForEach(projectSessions) { sess in
                        let aid = (sess.agent ?? "agy").lowercased()
                        Button {
                            Haptics.tap()
                            path.append(.agyChat(server: server.id, sessionID: sess.id, projectID: sess.project_id, title: sess.title))
                        } label: {
                            HStack(spacing: 10) {
                                AgentIcon(id: aid.isEmpty ? "agy" : aid, size: 22)
                                Text(sess.title.isEmpty ? "新对话" : sess.title)
                                    .font(.system(size: 14.5))
                                    .foregroundStyle(Theme.fg)
                                    .lineLimit(1)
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
}
