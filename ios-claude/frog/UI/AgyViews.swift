import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Coding 模式筛选与思考深度选项

enum CodingStatusFilter: String, CaseIterable, Hashable {
    case all = "全部对话"
    case running = "运行中"
    case waiting = "待确认"
}

enum CodingThinkingDepth: String, CaseIterable, Hashable {
    case off
    case low
    case medium
    case high

    var label: String {
        switch self {
        case .off: return "关闭"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }

    static func from(_ raw: String) -> CodingThinkingDepth {
        CodingThinkingDepth(rawValue: raw.lowercased()) ?? .medium
    }
}

enum CodingAgentMeta {
    static let orderedIDs = ["agy", "claude", "codex", "gemini", "opencode", "grok", "pi"]

    static func displayName(_ id: String, fallback: String? = nil) -> String {
        if let fallback, !fallback.isEmpty { return fallback }
        switch id.lowercased() {
        case "agy", "antigravity": return "Antigravity"
        case "claude": return "Claude Code"
        case "codex": return "Codex"
        case "gemini": return "Gemini CLI"
        case "opencode": return "OpenCode"
        case "grok": return "Grok CLI"
        case "pi": return "Pi"
        default: return id.capitalized
        }
    }

    static func supportsFastMode(_ id: String) -> Bool {
        switch id.lowercased() {
        case "agy", "antigravity", "claude", "codex", "grok": return true
        default: return false
        }
    }
}

// MARK: - Coding 模式主列表（三级树状层级：项目文件夹 → CLI Agent（官方 Logo）→ 独立对话记录）

struct CodingTabFeed: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    let workspace: HostWorkspaceStore
    let searchText: String
    let agentFilter: String?
    let statusFilter: CodingStatusFilter
    @Binding var path: [Nav]
    var onRequestNewSession: (_ projectID: String?, _ agentID: String?) -> Void

    @State private var collapsedProjects: Set<String> = []
    @State private var collapsedAgentGroups: Set<String> = []
    @State private var actionError: String?

    private var agy: AgyStore { workspace.agy }

    private func normalizedAgent(_ s: AgySessionSummary) -> String {
        let raw = (s.agent ?? "agy").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw.isEmpty ? "agy" : raw
    }

    private func filteredSessions(for projectID: String) -> [AgySessionSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return agy.sessions.filter { s in
            guard s.project_id == projectID else { return false }
            let ag = normalizedAgent(s)
            if let agentFilter, !agentFilter.isEmpty, ag != agentFilter.lowercased() {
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
        }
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

    private var visibleProjects: [(project: AgyProject, sessions: [AgySessionSummary])] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return agy.projects.compactMap { proj in
            let list = filteredSessions(for: proj.id)
            let projectMatches = q.isEmpty
                || proj.name.lowercased().contains(q)
                || proj.path.lowercased().contains(q)
                || (proj.branch?.lowercased().contains(q) ?? false)
            if list.isEmpty && (agentFilter != nil || statusFilter != .all || !projectMatches) {
                return nil
            }
            return (proj, list)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                serverBanner

                if let st = agy.status, !st.installed {
                    HStack(spacing: 10) {
                        Image(systemName: "terminal")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.fg2)
                        Text(st.error ?? "主机尚未检测到 Coding CLI")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg2)
                            .lineLimit(2)
                        Spacer()
                        Button("CLI 登录") {
                            Haptics.tap()
                            path.append(.cliAuth(server.id))
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.accent, in: Capsule())
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                }

                if let err = actionError ?? agy.error {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, 4)
                }

                let groups = visibleProjects
                if agy.loading && agy.projects.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .padding(.top, 80)
                } else if groups.isEmpty {
                    emptyState
                } else {
                    ForEach(groups, id: \.project.id) { group in
                        projectSection(project: group.project, sessions: group.sessions)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await agy.loadAll()
        }
        .task(id: server.id) {
            await workspace.refreshWorkspace()
        }
    }

    @ViewBuilder
    private var serverBanner: some View {
        if server.status == .needsLogin {
            Button { model.sheet = .login(server.id) } label: {
                Label("「\(server.name)」授权已过期，点击重新登录", systemImage: "person.badge.key.fill")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.warnSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        } else if case .offline(let why) = server.status {
            VStack(alignment: .leading, spacing: 3) {
                Label("连不上「\(server.name)」", systemImage: "wifi.exclamationmark")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text(why).font(.system(size: 12)).foregroundStyle(Theme.fg3).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: 一级：项目文件夹

    private func projectSection(project: AgyProject, sessions: [AgySessionSummary]) -> some View {
        let isExpanded = !collapsedProjects.contains(project.id)
        let agentGroups = groupedAgents(for: sessions)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.22)) {
                        if isExpanded { collapsedProjects.insert(project.id) }
                        else { collapsedProjects.remove(project.id) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                            .frame(width: 14)

                        Image(systemName: isExpanded ? "folder.fill" : "folder")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.fg2)

                        Text(project.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)

                        if let branch = project.branch, !branch.isEmpty {
                            Text(branch)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Theme.s2, in: Capsule())
                        }

                        Text("\(sessions.count)")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.fg4)

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    onRequestNewSession(project.id, nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 28, height: 28)
                        .background(Theme.s2, in: Circle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("在 \(project.name) 新建 Coding 对话")
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)

            if isExpanded {
                if agentGroups.isEmpty {
                    Button {
                        Haptics.tap()
                        onRequestNewSession(project.id, nil)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "plus.bubble")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.fg4)
                            Text("在 \(project.name) 开始新对话")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.fg3)
                        }
                        .padding(.leading, 28)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(agentGroups, id: \.agentID) { ag in
                            agentGroupView(projectID: project.id, agentID: ag.agentID, sessions: ag.items)
                        }
                    }
                    .padding(.leading, 10)
                }
            }
        }
    }

    // MARK: 二级：CLI Agent 分组（官方 Logo）

    private func agentGroupView(projectID: String, agentID: String, sessions: [AgySessionSummary]) -> some View {
        let groupKey = "\(projectID)|\(agentID)"
        let isExpanded = !collapsedAgentGroups.contains(groupKey)
        let displayName = CodingAgentMeta.displayName(agentID, fallback: sessions.first?.agent_name)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.2)) {
                        if isExpanded { collapsedAgentGroups.insert(groupKey) }
                        else { collapsedAgentGroups.remove(groupKey) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        AgentIcon(id: agentID, size: 20)

                        Text(displayName)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                            .lineLimit(1)

                        Text("\(sessions.count)")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    onRequestNewSession(projectID, agentID)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)

            if isExpanded {
                VStack(spacing: 3) {
                    ForEach(sessions) { sess in
                        sessionRow(sess)
                    }
                }
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(width: 1)
                        .padding(.leading, 15)
                        .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: 三级：单条对话记录

    private func sessionRow(_ sess: AgySessionSummary) -> some View {
        let isWaiting = sess.pending_permissions > 0
        let isHighlighted = sess.busy || isWaiting
        let timeStr = Fmt.chatListTime(Stamp.ms(sess.updated_at))

        return Button {
            Haptics.tap()
            path.append(.agyChat(server: server.id, sessionID: sess.id, projectID: sess.project_id, title: sess.title))
        } label: {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 7) {
                    if sess.busy {
                        Spinner(size: 10, tint: Theme.fg).frame(width: 10, height: 10)
                    } else if isWaiting {
                        Circle().fill(Theme.warnDot).frame(width: 7, height: 7).frame(width: 10, height: 10)
                    } else {
                        Circle().fill(Theme.fg4.opacity(0.45)).frame(width: 6, height: 6).frame(width: 10, height: 10)
                    }

                    Text(sess.title.isEmpty ? "新对话" : sess.title)
                        .font(.system(size: 14.5, weight: isHighlighted ? .semibold : .regular))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if isWaiting {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.warn)
                    }

                    Text(timeStr)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                }

                if isWaiting {
                    Text("\(sess.pending_permissions) 个操作等待确认")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.warn)
                        .lineLimit(1)
                        .padding(.leading, 17)
                } else if sess.busy {
                    Text("正在工作区执行…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)
                        .padding(.leading, 17)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isHighlighted ? 10 : 8.5)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isHighlighted ? Theme.s2 : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isHighlighted ? Theme.line : Color.clear, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(CodingRowPressStyle())
        .contextMenu {
            Button {
                path.append(.agyChat(server: server.id, sessionID: sess.id, projectID: sess.project_id, title: sess.title))
            } label: {
                Label("打开对话", systemImage: "arrow.up.right")
            }
            Divider()
            Button(role: .destructive) {
                Task {
                    do { try await agy.deleteSession(sess.id) }
                    catch { actionError = error.localizedDescription }
                }
            } label: {
                Label("删除对话", systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.fg4)
            Text(agy.projects.isEmpty ? "还没有关联项目文件夹" : "没有匹配的 Coding 对话")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.fg3)
            if agy.projects.isEmpty {
                Button("去项目页添加文件夹") {
                    Haptics.tap()
                    onRequestNewSession(nil, nil)
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
    }
}

private struct CodingRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(configuration.isPressed ? Theme.s2.opacity(0.85) : Color.clear)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 兼容旧路由 .agy(serverID)

struct AgyHomeView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    @Binding var path: [Nav]
    @State private var showingNewSession = false
    @State private var targetProjectID: String?
    @State private var targetAgentID: String?

    var body: some View {
        let workspace = model.workspace(for: server)
        CodingTabFeed(
            server: server,
            workspace: workspace,
            searchText: "",
            agentFilter: nil,
            statusFilter: .all,
            path: $path
        ) { pid, aid in
            targetProjectID = pid
            targetAgentID = aid
            showingNewSession = true
        }
        .background(Theme.homeCanvas.ignoresSafeArea())
        .navigationTitle("Coding")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingNewSession) {
            NewCodingSessionSheet(workspace: workspace, initialProjectID: targetProjectID, initialAgentID: targetAgentID) { created in
                path.append(.agyChat(server: server.id, sessionID: created.id, projectID: created.project_id, title: created.title))
            }
        }
    }
}

// MARK: - 新建 Coding 对话表单（选真实项目 + 选官方 Logo Agent）

struct NewCodingSessionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: HostWorkspaceStore
    @State private var selectedProjectID: String
    @State private var selectedAgentID: String
    @State private var titleText = ""
    @State private var creating = false
    @State private var error: String?

    var onCreated: (AgySessionSummary) -> Void

    init(workspace: HostWorkspaceStore, initialProjectID: String?, initialAgentID: String?, onCreated: @escaping (AgySessionSummary) -> Void) {
        self.workspace = workspace
        let projs = workspace.agy.projects
        let defaultProj = initialProjectID ?? projs.first?.id ?? ""
        let defaultAg = initialAgentID ?? workspace.agy.activeAgentID
        self._selectedProjectID = State(initialValue: defaultProj)
        self._selectedAgentID = State(initialValue: defaultAg)
        self.onCreated = onCreated
    }

    private var agentOptions: [AgyAgentCLI] {
        let live = workspace.agy.status?.agents ?? []
        if !live.isEmpty {
            return live.sorted { a, b in
                if a.installed != b.installed { return a.installed }
                return false
            }
        }
        return CodingAgentMeta.orderedIDs.map {
            AgyAgentCLI(id: $0, name: CodingAgentMeta.displayName($0), installed: true)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let error {
                        Text(error)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.danger)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("项目文件夹")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        VStack(spacing: 0) {
                            ForEach(workspace.agy.projects) { proj in
                                let active = selectedProjectID == proj.id
                                Button {
                                    Haptics.tap()
                                    selectedProjectID = proj.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(active ? Theme.fg : Theme.fg3)
                                        Text(proj.name)
                                            .font(.system(size: 15, weight: active ? .semibold : .regular))
                                            .foregroundStyle(Theme.fg)
                                        Text(proj.path)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(Theme.fg4)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        if active {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(Theme.fg)
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if proj.id != workspace.agy.projects.last?.id {
                                    Divider().overlay(Theme.line).padding(.leading, 38)
                                }
                            }
                        }
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("选择 CLI Agent")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(agentOptions) { agent in
                                let active = selectedAgentID == agent.id
                                Button {
                                    Haptics.tap()
                                    selectedAgentID = agent.id
                                } label: {
                                    HStack(spacing: 9) {
                                        AgentIcon(id: agent.id, size: 22)
                                            .opacity(agent.installed ? 1 : 0.4)
                                        Text(agent.name)
                                            .font(.system(size: 14, weight: active ? .semibold : .regular))
                                            .foregroundStyle(agent.installed ? Theme.fg : Theme.fg3)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(active ? Theme.glassActiveFill : Theme.s2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(active ? Theme.fg.opacity(0.45) : Theme.line, lineWidth: active ? 1.2 : 0.5)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(!agent.installed)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("对话标题（可选）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        TextField("例如：优化路由重构", text: $titleText)
                            .font(.system(size: 15.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                }
                .padding(18)
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle("新建 Coding 对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(creating ? "创建中…" : "开始") {
                        create()
                    }
                    .fontWeight(.semibold)
                    .disabled(creating || selectedProjectID.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
        .task {
            if workspace.agy.projects.isEmpty {
                await workspace.agy.loadAll()
                if selectedProjectID.isEmpty {
                    selectedProjectID = workspace.agy.projects.first?.id ?? ""
                }
            }
        }
    }

    private func create() {
        creating = true
        error = nil
        let customTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                var created = try await workspace.agy.createSession(projectID: selectedProjectID, agent: selectedAgentID)
                if !customTitle.isEmpty {
                    let temp = AgyChatSession(server: workspace.server, sessionID: created.id, projectID: created.project_id, initialTitle: created.title)
                    try? await temp.setConfig(title: customTitle)
                    created.title = customTitle
                }
                creating = false
                dismiss()
                onCreated(created)
            } catch {
                self.error = error.localizedDescription
                creating = false
            }
        }
    }
}

// MARK: - Coding 对话详情页（真实 SSE 流 + 极简顶栏 + 参考图二统一卡片输入框 + 右侧项目树与同项目对话侧边栏）

struct AgyChatView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    let sessionID: String
    let projectID: String
    let title: String
    @Binding var path: [Nav]

    @State private var chat: AgyChatSession
    @State private var drawerOpen = false
    @State private var attachments: [String] = []
    @State private var uploadingCount = 0
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickingPhotos = false
    @State private var pickingFiles = false
    @State private var showingNewSessionSheet = false
    @State private var newSessionAgentID: String? = nil
    @State private var actionError: String?
    @State private var atBottom = true
    @FocusState private var focused: Bool

    init(server: ServerEntry, sessionID: String, projectID: String, title: String, path: Binding<[Nav]>) {
        self.server = server
        self.sessionID = sessionID
        self.projectID = projectID
        self.title = title
        self._path = path
        self._chat = State(initialValue: AgyChatSession(server: server, sessionID: sessionID, projectID: projectID, initialTitle: title))
    }

    private var workspace: HostWorkspaceStore { model.workspace(for: server) }

    private var currentProject: AgyProject? {
        workspace.agy.projects.first(where: { $0.id == chat.projectID })
            ?? workspace.agy.projects.first(where: { !$0.path.isEmpty && $0.path == chat.cwd })
    }

    private var currentAgentCLI: AgyAgentCLI? {
        workspace.agy.status?.agents?.first(where: { $0.id.lowercased() == chat.agentID.lowercased() })
    }

    private var effectiveModes: [AgyModeOption] {
        if !chat.modes.isEmpty { return chat.modes }
        if let m = currentAgentCLI?.modes, !m.isEmpty { return m }
        return [AgyModeOption(id: "auto", name: "Auto")]
    }

    private var effectiveModels: [AgyModelOption] {
        if !chat.models.isEmpty { return chat.models }
        if let m = currentAgentCLI?.models, !m.isEmpty { return m }
        return []
    }

    private var canSend: Bool {
        let hasText = !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (hasText || !attachments.isEmpty) && uploadingCount == 0
    }

    var body: some View {
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                if !chat.connected && chat.ready {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("正在重新连接 Coding 会话…").font(.system(size: 12.5)).foregroundStyle(Theme.fg3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Theme.s2.opacity(0.75))
                }
                timeline
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomComposerCard
            }

            CodingSidebarDrawer(
                workspace: workspace,
                project: currentProject,
                fallbackProjectID: chat.projectID,
                currentSessionID: chat.sessionID,
                isPresented: $drawerOpen,
                onSelectFile: { filePath in
                    Haptics.tap()
                    if !attachments.contains(filePath) {
                        withAnimation(.snappy(duration: 0.2)) { attachments.append(filePath) }
                    }
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { drawerOpen = false }
                },
                onSelectSession: { target in
                    Haptics.tap()
                    switchSession(to: target)
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { drawerOpen = false }
                },
                onCreateSession: { agentID in
                    Haptics.tap()
                    newSessionAgentID = agentID
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { drawerOpen = false }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showingNewSessionSheet = true }
                }
            )
            .zIndex(40)
        }
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePop()
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 6, matching: .any(of: [.images, .screenshots]))
        .onChange(of: photos) { handlePickedPhotos() }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { handlePickedFiles(urls) }
            else if case .failure(let e) = result { actionError = e.localizedDescription }
        }
        .sheet(isPresented: $showingNewSessionSheet) {
            NewCodingSessionSheet(workspace: workspace, initialProjectID: currentProject?.id ?? chat.projectID, initialAgentID: newSessionAgentID) { created in
                switchSession(to: created)
            }
        }
        .onAppear {
            if let summary = workspace.agy.sessions.first(where: { $0.id == chat.sessionID }) {
                if let ag = summary.agent, !ag.isEmpty { chat.agentID = ag }
                if let agName = summary.agent_name, !agName.isEmpty { chat.agentName = agName }
            }
            chat.start()
            Task {
                if workspace.agy.projects.isEmpty || workspace.agy.status == nil {
                    await workspace.agy.loadAll()
                }
            }
        }
        .onDisappear {
            chat.stop()
        }
    }

    private func switchSession(to target: AgySessionSummary) {
        guard target.id != chat.sessionID else { return }
        chat.stop()
        let next = AgyChatSession(server: server, sessionID: target.id, projectID: target.project_id, initialTitle: target.title)
        next.agentID = target.agent ?? "agy"
        next.agentName = target.agent_name ?? ""
        chat = next
        attachments = []
        actionError = nil
        chat.start()
    }

    // MARK: 极简单行顶栏（仅 Logo + 对话标题胶囊，无小字）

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
                AgentIcon(id: chat.agentID, size: 22)
                Text(chat.title.isEmpty ? "新对话" : chat.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }
            .padding(.leading, 10)
            .padding(.trailing, 15)
            .frame(height: 44)
            .glassControl(shape: .capsule, elevated: false)

            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                focused = false
                withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) {
                    drawerOpen = true
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("项目树与历史对话")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: 实时对话时间线

    private var showEmptyBackdrop: Bool {
        chat.ready
            && chat.messages.isEmpty
            && !chat.busy
            && chat.streaming.isEmpty
            && chat.liveTools.isEmpty
            && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if !chat.ready {
                        if let loadErr = chat.loadError {
                            VStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(Theme.warn)
                                Text(loadErr)
                                    .font(.footnote)
                                    .foregroundStyle(Theme.fg3)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 96)
                        } else {
                            HStack { Spacer(); TypingDots(); Spacer() }.padding(.top, 110)
                        }
                    } else {
                        ForEach(chat.messages) { msg in
                            messageRow(msg)
                        }
                    }

                    // 实时流式输出 + 实时工具步骤
                    if chat.busy || !chat.streaming.isEmpty || !chat.thinking.isEmpty || !chat.liveTools.isEmpty {
                        liveAssistantTurn
                    }

                    // 待确认权限卡片
                    ForEach(chat.pendingPermissions) { perm in
                        permissionCard(perm)
                    }

                    Color.clear.frame(height: 12).id("agy-bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .background {
                VStack(spacing: 14) {
                    AgentIcon(id: chat.agentID, size: 68)
                        .opacity(0.34)
                    Text(CodingAgentMeta.displayName(chat.agentID, fallback: chat.agentName))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                }
                .padding(.horizontal, 28)
                .offset(y: -18)
                .opacity(showEmptyBackdrop ? 1 : 0)
                .scaleEffect(showEmptyBackdrop ? 1 : 0.96)
                .animation(.easeOut(duration: 0.22), value: showEmptyBackdrop)
                .allowsHitTesting(false)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: chat.messages.count) { scrollDown(proxy, animated: true) }
            .onChange(of: chat.streaming) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: chat.pendingPermissions.count) { scrollDown(proxy, animated: true) }
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 80
            } action: { _, near in atBottom = near }
        }
    }

    private func scrollDown(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("agy-bottom", anchor: .bottom) } }
            else { proxy.scrollTo("agy-bottom", anchor: .bottom) }
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: AgyMessage) -> some View {
        if msg.role == "user" {
            VStack(alignment: .trailing, spacing: 4) {
                Text(msg.text)
                    .font(.system(size: 15.5))
                    .foregroundStyle(Color.dynamic(0xffffff, 0xf4f4f6))
                    .lineSpacing(3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color.dynamic(0x1d1d1f, 0x343438),
                        in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 6, topTrailingRadius: 18, style: .continuous)
                    )
                    .padding(.leading, 48)
                Text(Fmt.localTime(msg.created))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    AgentIcon(id: chat.agentID, size: 22)
                    Text(CodingAgentMeta.displayName(chat.agentID, fallback: chat.agentName))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                    Text(Fmt.localTime(msg.created))
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 9) {
                    if let th = msg.thinking, !th.isEmpty {
                        ThinkingBlock(text: th, ms: msg.thinkingMs)
                    }
                    if !msg.tools.isEmpty {
                        toolListCard(msg.tools)
                    }
                    if !msg.text.isEmpty {
                        MarkdownView(text: msg.text, streaming: false, fontSize: 15.5)
                    }
                    if let err = msg.error, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.danger)
                            .padding(10)
                            .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.leading, 30)
            }
        }
    }

    private var liveAssistantTurn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AgentIcon(id: chat.agentID, size: 22)
                Spinner(size: 12, tint: Theme.fg2)
                Text("正在执行…")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 9) {
                if !chat.thinking.isEmpty {
                    ThinkingBlock(text: chat.thinking, live: true, startedAt: chat.thinkStart, endedAt: chat.thinkEnd)
                }
                if !chat.liveTools.isEmpty {
                    toolListCard(chat.liveTools)
                }
                if !chat.streaming.isEmpty {
                    MarkdownView(text: chat.streaming, streaming: true, fontSize: 15.5)
                }
            }
            .padding(.leading, 30)
        }
    }

    private func toolListCard(_ tools: [AgyToolCall]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(tools) { tc in
                HStack(spacing: 7) {
                    if tc.status == "in_progress" || tc.status == "pending" {
                        Spinner(size: 10, tint: Theme.fg2).frame(width: 12)
                    } else if tc.status == "failed" {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.danger).frame(width: 12)
                    } else {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.fg3).frame(width: 12)
                    }
                    Text(tc.title.isEmpty ? tc.name : tc.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func permissionCard(_ perm: AgyPermission) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.warn)
                Text(perm.title.isEmpty ? perm.toolName : perm.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)
            }
            if !perm.detail.isEmpty {
                Text(perm.detail)
                    .font(Theme.mono)
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.code, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 8) {
                ForEach(perm.options) { opt in
                    let isReject = opt.kind.lowercased().contains("reject") || opt.kind.lowercased().contains("deny")
                    Button(opt.name) {
                        Haptics.tap()
                        Task {
                            do { try await chat.decide(permID: perm.id, optionID: opt.optionId) }
                            catch { actionError = error.localizedDescription }
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: isReject ? .danger : .primary, compact: true))
                }
            }
        }
        .padding(12)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.6))
    }

    // MARK: 底部一体化圆角输入卡片（参考图二：附件 + 审核模式 + 模型/思考深度/Fast 模式 + 发送，无语音）

    private var bottomComposerCard: some View {
        let depth = CodingThinkingDepth.from(chat.thinkingDepth)
        let supportsFast = CodingAgentMeta.supportsFastMode(chat.agentID)

        return VStack(alignment: .leading, spacing: 8) {
            if !chat.queue.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chat.queue) { q in
                            HStack(spacing: 5) {
                                Text("排队：\(q.text)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.fg2)
                                    .lineLimit(1)
                                Button {
                                    Task { try? await chat.cancelQueued(q.id) }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.s2, in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 14)
            }

            if let actionError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(actionError).lineLimit(2)
                    Spacer()
                    Button("关闭") { self.actionError = nil }.buttonStyle(.plain).foregroundStyle(Theme.fg3)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, 16)
            }

            VStack(alignment: .leading, spacing: 10) {
                if !attachments.isEmpty || uploadingCount > 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if uploadingCount > 0 {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("上传中…").font(.system(size: 12)).foregroundStyle(Theme.fg3)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.s3, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            ForEach(attachments, id: \.self) { file in
                                HStack(spacing: 6) {
                                    Image(systemName: file.hasSuffix(".png") || file.hasSuffix(".jpg") || file.hasSuffix(".jpeg") ? "photo" : "doc.text")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.fg2)
                                    Text(Fmt.base(file))
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(Theme.fg)
                                        .lineLimit(1)
                                    Button {
                                        Haptics.tap()
                                        withAnimation(.snappy(duration: 0.18)) { attachments.removeAll { $0 == file } }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(Theme.fg4)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.s3, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }

                TextField(
                    "",
                    text: Binding(get: { chat.draft }, set: { chat.draft = $0 }),
                    prompt: Text("向 \(CodingAgentMeta.displayName(chat.agentID, fallback: chat.agentName)) 发指令…").foregroundStyle(Theme.fg3),
                    axis: .vertical
                )
                .font(.system(size: 16))
                .foregroundStyle(Theme.fg)
                .lineLimit(1...6)
                .focused($focused)
                .padding(.horizontal, 4)
                .padding(.top, 2)

                HStack(spacing: 8) {
                    // + 附件菜单
                    Menu {
                        Button {
                            Haptics.tap()
                            pickingPhotos = true
                        } label: { Label("照片", systemImage: "photo.on.rectangle") }
                        Button {
                            Haptics.tap()
                            pickingFiles = true
                        } label: { Label("文件", systemImage: "doc") }
                        Button {
                            Haptics.tap()
                            focused = false
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.88)) { drawerOpen = true }
                        } label: { Label("从项目树引用 (@)", systemImage: "folder") }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 36, height: 36)
                            .background(Theme.s3, in: Circle())
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel("添加附件")

                    // 审核/执行权限模式切换胶囊
                    Menu {
                        Section("审核模式") {
                            ForEach(effectiveModes) { m in
                                Button {
                                    Haptics.tap()
                                    Task {
                                        do { try await chat.setConfig(mode: m.id) }
                                        catch { actionError = error.localizedDescription }
                                    }
                                } label: {
                                    if chat.mode == m.id { Label(m.name, systemImage: "checkmark") }
                                    else { Text(m.name) }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: permissionSymbol(chat.mode))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(chat.mode == "default" || chat.mode == "on-request" ? Theme.warn : Theme.fg2)
                            Text(shortModeLabel(chat.mode))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(Theme.s3, in: Capsule())
                    }
                    .buttonStyle(GlassPressStyle())

                    // 模型 + 思考深度 + Fast 模式切换胶囊
                    Menu {
                        if !effectiveModels.isEmpty {
                            Section("模型") {
                                ForEach(effectiveModels) { m in
                                    Button {
                                        Haptics.tap()
                                        Task {
                                            do { try await chat.setConfig(model: m.id) }
                                            catch { actionError = error.localizedDescription }
                                        }
                                    } label: {
                                        if chat.model == m.id { Label(m.name, systemImage: "checkmark") }
                                        else { Text(m.name) }
                                    }
                                }
                            }
                        }

                        Section("思考深度") {
                            ForEach(CodingThinkingDepth.allCases, id: \.self) { d in
                                Button {
                                    Haptics.tap()
                                    Task {
                                        do { try await chat.setConfig(thinkingDepth: d.rawValue) }
                                        catch { actionError = error.localizedDescription }
                                    }
                                } label: {
                                    if depth == d { Label("思考：\(d.label)", systemImage: "checkmark") }
                                    else { Text("思考：\(d.label)") }
                                }
                            }
                        }

                        if supportsFast {
                            Section("加速") {
                                Button {
                                    Haptics.tap()
                                    let nextFast = !chat.fastMode
                                    Task {
                                        do { try await chat.setConfig(fastMode: nextFast) }
                                        catch { actionError = error.localizedDescription }
                                    }
                                } label: {
                                    if chat.fastMode { Label("Fast 模式（已开启）", systemImage: "bolt.fill") }
                                    else { Label("开启 Fast 模式", systemImage: "bolt") }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(shortModelDisplay)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)

                            if depth != .off {
                                Text("· \(depth.label)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.fg3)
                                    .lineLimit(1)
                            }

                            if supportsFast && chat.fastMode {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(Theme.fg)
                            }

                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 36)
                        .background(Theme.s3, in: Capsule())
                    }
                    .buttonStyle(GlassPressStyle())

                    Spacer(minLength: 0)

                    if chat.busy && !canSend {
                        Button {
                            Haptics.tap()
                            Task { try? await chat.stopPrompt() }
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Theme.onAccent)
                                .frame(width: 36, height: 36)
                                .background(Theme.accent, in: Circle())
                        }
                        .buttonStyle(GlassPressStyle())
                    } else {
                        Button { sendCurrent() } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(canSend ? Theme.onAccent : Theme.fg4)
                                .frame(width: 36, height: 36)
                                .background(canSend ? Theme.accent : Theme.s3, in: Circle())
                        }
                        .buttonStyle(GlassPressStyle())
                        .disabled(!canSend)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .glassControl(shape: .rounded(24), elevated: false)
            .padding(.horizontal, 12)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Theme.homeCanvas.opacity(0), location: 0),
                    .init(color: Theme.homeCanvas.opacity(0.92), location: 0.35),
                    .init(color: Theme.homeCanvas, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private var shortModelDisplay: String {
        if let hit = effectiveModels.first(where: { $0.id == chat.model }) {
            return hit.name.replacingOccurrences(of: "Claude ", with: "")
        }
        if !chat.model.isEmpty && chat.model != "default" {
            return chat.model.replacingOccurrences(of: "Claude ", with: "")
        }
        return "默认模型"
    }

    private func sendCurrent() {
        guard canSend else { return }
        Haptics.tap()
        let prefix = attachments.isEmpty ? "" : attachments.map { "@\($0)" }.joined(separator: " ") + "\n"
        let text = (prefix + chat.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let keepDraft = chat.draft
        let keepAtt = attachments
        chat.draft = ""
        attachments = []
        let behavior: String? = chat.busy ? "follow_up" : nil
        Task {
            do {
                try await chat.send(text, behavior: behavior)
            } catch {
                chat.draft = keepDraft
                attachments = keepAtt
                actionError = error.localizedDescription
            }
        }
    }

    private func handlePickedPhotos() {
        let items = photos
        photos = []
        for (i, item) in items.enumerated() {
            uploadingCount += 1
            Task {
                defer { uploadingCount = max(0, uploadingCount - 1) }
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) ?? data
                let stamp = Int(Date().timeIntervalSince1970)
                do {
                    let att = try await chat.uploadProjectData(name: "photo-\(stamp)-\(i + 1).jpg", data: jpeg)
                    if !attachments.contains(att.path) { attachments.append(att.path) }
                } catch {
                    actionError = error.localizedDescription
                }
            }
        }
    }

    private func handlePickedFiles(_ urls: [URL]) {
        for url in urls {
            uploadingCount += 1
            Task {
                defer { uploadingCount = max(0, uploadingCount - 1) }
                do {
                    let att = try await chat.uploadProjectFile(url)
                    if !attachments.contains(att.path) { attachments.append(att.path) }
                } catch {
                    actionError = error.localizedDescription
                }
            }
        }
    }

    private func permissionSymbol(_ mode: String) -> String {
        switch mode.lowercased() {
        case "auto", "full-access", "bypasspermissions": return "shield.lefthalf.filled"
        case "accept-edits", "acceptedits": return "pencil.and.outline"
        case "plan": return "list.bullet.clipboard"
        default: return "exclamationmark.shield"
        }
    }

    private func shortModeLabel(_ mode: String) -> String {
        switch mode.lowercased() {
        case "accept-edits", "acceptedits": return "Edits"
        case "full-access", "bypasspermissions": return "Full"
        case "on-request", "default": return "Ask"
        case "plan": return "Plan"
        case "auto": return "Auto"
        default: return mode
        }
    }
}

// MARK: - 真实项目目录树组件（懒加载宿主机真实目录 + 显示真实 Git 状态 M/A/D）

struct LiveProjectTreeView: View {
    let workspace: HostWorkspaceStore
    let projectID: String
    var onSelectFile: (AgyFileEntry) -> Void

    @State private var cache: [String: [AgyFileEntry]] = [:]
    @State private var expandedDirs: Set<String> = []
    @State private var loadingDirs: Set<String> = []
    @State private var loadError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let loadError, cache[""] == nil {
                Text(loadError)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.danger)
                    .padding(8)
            } else if loadingDirs.contains("") && cache[""] == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("读取目录中…").font(.system(size: 13)).foregroundStyle(Theme.fg3)
                }
                .padding(8)
            } else if let roots = cache[""], roots.isEmpty {
                Text("项目目录为空")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg3)
                    .padding(8)
            } else if let roots = cache[""] {
                ForEach(roots) { entry in
                    nodeView(entry, depth: 0)
                }
            }
        }
        .task(id: projectID) {
            expandedDirs = []
            loadError = nil
            // Local-First：优先立即渲染本地缓存的项目树，再后台静默拉取最新目录与 Git 状态
            if let cachedRoot = workspace.cachedFiles(projectID: projectID, dir: "") {
                cache = ["": cachedRoot]
            } else {
                cache = [:]
            }
            await loadDirectory("")
        }
    }

    private func loadDirectory(_ dir: String) async {
        guard !projectID.isEmpty else { return }
        if cache[dir] == nil, let cached = workspace.cachedFiles(projectID: projectID, dir: dir) {
            cache[dir] = cached
        }
        loadingDirs.insert(dir)
        defer { loadingDirs.remove(dir) }
        do {
            let list = try await workspace.loadAndCacheFiles(projectID: projectID, dir: dir)
            cache[dir] = list
            loadError = nil
        } catch where error.isCancellation {
            return
        } catch {
            if dir.isEmpty && cache[""] == nil { loadError = error.localizedDescription }
        }
    }

    private func nodeView(_ entry: AgyFileEntry, depth: Int) -> AnyView {
        let relPath = entry.path ?? entry.name
        let isOpen = expandedDirs.contains(relPath)
        let isLoading = loadingDirs.contains(relPath) && cache[relPath] == nil

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                Button {
                    Haptics.tap()
                    if entry.is_dir {
                        withAnimation(.snappy(duration: 0.18)) {
                            if isOpen { expandedDirs.remove(relPath) }
                            else { expandedDirs.insert(relPath) }
                        }
                        if !isOpen {
                            if cache[relPath] == nil, let cached = workspace.cachedFiles(projectID: projectID, dir: relPath) {
                                cache[relPath] = cached
                            }
                            Task { await loadDirectory(relPath) }
                        }
                    } else {
                        onSelectFile(entry)
                    }
                } label: {
                    HStack(spacing: 7) {
                        if entry.is_dir {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.fg4)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                                .frame(width: 10)
                            Image(systemName: isOpen ? "folder.fill" : "folder")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.fg2)
                        } else {
                            Color.clear.frame(width: 10)
                            Image(systemName: "doc.text")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.fg3)
                        }

                        Text(entry.name)
                            .font(.system(size: 13.5, design: entry.is_dir ? .default : .monospaced))
                            .foregroundStyle(entry.is_dir ? Theme.fg : Theme.fg2)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if isLoading {
                            ProgressView().controlSize(.mini)
                        } else if let mark = entry.git_status, !mark.isEmpty {
                            Text(mark)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Theme.s3, in: Capsule())
                        }
                    }
                    .padding(.leading, CGFloat(depth) * 14 + 4)
                    .padding(.trailing, 6)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if entry.is_dir && isOpen, let children = cache[relPath] {
                    ForEach(children) { child in
                        nodeView(child, depth: depth + 1)
                    }
                }
            }
        )
    }
}

// MARK: - Coding 右侧边栏（真实项目树 + 同项目其他 Agent 与历史对话）

struct CodingSidebarDrawer: View {
    let workspace: HostWorkspaceStore
    let project: AgyProject?
    let fallbackProjectID: String
    let currentSessionID: String
    @Binding var isPresented: Bool
    var onSelectFile: (String) -> Void
    var onSelectSession: (AgySessionSummary) -> Void
    var onCreateSession: (String?) -> Void

    @State private var dragOffset: CGFloat = 0

    private var targetProjectID: String { project?.id ?? fallbackProjectID }

    private var projectAgentGroups: [(agentID: String, items: [AgySessionSummary])] {
        let sameProj = workspace.agy.sessions.filter { $0.project_id == targetProjectID }
        var bucket: [String: [AgySessionSummary]] = [:]
        for s in sameProj {
            let aid = (s.agent ?? "agy").lowercased()
            bucket[aid.isEmpty ? "agy" : aid, default: []].append(s)
        }
        var res: [(String, [AgySessionSummary])] = []
        for id in CodingAgentMeta.orderedIDs {
            if let items = bucket.removeValue(forKey: id), !items.isEmpty {
                res.append((id, items))
            }
        }
        for (id, items) in bucket.sorted(by: { $0.key < $1.key }) where !items.isEmpty {
            res.append((id, items))
        }
        return res
    }

    var body: some View {
        GeometryReader { geo in
            let drawerWidth = min(geo.size.width * 0.86, 360)
            let progress: CGFloat = isPresented ? max(0, 1 - max(0, dragOffset) / drawerWidth) : 0
            let panelOffset: CGFloat = isPresented ? max(0, dragOffset) : (drawerWidth + 32)

            ZStack(alignment: .trailing) {
                Color.black
                    .opacity(0.48 * progress)
                    .ignoresSafeArea()
                    .allowsHitTesting(isPresented)
                    .onTapGesture { close() }

                VStack(spacing: 0) {
                    drawerHeader

                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 22) {
                            projectTreeSection
                            sameProjectAgentsSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 34)
                    }
                }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .background(Theme.homeCanvas.ignoresSafeArea(edges: .bottom))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 0, style: .continuous))
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 0, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 0.75)
                )
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(isPresented ? 0.28 : 0), radius: 24, x: -6, y: 0)
                .offset(x: panelOffset)
                .allowsHitTesting(isPresented)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in if v.translation.width > 0 { dragOffset = v.translation.width } }
                        .onEnded { v in
                            if v.translation.width > drawerWidth * 0.26 || v.predictedEndTranslation.width > drawerWidth * 0.42 {
                                close()
                            } else {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { dragOffset = 0 }
                            }
                        }
                )
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.88), value: isPresented)
        }
        .allowsHitTesting(isPresented)
        .onChange(of: isPresented) { _, open in
            if open {
                dragOffset = 0
                Task { await workspace.agy.refreshSessions() }
            }
        }
    }

    private func close() {
        Haptics.tap()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            isPresented = false
            dragOffset = 0
        }
    }

    private var drawerHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 16))
                .foregroundStyle(Theme.fg)
                .frame(width: 34, height: 34)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(project?.name ?? "项目工作区")
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if let branch = project?.branch, !branch.isEmpty {
                        Text(branch)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                    }
                }
                if let path = project?.path {
                    Text(path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.fg2)
                    .frame(width: 34, height: 34)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.line).frame(height: 0.5)
        }
    }

    private var projectTreeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("项目树")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 4)

            LiveProjectTreeView(workspace: workspace, projectID: targetProjectID) { entry in
                onSelectFile(entry.path ?? entry.name)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var sameProjectAgentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("同项目 Agent 与对话")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                Button { onCreateSession(nil) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                        .frame(width: 24, height: 24)
                        .background(Theme.s2, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if projectAgentGroups.isEmpty {
                Text("该项目暂无其他对话")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.fg3)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(projectAgentGroups, id: \.agentID) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                AgentIcon(id: group.agentID, size: 18)
                                Text(CodingAgentMeta.displayName(group.agentID, fallback: group.items.first?.agent_name))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.fg2)
                                Spacer()
                                Button { onCreateSession(group.agentID) } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.fg4)
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 2)

                            ForEach(group.items) { sess in
                                let isCurrent = sess.id == currentSessionID
                                Button { onSelectSession(sess) } label: {
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(isCurrent ? Theme.fg : Theme.fg4.opacity(0.4))
                                            .frame(width: 6, height: 6)

                                        Text(sess.title.isEmpty ? "新对话" : sess.title)
                                            .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                                            .foregroundStyle(isCurrent ? Theme.fg : Theme.fg2)
                                            .lineLimit(1)

                                        Spacer(minLength: 4)

                                        Text(Fmt.chatListTime(Stamp.ms(sess.updated_at)))
                                            .font(.system(size: 11.5).monospacedDigit())
                                            .foregroundStyle(Theme.fg4)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isCurrent ? Theme.s3 : Color.clear)
                                            .padding(.horizontal, 6)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.bottom, 6)
                        }
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                }
            }
        }
    }
}
