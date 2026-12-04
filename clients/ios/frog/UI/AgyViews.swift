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

enum CodingEffortLevel: String, CaseIterable, Hashable, Identifiable {
    case low
    case medium
    case high
    case xhigh
    case max

    var id: String { rawValue }

    var label: String { rawValue }

    var description: String {
        switch self {
        case .low: return "轻量快速推理，适合日常小改动与快速问答"
        case .medium: return "均衡的推理深度与响应速度"
        case .high: return "深度推理，适合复杂编码与多文件重构"
        case .xhigh: return "超深度推理，适合高难度问题 — 速度慢于 high"
        case .max: return "最大推理深度，用于极复杂架构与疑难排错"
        }
    }

    static func from(_ raw: String) -> CodingEffortLevel {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower == "off" { return .low }
        return CodingEffortLevel(rawValue: lower) ?? .medium
    }

    /// 从形如 `gemini-4-neon-xhigh` 或 `Gemini 4 Neon (XHigh)` 的模型项中拆分基础模型名与 Effort 档位。
    static func parseVariant(id: String, name: String) -> (baseID: String, baseName: String, effort: CodingEffortLevel)? {
        let suffixes: [(String, CodingEffortLevel)] = [
            ("-xhigh", .xhigh),
            ("-medium", .medium),
            ("-high", .high),
            ("-low", .low),
            ("-max", .max),
        ]
        let lowerID = id.lowercased()
        for (suf, eff) in suffixes {
            if lowerID.hasSuffix(suf) {
                let baseID = String(id.dropLast(suf.count))
                var baseName = name
                for tag in [" (XHigh)", " (High)", " (Medium)", " (Low)", " (Max)", " (xhigh)", " (high)", " (medium)", " (low)", " (max)"] {
                    if baseName.hasSuffix(tag) {
                        baseName = String(baseName.dropLast(tag.count))
                        break
                    }
                }
                return (baseID, baseName.trimmingCharacters(in: .whitespaces), eff)
            }
        }
        return nil
    }
}

struct CodingModelFamily: Identifiable, Hashable {
    var id: String // baseID
    var name: String
    /// 若该模型像 agy 一样按 `-low/-medium/-high/-xhigh` 暴露为多个模型 ID，则保存在此映射中。
    var effortModelIDs: [CodingEffortLevel: String]
    /// 当模型无 effort 后缀时直接使用的单一模型 ID（如 codex 的 gpt-5.4 / claude 的 opus）。
    var directModelID: String?
    /// 该模型可选的 Effort 档位（为空表示不提供 Effort 滑条）。
    var supportedEfforts: [CodingEffortLevel]

    func resolvedModelID(for effort: CodingEffortLevel) -> String {
        if let exact = effortModelIDs[effort] { return exact }
        if let direct = directModelID { return direct }
        for fallback in [CodingEffortLevel.high, .medium, .xhigh, .low, .max] {
            if let hit = effortModelIDs[fallback] { return hit }
        }
        return id
    }

    func matches(modelID: String) -> Bool {
        if directModelID == modelID || id == modelID { return true }
        return effortModelIDs.values.contains(modelID)
    }

    func effort(for modelID: String) -> CodingEffortLevel? {
        for (eff, mid) in effortModelIDs where mid == modelID {
            return eff
        }
        return nil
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

    /// Fast 模式为特定订阅与模型提供的优先推理高速通道（service_tier: priority / fast），仅在支持的 CLI 与模型上展示。
    static func supportsFastMode(agentID: String, modelID: String = "") -> Bool {
        let ag = agentID.lowercased()
        let m = modelID.lowercased()
        switch ag {
        case "codex":
            if m.isEmpty || m == "default" { return true }
            if m.contains("mini") { return false }
            return m.contains("gpt-5") || m.contains("gpt-6") || m.contains("codex")
        case "claude":
            if m.isEmpty || m == "default" { return true }
            if m.contains("haiku") { return false }
            return m.contains("opus")
        default:
            return false
        }
    }

    static func defaultEfforts(for agentID: String, modelID: String = "") -> [CodingEffortLevel] {
        let ag = agentID.lowercased()
        let m = modelID.lowercased()
        switch ag {
        case "codex":
            return [.low, .medium, .high, .xhigh]
        case "claude":
            if m.contains("haiku") { return [] }
            return [.low, .medium, .high, .max]
        case "agy", "antigravity":
            if m.contains("orchestrator") { return [] }
            if m.contains("carbon") || m.contains("claude") {
                return [.low, .medium, .high]
            }
            return [.low, .medium, .high, .xhigh]
        case "grok":
            return [.low, .medium, .high]
        case "pi":
            return [.low, .medium, .high, .xhigh, .max]
        default:
            return []
        }
    }

    static func groupModels(_ models: [AgyModelOption], agentID: String) -> [CodingModelFamily] {
        var order: [String] = []
        var byBase: [String: CodingModelFamily] = [:]

        for opt in models {
            if let parsed = CodingEffortLevel.parseVariant(id: opt.id, name: opt.name) {
                if var fam = byBase[parsed.baseID] {
                    fam.effortModelIDs[parsed.effort] = opt.id
                    if !fam.supportedEfforts.contains(parsed.effort) {
                        fam.supportedEfforts.append(parsed.effort)
                    }
                    byBase[parsed.baseID] = fam
                } else {
                    order.append(parsed.baseID)
                    byBase[parsed.baseID] = CodingModelFamily(
                        id: parsed.baseID,
                        name: parsed.baseName,
                        effortModelIDs: [parsed.effort: opt.id],
                        directModelID: nil,
                        supportedEfforts: [parsed.effort]
                    )
                }
            } else {
                let key = opt.id
                if byBase[key] == nil {
                    order.append(key)
                    // 无论 agy ACP configOptions 返回基础 ID（如 gemini-4-neon）还是 Codex/Claude，均提供真实 Effort 档位
                    let efforts = defaultEfforts(for: agentID, modelID: opt.id)
                    byBase[key] = CodingModelFamily(
                        id: opt.id,
                        name: opt.name,
                        effortModelIDs: [:],
                        directModelID: opt.id,
                        supportedEfforts: efforts
                    )
                }
            }
        }

        let canonicalOrder: [CodingEffortLevel] = [.low, .medium, .high, .xhigh, .max]
        return order.compactMap { key in
            guard var fam = byBase[key] else { return nil }
            fam.supportedEfforts.sort { a, b in
                (canonicalOrder.firstIndex(of: a) ?? 99) < (canonicalOrder.firstIndex(of: b) ?? 99)
            }
            return fam
        }
    }

    static func effortAccentColor(for level: CodingEffortLevel) -> Color {
        switch level {
        case .low: return Color(red: 0.85, green: 0.16, blue: 0.22)
        case .medium: return Color(red: 0.80, green: 0.12, blue: 0.44)
        case .high: return Color(red: 0.66, green: 0.10, blue: 0.72)
        case .xhigh, .max: return Color(red: 0.58, green: 0.08, blue: 0.88)
        }
    }

    /// 去除类似 `（自动执行）` / `(agy)` 的括号备注，保持选项名称简洁
    static func stripParenthetical(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("（", "）"), ("(", ")")] {
            while let start = s.range(of: open), let end = s.range(of: close, range: start.upperBound..<s.endIndex) {
                s.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 生成 Bot/Coding 通用的「模型家族 + 思考强度」展示摘要
    static func modelSummary(
        agentID: String,
        models: [AgyModelOption],
        modelID: String,
        effortRaw: String
    ) -> (modelName: String, effort: CodingEffortLevel?) {
        let trimmedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let normModel = trimmedModel.lowercased() == "default" ? "" : trimmedModel
        let trimmedEffort = effortRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normEffort: CodingEffortLevel? = (trimmedEffort.isEmpty || trimmedEffort == "default")
            ? nil
            : CodingEffortLevel.from(trimmedEffort)

        if normModel.isEmpty {
            return ("默认模型", normEffort)
        }
        let families = groupModels(models, agentID: agentID)
        if let fam = families.first(where: { $0.matches(modelID: normModel) }) {
            let eff = fam.effort(for: normModel) ?? normEffort
            return (stripParenthetical(fam.name), eff)
        }
        if let parsed = CodingEffortLevel.parseVariant(id: normModel, name: normModel) {
            return (stripParenthetical(parsed.baseName), parsed.effort)
        }
        let directName = models.first(where: { $0.id == normModel })?.name ?? normModel
        return (stripParenthetical(directName), normEffort)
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
    @State private var branchGroupedProjects: Set<String> = []
    @State private var collapsedBranchGroups: Set<String> = []
    @State private var actionError: String?

    private struct GitBranchGroup: Identifiable {
        let id: String
        let branchName: String
        let worktreePath: String
        let isMain: Bool
        let sessions: [AgySessionSummary]
    }

    private var agy: AgyStore { workspace.agy }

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

        for proj in agy.projects {
            let normProjPath = normalizedPath(proj.path)
            let normProjRepo = normalizedPath(proj.git_repo_root ?? "")
            let list = agy.sessions.filter { s in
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
            if list.isEmpty && (agentFilter != nil || statusFilter != .all || !projectMatches) {
                continue
            }
            result.append((proj, list))
        }

        // 把宿主机 CLI 原生历史会话按 git_repo_root（同一 Git 仓库的多个 worktree 合并归属到主项目）或 cwd 聚合展示
        var orphanBuckets: [String: [AgySessionSummary]] = [:]
        var orphanOrder: [String] = []
        for s in agy.sessions where !matchedSessionIDs.contains(s.id) && sessionMatchesFilters(s) {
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
        let branchGroups = gitBranchGroups(for: sessions, project: project)
        let hasGitBranches = branchGroups.count > 1 || branchGroups.contains(where: { !$0.isMain && !$0.branchName.isEmpty })
        let groupByBranch = hasGitBranches && branchGroupedProjects.contains(project.id)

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

                        if !hasGitBranches, let branch = project.branch, !branch.isEmpty {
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

                if hasGitBranches {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.22)) {
                            if groupByBranch {
                                branchGroupedProjects.remove(project.id)
                            } else {
                                branchGroupedProjects.insert(project.id)
                                collapsedProjects.remove(project.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("\(branchGroups.count)")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(groupByBranch ? Theme.onAccent : Theme.fg3)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(groupByBranch ? Theme.accent : Theme.s2, in: Capsule())
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel(groupByBranch ? "合并所有分支对话" : "按 Git 分支展开二级目录")
                }

                if !project.path.isEmpty {
                    Menu {
                        Button {
                            Haptics.tap()
                            path.append(.projectDetail(server: server.id, projectID: project.id))
                        } label: {
                            Label("项目详情（文件树 / Bot 关联）", systemImage: "folder")
                        }
                        Button {
                            Haptics.tap()
                            onRequestNewSession(project.id.hasPrefix("cwd:") ? nil : project.id, nil)
                        } label: {
                            Label("在此项目新建对话", systemImage: "plus.message")
                        }
                        if !project.id.hasPrefix("cwd:") && agy.projects.count > 1 {
                            Divider()
                            Button(role: .destructive) {
                                Task {
                                    do { try await agy.deleteProject(project, deleteFiles: false) }
                                    catch { actionError = error.localizedDescription }
                                }
                            } label: {
                                Label("从列表移除项目", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                            .frame(width: 28, height: 28)
                            .background(Theme.s2, in: Circle())
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel("项目 \(project.name) 选项")
                }

                Button {
                    Haptics.tap()
                    onRequestNewSession(project.id.hasPrefix("cwd:") ? nil : project.id, nil)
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
            .contextMenu {
                if !project.path.isEmpty {
                    Button {
                        path.append(.projectDetail(server: server.id, projectID: project.id))
                    } label: { Label("项目详情（文件树 / Bot 关联）", systemImage: "folder") }
                }
                Button {
                    onRequestNewSession(project.id.hasPrefix("cwd:") ? nil : project.id, nil)
                } label: { Label("新建 Coding 对话", systemImage: "plus.message") }
                if !project.id.hasPrefix("cwd:") && agy.projects.count > 1 {
                    Divider()
                    Button(role: .destructive) {
                        Task {
                            do { try await agy.deleteProject(project, deleteFiles: false) }
                            catch { actionError = error.localizedDescription }
                        }
                    } label: { Label("从列表移除项目", systemImage: "trash") }
                }
            }

            if isExpanded {
                if sessions.isEmpty {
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
                } else if groupByBranch {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(branchGroups) { bg in
                            branchGroupView(projectID: project.id, group: bg)
                        }
                    }
                    .padding(.leading, 10)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(agentGroups, id: \.agentID) { ag in
                            agentGroupView(
                                projectID: project.id,
                                agentID: ag.agentID,
                                sessions: ag.items,
                                showBranchTag: hasGitBranches
                            )
                        }
                    }
                    .padding(.leading, 10)
                }
            }
        }
    }

    // MARK: 二级：Git 分支目录（点击项目后的 Git 图标展开）

    private func branchGroupView(projectID: String, group: GitBranchGroup) -> some View {
        let groupKey = "\(projectID)|branch:\(group.id)"
        let isExpanded = !collapsedBranchGroups.contains(groupKey)

        return VStack(alignment: .leading, spacing: 4) {
            Button {
                Haptics.tap()
                withAnimation(.snappy(duration: 0.2)) {
                    if isExpanded { collapsedBranchGroups.insert(groupKey) }
                    else { collapsedBranchGroups.remove(groupKey) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(group.isMain ? Theme.accent : Theme.fg3)
                        .frame(width: 20)

                    Text(group.branchName)
                        .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)

                    Text("\(group.sessions.count)")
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
            .padding(.horizontal, 6)
            .padding(.vertical, 3)

            if isExpanded {
                VStack(spacing: 3) {
                    ForEach(group.sessions) { sess in
                        sessionRow(sess, showAgentIcon: true, showBranchTag: false)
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

    // MARK: 二级：CLI Agent 分组（官方 Logo）

    private func agentGroupView(projectID: String, agentID: String, sessions: [AgySessionSummary], showBranchTag: Bool = false) -> some View {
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
                        sessionRow(sess, showAgentIcon: false, showBranchTag: showBranchTag)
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

    private func shortBranchName(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if let last = s.split(separator: "/").last, !last.isEmpty {
            return String(last)
        }
        return s
    }

    private func sessionRow(_ sess: AgySessionSummary, showAgentIcon: Bool = false, showBranchTag: Bool = false) -> some View {
        let isWaiting = sess.pending_permissions > 0
        let isHighlighted = sess.busy || isWaiting
        let timeStr = Fmt.chatListTime(Stamp.ms(sess.updated_at))
        let branchShort = shortBranchName(sess.git_branch)

        return Button {
            Haptics.tap()
            path.append(.agyChat(server: server.id, sessionID: sess.id, projectID: sess.project_id, title: sess.title))
        } label: {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 7) {
                    if sess.busy {
                        Spinner(size: 10, tint: Theme.fg).frame(width: 14, height: 14)
                    } else if isWaiting {
                        Circle().fill(Theme.warnDot).frame(width: 7, height: 7).frame(width: 14, height: 14)
                    } else if showAgentIcon {
                        AgentIcon(id: normalizedAgent(sess), size: 15)
                    } else {
                        Circle().fill(Theme.fg4.opacity(0.45)).frame(width: 6, height: 6).frame(width: 10, height: 10)
                    }

                    Text(sess.title.isEmpty ? "新对话" : sess.title)
                        .font(.system(size: 14.5, weight: isHighlighted ? .semibold : .regular))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    if showBranchTag && !branchShort.isEmpty {
                        HStack(spacing: 2.5) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 8.5))
                            Text(branchShort)
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.fg3)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Theme.s2, in: Capsule())
                    }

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
    @State private var showingFolderPicker = false

    var onCreated: (AgySessionSummary) -> Void

    init(workspace: HostWorkspaceStore, initialProjectID: String?, initialAgentID: String?, onCreated: @escaping (AgySessionSummary) -> Void) {
        self.workspace = workspace
        let projs = workspace.agy.projects
        let defaultProj = initialProjectID ?? projs.first?.id ?? ""
        let installed = workspace.agy.installedAgents
        let defaultAg: String = {
            if let initAg = initialAgentID, installed.contains(where: { $0.id == initAg }) {
                return initAg
            }
            if installed.contains(where: { $0.id == workspace.agy.activeAgentID }) {
                return workspace.agy.activeAgentID
            }
            return installed.first?.id ?? ""
        }()
        self._selectedProjectID = State(initialValue: defaultProj)
        self._selectedAgentID = State(initialValue: defaultAg)
        self.onCreated = onCreated
    }

    private var agentOptions: [AgyAgentCLI] {
        // 有什么显示什么：只展示宿主机实际已安装的 Coding CLI
        workspace.agy.installedAgents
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
                        HStack {
                            Text("项目文件夹")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.fg3)
                            Spacer()
                            Button {
                                Haptics.tap()
                                showingFolderPicker = true
                            } label: {
                                Label("选择文件夹", systemImage: "folder.badge.plus")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.fg2)
                            }
                            .buttonStyle(.plain)
                        }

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

                        if agentOptions.isEmpty {
                            Text("当前主机暂未检测到已安装的 Coding CLI")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.fg3)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(agentOptions) { agent in
                                    let active = selectedAgentID == agent.id
                                    Button {
                                        Haptics.tap()
                                        selectedAgentID = agent.id
                                    } label: {
                                        HStack(spacing: 9) {
                                            AgentIcon(id: agent.id, size: 22)
                                            Text(agent.name)
                                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                                .foregroundStyle(Theme.fg)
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
                                }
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
                    .disabled(creating || selectedProjectID.isEmpty || selectedAgentID.isEmpty || agentOptions.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
        .sheet(isPresented: $showingFolderPicker) {
            RemoteFolderPickerSheet(workspace: workspace) { created in
                selectedProjectID = created.id
            }
        }
        .task {
            if workspace.agy.projects.isEmpty || workspace.agy.status == nil {
                await workspace.agy.loadAll()
            }
            if selectedProjectID.isEmpty {
                selectedProjectID = workspace.agy.projects.first?.id ?? ""
            }
            if selectedAgentID.isEmpty || !workspace.agy.installedAgents.contains(where: { $0.id == selectedAgentID }) {
                selectedAgentID = workspace.agy.installedAgents.first?.id ?? ""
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
    @State private var showingModelPicker = false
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
        if !chat.projectID.isEmpty,
           let byID = workspace.agy.projects.first(where: { $0.id == chat.projectID }) {
            return byID
        }
        let normCwd = Self.normalizedPath(chat.cwd)
        let normRepo = Self.normalizedPath(chat.gitRepoRoot)
        if let exact = workspace.agy.projects.first(where: {
            let pp = Self.normalizedPath($0.path)
            let pr = Self.normalizedPath($0.git_repo_root ?? "")
            return (!normCwd.isEmpty && pp == normCwd)
                || (!normRepo.isEmpty && (pr == normRepo || pp == normRepo))
        }) {
            return exact
        }
        return nil
    }

    private static func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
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
        if let m = workspace.agy.status?.models, !m.isEmpty, workspace.agy.status?.default_agent == chat.agentID {
            return m
        }
        return []
    }

    private var modelFamilies: [CodingModelFamily] {
        CodingAgentMeta.groupModels(effectiveModels, agentID: chat.agentID)
    }

    private var currentEffortLevel: CodingEffortLevel {
        if let fam = modelFamilies.first(where: { $0.matches(modelID: chat.model) }),
           let fromID = fam.effort(for: chat.model) {
            return fromID
        }
        if let parsed = CodingEffortLevel.parseVariant(id: chat.model, name: chat.model) {
            return parsed.effort
        }
        return CodingEffortLevel.from(chat.thinkingDepth)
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
                fallbackCwd: chat.cwd,
                fallbackRepoRoot: chat.gitRepoRoot,
                fallbackBranch: chat.gitBranch,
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
        .sheet(isPresented: $showingModelPicker) {
            CodingModelPickerSheet(
                agentID: chat.agentID,
                agentName: CodingAgentMeta.displayName(chat.agentID, fallback: chat.agentName),
                models: effectiveModels,
                currentModelID: chat.model,
                currentEffort: currentEffortLevel,
                currentFastMode: chat.fastMode
            ) { nextModel, nextEffort, nextFast in
                Task {
                    do {
                        try await chat.setConfig(
                            model: nextModel,
                            thinkingDepth: nextEffort?.rawValue,
                            fastMode: nextFast
                        )
                    } catch {
                        actionError = error.localizedDescription
                    }
                }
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
                let activeBranch: String = {
                    let direct = chat.gitBranch.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !direct.isEmpty { return direct }
                    if let sBranch = workspace.agy.sessions.first(where: { $0.id == chat.sessionID })?.git_branch?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !sBranch.isEmpty {
                        return sBranch
                    }
                    return currentProject?.branch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }()
                AgentIcon(id: chat.agentID, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.title.isEmpty ? "新对话" : chat.title)
                        .font(.system(size: activeBranch.isEmpty ? 15 : 14, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if !activeBranch.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9, weight: .semibold))
                            Text(activeBranch)
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.fg3)
                    }
                }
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
        let effort = currentEffortLevel
        let showEffort = !activeEffortOptions.isEmpty
        let supportsFast = CodingAgentMeta.supportsFastMode(agentID: chat.agentID, modelID: chat.model)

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

                    // 模型 + Effort 强度 + Fast 模式（支持机型/订阅时展示）面板入口
                    Button {
                        Haptics.tap()
                        focused = false
                        showingModelPicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(shortModelDisplay)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if showEffort {
                                Text("· \(effort.label)")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(effort == .xhigh || effort == .max ? Theme.fg : Theme.fg3)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .layoutPriority(1)
                            }

                            if supportsFast && chat.fastMode {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(Theme.warn)
                                    .fixedSize()
                            }

                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.fg4)
                                .fixedSize()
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

    private var activeEffortOptions: [CodingEffortLevel] {
        if let fam = modelFamilies.first(where: { $0.matches(modelID: chat.model) }) {
            return fam.supportedEfforts
        }
        return CodingAgentMeta.defaultEfforts(for: chat.agentID, modelID: chat.model)
    }

    private var shortModelDisplay: String {
        if let fam = modelFamilies.first(where: { $0.matches(modelID: chat.model) }) {
            return fam.name.replacingOccurrences(of: "Claude ", with: "")
        }
        if let parsed = CodingEffortLevel.parseVariant(id: chat.model, name: chat.model) {
            return parsed.baseName.replacingOccurrences(of: "Claude ", with: "")
        }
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
    var rootPath: String = ""
    var onSelectFile: (AgyFileEntry) -> Void

    @State private var cache: [String: [AgyFileEntry]] = [:]
    @State private var expandedDirs: Set<String> = []
    @State private var loadingDirs: Set<String> = []
    @State private var loadError: String?

    private var taskKey: String { "\(projectID)|\(rootPath)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if projectID.isEmpty && rootPath.isEmpty {
                Text("暂未绑定工作目录")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg3)
                    .padding(8)
            } else if let loadError, cache[""] == nil {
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
        .task(id: taskKey) {
            expandedDirs = []
            loadError = nil
            // Local-First：优先立即渲染本地缓存的项目树，再后台静默拉取最新目录与 Git 状态
            if let cachedRoot = workspace.cachedFiles(projectID: projectID, rootPath: rootPath, dir: "") {
                cache = ["": cachedRoot]
            } else {
                cache = [:]
            }
            await loadDirectory("")
        }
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
                            if cache[relPath] == nil, let cached = workspace.cachedFiles(projectID: projectID, rootPath: rootPath, dir: relPath) {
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

// MARK: - Coding 右侧边栏（项目树 + 当前项目 Git 分区 + 同项目历史对话按 Git 分区切换）

struct CodingSidebarDrawer: View {
    let workspace: HostWorkspaceStore
    let project: AgyProject?
    let fallbackProjectID: String
    var fallbackCwd: String = ""
    var fallbackRepoRoot: String = ""
    var fallbackBranch: String = ""
    let currentSessionID: String
    @Binding var isPresented: Bool
    var onSelectFile: (String) -> Void
    var onSelectSession: (AgySessionSummary) -> Void
    var onCreateSession: (String?) -> Void

    private struct DrawerBranchGroup: Identifiable {
        let id: String
        let branchName: String
        let worktreePath: String
        let isMain: Bool
        let sessions: [AgySessionSummary]
    }

    @State private var dragOffset: CGFloat = 0
    @State private var worktrees: [AgyGitWorktree] = []
    @State private var selectedWorktreePath: String = ""
    @State private var groupHistoryByBranch = false
    @State private var collapsedBranches: Set<String> = []

    private var currentSessionSummary: AgySessionSummary? {
        workspace.agy.sessions.first(where: { $0.id == currentSessionID })
    }

    private func normalizedPath(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private var targetProjectID: String { project?.id ?? fallbackProjectID }

    private var effectiveCwd: String {
        for cand in [fallbackCwd, currentSessionSummary?.git_worktree ?? "", currentSessionSummary?.cwd ?? "", project?.path ?? ""] {
            let n = normalizedPath(cand)
            if !n.isEmpty { return n }
        }
        return ""
    }

    private var effectiveRepoRoot: String {
        for cand in [project?.git_repo_root ?? "", fallbackRepoRoot, currentSessionSummary?.git_repo_root ?? ""] {
            let n = normalizedPath(cand)
            if !n.isEmpty { return n }
        }
        return ""
    }

    private var activeTreeRoot: String {
        let picked = normalizedPath(selectedWorktreePath)
        if !picked.isEmpty { return picked }
        if !effectiveCwd.isEmpty { return effectiveCwd }
        return normalizedPath(project?.path ?? "")
    }

    private var displayProjectName: String {
        if let name = project?.name, !name.isEmpty { return name }
        if !effectiveRepoRoot.isEmpty { return Fmt.base(effectiveRepoRoot) }
        if !effectiveCwd.isEmpty { return Fmt.base(effectiveCwd) }
        return "项目工作区"
    }

    private var displayBranch: String? {
        if let wt = worktrees.first(where: { normalizedPath($0.path) == activeTreeRoot }), !wt.branch.isEmpty {
            return wt.branch
        }
        for cand in [fallbackBranch, currentSessionSummary?.git_branch ?? "", project?.branch ?? ""] {
            let b = cand.trimmingCharacters(in: .whitespacesAndNewlines)
            if !b.isEmpty { return b }
        }
        return nil
    }

    private var sameProjectSessions: [AgySessionSummary] {
        let targetRepo = effectiveRepoRoot
        let targetCwd = effectiveCwd
        let normProjPath = normalizedPath(project?.path ?? "")
        return workspace.agy.sessions.filter { s in
            let sRepo = normalizedPath(s.git_repo_root ?? "")
            let sCwd = normalizedPath(s.cwd)
            if !targetRepo.isEmpty && !sRepo.isEmpty && sRepo == targetRepo {
                return true
            }
            if !targetProjectID.isEmpty && s.project_id == targetProjectID {
                return true
            }
            if !normProjPath.isEmpty && (sCwd == normProjPath || sRepo == normProjPath) {
                return true
            }
            if !targetCwd.isEmpty && sCwd == targetCwd {
                return true
            }
            return false
        }
        .sorted { $0.updated_at > $1.updated_at }
    }

    private var projectAgentGroups: [(agentID: String, items: [AgySessionSummary])] {
        var bucket: [String: [AgySessionSummary]] = [:]
        for s in sameProjectSessions {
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

    private var projectBranchGroups: [DrawerBranchGroup] {
        let repoKey = effectiveRepoRoot
        var buckets: [String: (branch: String, wtPath: String, isMain: Bool, items: [AgySessionSummary])] = [:]
        var order: [String] = []

        for s in sameProjectSessions {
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
            let isMain = (!repoKey.isEmpty && wtPath == repoKey) || branch == "main" || branch == "master"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (branch: label, wtPath: wtPath, isMain: isMain, items: [])
            }
            buckets[key]?.items.append(s)
        }

        let built = order.compactMap { key -> DrawerBranchGroup? in
            guard let b = buckets[key], !b.items.isEmpty else { return nil }
            let sorted = b.items.sorted { $0.updated_at > $1.updated_at }
            return DrawerBranchGroup(id: key, branchName: b.branch, worktreePath: b.wtPath, isMain: b.isMain, sessions: sorted)
        }
        return built.sorted { a, b in
            if a.isMain != b.isMain { return a.isMain }
            let ta = a.sessions.first?.updated_at ?? ""
            let tb = b.sessions.first?.updated_at ?? ""
            if ta != tb { return ta > tb }
            return a.branchName.localizedStandardCompare(b.branchName) == .orderedAscending
        }
    }

    private var hasGitBranches: Bool {
        projectBranchGroups.count > 1 || projectBranchGroups.contains(where: { !$0.isMain && !$0.branchName.isEmpty })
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
                        VStack(alignment: .leading, spacing: 20) {
                            projectTreeSection
                            if !worktrees.isEmpty {
                                gitWorktreesSection
                            }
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
                if selectedWorktreePath.isEmpty {
                    selectedWorktreePath = effectiveCwd
                }
                Task {
                    async let sessTask: Void = workspace.agy.refreshSessions()
                    async let wtTask = workspace.agy.loadWorktrees(
                        projectID: targetProjectID,
                        path: activeTreeRoot.isEmpty ? effectiveRepoRoot : activeTreeRoot
                    )
                    let (_, fetched) = await (sessTask, wtTask)
                    worktrees = fetched
                }
            }
        }
        .onChange(of: currentSessionID) { _, _ in
            selectedWorktreePath = effectiveCwd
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
                    Text(displayProjectName)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if let branch = displayBranch, !branch.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9.5, weight: .medium))
                            Text(branch)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.fg3)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Theme.s2, in: Capsule())
                    }
                }
                if !activeTreeRoot.isEmpty {
                    Text(activeTreeRoot)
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

            LiveProjectTreeView(workspace: workspace, projectID: targetProjectID, rootPath: activeTreeRoot) { entry in
                onSelectFile(entry.path ?? entry.name)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var gitWorktreesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Git 分区")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                Text("\(worktrees.count)")
                    .font(.system(size: 11.5).monospacedDigit())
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
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isSelected ? Theme.fg : Theme.fg3)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(wt.branch)
                                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(isSelected ? Theme.fg : Theme.fg2)
                                        .lineLimit(1)
                                    if wt.is_main {
                                        Text("主分支")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Theme.fg3)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1)
                                            .background(Theme.s3, in: Capsule())
                                    }
                                }
                                Text(wt.path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.fg4)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 4)

                            if let changed = wt.changed_files, changed > 0 {
                                Text("\(changed)")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.fg3)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Theme.s3, in: Capsule())
                            }

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Theme.fg)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if idx < worktrees.count - 1 {
                        Divider().overlay(Theme.line).padding(.leading, 41)
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var sameProjectAgentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("同项目历史对话")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                if hasGitBranches {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) {
                            groupHistoryByBranch.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(groupHistoryByBranch ? Theme.onAccent : Theme.fg3)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(groupHistoryByBranch ? Theme.accent : Theme.s2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("按 Git 分区展开对话")
                }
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

            if sameProjectSessions.isEmpty {
                Text("该项目暂无其他对话")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.fg3)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            } else if groupHistoryByBranch && hasGitBranches {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(projectBranchGroups) { bg in
                        let isOpen = !collapsedBranches.contains(bg.id)
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                Haptics.tap()
                                withAnimation(.snappy(duration: 0.18)) {
                                    if isOpen { collapsedBranches.insert(bg.id) }
                                    else { collapsedBranches.remove(bg.id) }
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Theme.fg4)
                                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                                        .frame(width: 12)
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.fg2)
                                    Text(bg.branchName)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.fg)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(bg.sessions.count)")
                                        .font(.system(size: 11.5).monospacedDigit())
                                        .foregroundStyle(Theme.fg4)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9.5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isOpen {
                                ForEach(bg.sessions) { sess in
                                    drawerSessionRow(sess, showAgentIcon: true, showBranchBadge: false)
                                }
                                .padding(.bottom, 6)
                            }
                        }
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                }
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
                                drawerSessionRow(sess, showAgentIcon: false, showBranchBadge: hasGitBranches)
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

    private func drawerSessionRow(_ sess: AgySessionSummary, showAgentIcon: Bool, showBranchBadge: Bool) -> some View {
        let isCurrent = sess.id == currentSessionID
        let aid = (sess.agent ?? "agy").lowercased()
        let branch = (sess.git_branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return Button { onSelectSession(sess) } label: {
            HStack(spacing: 8) {
                if showAgentIcon {
                    AgentIcon(id: aid.isEmpty ? "agy" : aid, size: 17)
                } else {
                    Circle()
                        .fill(isCurrent ? Theme.fg : Theme.fg4.opacity(0.4))
                        .frame(width: 6, height: 6)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(sess.title.isEmpty ? "新对话" : sess.title)
                        .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? Theme.fg : Theme.fg2)
                        .lineLimit(1)
                    if showBranchBadge && !branch.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 9))
                            Text(branch)
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.fg4)
                    }
                }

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
}

// MARK: - Coding 模型与 Effort 推理强度选择面板（对齐原生 CLI Switch Model + Effort 滑轨 + 条件 Fast 模式）

struct CodingModelPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let agentID: String
    let agentName: String
    let families: [CodingModelFamily]
    let allowFastMode: Bool
    let onApply: (_ modelID: String?, _ effort: CodingEffortLevel?, _ fastMode: Bool?) -> Void

    @State private var searchText = ""
    @State private var selectedFamilyID: String
    @State private var selectedEffort: CodingEffortLevel
    @State private var fastMode: Bool

    init(
        agentID: String,
        agentName: String,
        models: [AgyModelOption],
        currentModelID: String,
        currentEffort: CodingEffortLevel,
        currentFastMode: Bool = false,
        allowFastMode: Bool = true,
        allowDefault: Bool = false,
        onApply: @escaping (_ modelID: String?, _ effort: CodingEffortLevel?, _ fastMode: Bool?) -> Void
    ) {
        self.agentID = agentID
        self.agentName = agentName
        self.allowFastMode = allowFastMode
        var grouped = CodingAgentMeta.groupModels(models, agentID: agentID)
        if allowDefault {
            grouped.removeAll { $0.id.isEmpty || $0.id.lowercased() == "default" }
            let defaultFamily = CodingModelFamily(
                id: "",
                name: "默认模型",
                effortModelIDs: [:],
                directModelID: "",
                supportedEfforts: CodingAgentMeta.defaultEfforts(for: agentID, modelID: "")
            )
            grouped.insert(defaultFamily, at: 0)
        }
        let normCurrent = currentModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveCurrent = normCurrent.lowercased() == "default" ? "" : normCurrent
        if !effectiveCurrent.isEmpty && !grouped.contains(where: { $0.matches(modelID: effectiveCurrent) }) {
            grouped.append(
                CodingModelFamily(
                    id: effectiveCurrent,
                    name: CodingAgentMeta.stripParenthetical(effectiveCurrent),
                    effortModelIDs: [:],
                    directModelID: effectiveCurrent,
                    supportedEfforts: CodingAgentMeta.defaultEfforts(for: agentID, modelID: effectiveCurrent)
                )
            )
        }
        self.families = grouped
        self.onApply = onApply

        let matched = grouped.first(where: { $0.matches(modelID: effectiveCurrent) }) ?? grouped.first
        self._selectedFamilyID = State(initialValue: matched?.id ?? effectiveCurrent)
        let rawEffort = matched?.effort(for: effectiveCurrent) ?? currentEffort
        let eff: CodingEffortLevel = {
            guard let sup = matched?.supportedEfforts, !sup.isEmpty else { return rawEffort }
            if sup.contains(rawEffort) { return rawEffort }
            return sup.contains(.high) ? .high : (sup.contains(.medium) ? .medium : sup[0])
        }()
        self._selectedEffort = State(initialValue: eff)
        self._fastMode = State(initialValue: allowFastMode ? currentFastMode : false)
    }

    private var selectedFamily: CodingModelFamily? {
        families.first(where: { $0.id == selectedFamilyID })
    }

    private var activeEfforts: [CodingEffortLevel] {
        if let fam = selectedFamily {
            return fam.supportedEfforts
        }
        return CodingAgentMeta.defaultEfforts(for: agentID, modelID: selectedFamilyID)
    }

    private var resolvedModelID: String {
        selectedFamily?.resolvedModelID(for: selectedEffort) ?? selectedFamilyID
    }

    private var supportsFast: Bool {
        allowFastMode && CodingAgentMeta.supportsFastMode(agentID: agentID, modelID: resolvedModelID)
    }

    private var filteredFamilies: [CodingModelFamily] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return families }
        return families.filter {
            $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if families.count > 6 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.fg3)
                            TextField("搜索模型…", text: $searchText)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.fg)
                            if !searchText.isEmpty {
                                Button {
                                    searchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // 1. 模型列表（上方可滚动，基础模型家族去重展示）
                    if !filteredFamilies.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("模型")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(filteredFamilies.enumerated()), id: \.element.id) { idx, fam in
                                    let isSelected = fam.id == selectedFamilyID
                                    Button {
                                        Haptics.tap()
                                        withAnimation(.snappy(duration: 0.18)) {
                                            selectedFamilyID = fam.id
                                            if !fam.supportedEfforts.isEmpty && !fam.supportedEfforts.contains(selectedEffort) {
                                                selectedEffort = fam.supportedEfforts.contains(.high)
                                                    ? .high
                                                    : (fam.supportedEfforts.contains(.medium) ? .medium : fam.supportedEfforts[0])
                                            }
                                            if !CodingAgentMeta.supportsFastMode(agentID: agentID, modelID: fam.resolvedModelID(for: selectedEffort)) {
                                                fastMode = false
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Text(fam.name)
                                                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(isSelected ? Theme.fg : Theme.fg2)
                                                .lineLimit(1)

                                            if isSelected {
                                                Text("当前")
                                                    .font(.system(size: 10.5, weight: .medium))
                                                    .foregroundStyle(Theme.fg3)
                                                    .padding(.horizontal, 6.5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Theme.s3, in: Capsule())
                                            }

                                            Spacer(minLength: 4)

                                            if isSelected {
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

                                    if idx < filteredFamilies.count - 1 {
                                        Rectangle()
                                            .fill(Theme.line)
                                            .frame(height: 0.5)
                                            .padding(.leading, 14)
                                    }
                                }
                            }
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // 2. Effort 推理强度 + Fast 模式常驻底部可见（对齐 agy Switch Model 布局，无需翻滚即可直接调整）
                if !activeEfforts.isEmpty || supportsFast {
                    VStack(alignment: .leading, spacing: 12) {
                        Rectangle()
                            .fill(Theme.line)
                            .frame(height: 0.5)

                        VStack(alignment: .leading, spacing: 12) {
                            if !activeEfforts.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("Effort")
                                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(Theme.fg3)
                                        Spacer()
                                        Text(selectedEffort.label)
                                            .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(effortAccentColor(for: selectedEffort))
                                    }

                                    effortTrack(options: activeEfforts)

                                    Text(selectedEffort.description)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.fg3)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }

                            if supportsFast {
                                HStack(spacing: 11) {
                                    Image(systemName: fastMode ? "bolt.fill" : "bolt")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(fastMode ? Theme.warn : Theme.fg2)
                                        .frame(width: 30, height: 30)
                                        .background(Theme.s3, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Fast 模式")
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(Theme.fg)
                                        Text("优先高速通道（约 1.5–2.5× 提速），仅部分订阅与模型支持")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(Theme.fg3)
                                            .lineLimit(2)
                                    }

                                    Spacer(minLength: 6)

                                    Toggle("", isOn: $fastMode)
                                        .labelsHidden()
                                        .tint(Theme.accent)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 12)
                    }
                    .background(Theme.homeCanvas)
                }
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle("\(agentName) 模型设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        Haptics.tap()
                        let targetModel = resolvedModelID.isEmpty ? nil : resolvedModelID
                        let targetEffort: CodingEffortLevel? = activeEfforts.isEmpty ? nil : selectedEffort
                        let targetFast: Bool? = supportsFast ? fastMode : false
                        onApply(targetModel, targetEffort, targetFast)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.fraction(0.72), .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
    }

    private func effortAccentColor(for level: CodingEffortLevel) -> Color {
        CodingAgentMeta.effortAccentColor(for: level)
    }

    private func effortTrack(options: [CodingEffortLevel]) -> some View {
        let activeIdx = options.firstIndex(of: selectedEffort) ?? 0
        let frac: CGFloat = options.count > 1 ? CGFloat(activeIdx) / CGFloat(options.count - 1) : 1
        let itemWidth: CGFloat = 54
        let sideInset: CGFloat = itemWidth / 2

        return VStack(spacing: 8) {
            GeometryReader { geo in
                let usable = max(1, geo.size.width - sideInset * 2)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.line2)
                        .frame(height: 3.5)
                        .padding(.horizontal, sideInset)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.88, green: 0.14, blue: 0.18),
                                    Color(red: 0.74, green: 0.08, blue: 0.68),
                                    Color(red: 0.60, green: 0.08, blue: 0.90),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, usable * frac), height: 3.5)
                        .padding(.leading, sideInset)

                    HStack(spacing: 0) {
                        ForEach(Array(options.enumerated()), id: \.element.id) { idx, level in
                            let reached = idx <= activeIdx
                            let isCurrent = idx == activeIdx
                            ZStack {
                                if isCurrent {
                                    Circle()
                                        .strokeBorder(effortAccentColor(for: level), lineWidth: 2)
                                        .frame(width: 22, height: 22)
                                }
                                Circle()
                                    .fill(reached ? effortAccentColor(for: level) : Theme.fg4.opacity(0.45))
                                    .frame(width: isCurrent ? 12 : 10, height: isCurrent ? 12 : 10)
                            }
                            .frame(width: itemWidth, height: 30)

                            if idx < options.count - 1 {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard options.count > 1 else { return }
                            let raw = (value.location.x - sideInset) / usable
                            let clamped = min(1, max(0, raw))
                            let idx = Int(round(clamped * CGFloat(options.count - 1)))
                            let target = options[min(options.count - 1, max(0, idx))]
                            if target != selectedEffort {
                                Haptics.tap()
                                withAnimation(.snappy(duration: 0.16)) {
                                    selectedEffort = target
                                }
                            }
                        }
                )
            }
            .frame(height: 30)

            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element.id) { idx, level in
                    let isCurrent = idx == activeIdx
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.18)) {
                            selectedEffort = level
                        }
                    } label: {
                        Text(level.label)
                            .font(.system(size: 13, weight: isCurrent ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(isCurrent ? effortAccentColor(for: level) : Theme.fg3)
                            .frame(width: itemWidth)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .buttonStyle(.plain)
                    if idx < options.count - 1 {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}
