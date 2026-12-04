import Foundation
import Observation
import SwiftUI

// MARK: - Coding 工作台（直连官方 Coding CLI）数据模型

struct AgyGitWorktree: Codable, Hashable, Identifiable {
    var path: String
    var name: String
    var branch: String
    var is_main: Bool
    var changed_files: Int?
    var diff_summary: String?
    var id: String { path }
}

struct AgyModeOption: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var description: String?
}

struct AgyModelOption: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

struct AgyCommandOption: Codable, Hashable, Identifiable {
    var name: String
    var description: String?
    var input_hint: String?
    var id: String { name }
}

struct AgyQueuedPrompt: Hashable, Identifiable {
    var id: String
    var text: String
    var behavior: String

    init(_ j: JSON) {
        id = j["id"].str
        text = j["text"].str
        behavior = j["behavior"].str.isEmpty ? "follow_up" : j["behavior"].str
    }
}

struct AgyAgentCLI: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var installed: Bool
    var path: String?
    var version: String?
    var modes: [AgyModeOption]?
    var models: [AgyModelOption]?
    var efforts: [String]?
    var default_mode: String?
    var default_model: String?
}

struct AgyStatus: Codable, Equatable {
    var installed: Bool
    var default_agent: String?
    var agents: [AgyAgentCLI]?
    var path: String?
    var agent_version: String?
    var projects_root: String
    var modes: [AgyModeOption]
    var models: [AgyModelOption]
    var commands: [AgyCommandOption]?
    var default_mode: String
    var default_model: String?
    var error: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
        default_agent = try? c.decodeIfPresent(String.self, forKey: .default_agent)
        agents = try? c.decodeIfPresent([AgyAgentCLI].self, forKey: .agents)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        agent_version = try? c.decodeIfPresent(String.self, forKey: .agent_version)
        projects_root = (try? c.decodeIfPresent(String.self, forKey: .projects_root)) ?? ""
        modes = (try? c.decodeIfPresent([AgyModeOption].self, forKey: .modes)) ?? []
        models = (try? c.decodeIfPresent([AgyModelOption].self, forKey: .models)) ?? []
        commands = try? c.decodeIfPresent([AgyCommandOption].self, forKey: .commands)
        default_mode = (try? c.decodeIfPresent(String.self, forKey: .default_mode)) ?? "auto"
        default_model = try? c.decodeIfPresent(String.self, forKey: .default_model)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }
}

struct AgyProject: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var path: String
    var managed: Bool
    var created_at: String?
    var branch: String?
    var git_repo_root: String?
    var changed_files: Int?
    var diff_summary: String?

    init(
        id: String,
        name: String,
        path: String,
        managed: Bool = false,
        created_at: String? = nil,
        branch: String? = nil,
        git_repo_root: String? = nil,
        changed_files: Int? = nil,
        diff_summary: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.managed = managed
        self.created_at = created_at
        self.branch = branch
        self.git_repo_root = git_repo_root
        self.changed_files = changed_files
        self.diff_summary = diff_summary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        managed = (try? c.decodeIfPresent(Bool.self, forKey: .managed)) ?? false
        created_at = try? c.decodeIfPresent(String.self, forKey: .created_at)
        branch = try? c.decodeIfPresent(String.self, forKey: .branch)
        git_repo_root = try? c.decodeIfPresent(String.self, forKey: .git_repo_root)
        changed_files = try? c.decodeIfPresent(Int.self, forKey: .changed_files)
        diff_summary = try? c.decodeIfPresent(String.self, forKey: .diff_summary)
    }
}

struct AgyDirShortcut: Codable, Hashable, Identifiable {
    var name: String
    var path: String
    var kind: String
    var already_linked: Bool
    var id: String { path }

    init(name: String, path: String, kind: String = "shortcut", already_linked: Bool = false) {
        self.name = name
        self.path = path
        self.kind = kind
        self.already_linked = already_linked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "shortcut"
        already_linked = (try? c.decodeIfPresent(Bool.self, forKey: .already_linked)) ?? false
    }
}

struct AgyDirEntry: Codable, Hashable, Identifiable {
    var name: String
    var path: String
    var is_git: Bool
    var already_linked: Bool
    var hidden: Bool
    var id: String { path }

    init(name: String, path: String, is_git: Bool = false, already_linked: Bool = false, hidden: Bool = false) {
        self.name = name
        self.path = path
        self.is_git = is_git
        self.already_linked = already_linked
        self.hidden = hidden
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        is_git = (try? c.decodeIfPresent(Bool.self, forKey: .is_git)) ?? false
        already_linked = (try? c.decodeIfPresent(Bool.self, forKey: .already_linked)) ?? false
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
    }
}

struct AgyDirBrowseResult: Codable, Hashable {
    var path: String
    var parent: String
    var home: String?
    var projects_root: String?
    var can_select: Bool
    var already_linked: Bool
    var is_git: Bool
    var shortcuts: [AgyDirShortcut]
    var discovered: [AgyDirShortcut]
    var entries: [AgyDirEntry]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
        parent = (try? c.decodeIfPresent(String.self, forKey: .parent)) ?? ""
        home = try? c.decodeIfPresent(String.self, forKey: .home)
        projects_root = try? c.decodeIfPresent(String.self, forKey: .projects_root)
        can_select = (try? c.decodeIfPresent(Bool.self, forKey: .can_select)) ?? false
        already_linked = (try? c.decodeIfPresent(Bool.self, forKey: .already_linked)) ?? false
        is_git = (try? c.decodeIfPresent(Bool.self, forKey: .is_git)) ?? false
        shortcuts = (try? c.decodeIfPresent([AgyDirShortcut].self, forKey: .shortcuts)) ?? []
        discovered = (try? c.decodeIfPresent([AgyDirShortcut].self, forKey: .discovered)) ?? []
        entries = (try? c.decodeIfPresent([AgyDirEntry].self, forKey: .entries)) ?? []
    }
}

struct AgyFileEntry: Codable, Hashable, Identifiable {
    var name: String
    var path: String?
    var is_dir: Bool
    var size: Int?
    var git_status: String?
    var id: String { path ?? name }

    init(name: String, path: String? = nil, is_dir: Bool = false, size: Int? = nil, git_status: String? = nil) {
        self.name = name
        self.path = path
        self.is_dir = is_dir
        self.size = size
        self.git_status = git_status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        is_dir = (try? c.decodeIfPresent(Bool.self, forKey: .is_dir)) ?? false
        size = try? c.decodeIfPresent(Int.self, forKey: .size)
        git_status = try? c.decodeIfPresent(String.self, forKey: .git_status)
    }
}

struct AgySessionSummary: Codable, Hashable, Identifiable {
    var id: String
    var project_id: String
    var cwd: String
    var git_branch: String?
    var git_repo_root: String?
    var git_worktree: String?
    var agent: String?
    var agent_name: String?
    var title: String
    var mode: String
    var model: String?
    var thinking_depth: String?
    var fast_mode: Bool?
    var busy: Bool
    var pending_permissions: Int
    var queued_count: Int?
    var updated_at: String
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
    var id: String
    var name: String
    var effortModelIDs: [CodingEffortLevel: String]
    var directModelID: String?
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
        case "claude", "claude-code": return "Claude Code"
        case "codex", "openai": return "Codex"
        case "gemini", "gemini-cli": return "Gemini CLI"
        case "opencode": return "OpenCode"
        case "grok", "grok-cli": return "Grok CLI"
        case "pi": return "Pi"
        default: return id.capitalized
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

    static func stripParenthetical(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (open, close) in [("（", "）"), ("(", ")")] {
            while let start = s.range(of: open), let end = s.range(of: close, range: start.upperBound..<s.endIndex) {
                s.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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

struct AgyToolCall: Hashable, Identifiable {
    var id: String
    var name: String
    var title: String
    var kind: String
    var status: String
    var detail: String
    var output: String

    init(_ j: JSON) {
        id = j["id"].str
        name = j["name"].str
        title = j["title"].str
        kind = j["kind"].str
        status = j["status"].str
        detail = j["detail"].str
        output = j["output"].str
    }
}

struct AgyMessage: Hashable, Identifiable {
    var id: String
    var role: String
    var text: String
    var thinking: String?
    var thinkingMs: Double?
    var tools: [AgyToolCall]
    var error: String?
    var created: Double

    init(_ j: JSON) {
        id = j["id"].str
        role = j["role"].str
        text = j["text"].str
        thinking = j["thinking"].string
        thinkingMs = j["thinking_ms"].double
        tools = j["tools"].array.map(AgyToolCall.init)
        error = j["error"].string
        created = Stamp.ms(j["created_at"].string)
    }
}

struct AgyPermOption: Hashable, Identifiable {
    var optionId: String
    var name: String
    var kind: String

    var id: String { optionId }

    init(_ j: JSON) {
        optionId = j["optionId"].str
        name = j["name"].str
        kind = j["kind"].str
    }
}

struct AgyPermission: Hashable, Identifiable {
    var id: String
    var sessionID: String
    var toolName: String
    var title: String
    var detail: String
    var options: [AgyPermOption]
    var status: String
    var chosenID: String?

    init(_ j: JSON) {
        id = j["id"].str
        sessionID = j["session_id"].str
        toolName = j["tool_name"].str
        title = j["title"].str
        detail = j["detail"].str
        options = j["options"].array.map(AgyPermOption.init)
        status = j["status"].str
        chosenID = j["chosen_id"].string
    }
}

// MARK: - 单台服务器的 Coding 项目与会话管理

@MainActor
@Observable
final class AgyStore {
    static let allProjectsID = "all"
    static let allAgentsID = "all"

    let server: ServerEntry
    var status: AgyStatus?
    var projects: [AgyProject] = []
    var selectedProjectID: String = ""
    var selectedAgentFilter: String = ""
    var sessions: [AgySessionSummary] = []
    var loading = false
    var error: String?

    init(server: ServerEntry) {
        self.server = server
        let saved = UserDefaults.standard.string(forKey: "mac.agy.project.\(server.id)") ?? ""
        self.selectedProjectID = saved.isEmpty ? Self.allProjectsID : saved
        self.selectedAgentFilter = UserDefaults.standard.string(forKey: "mac.agy.agentFilter.\(server.id)") ?? ""
    }

    var client: ServerClient { server.client }

    var isAllProjects: Bool {
        selectedProjectID.isEmpty || selectedProjectID == Self.allProjectsID
    }

    var activeProject: AgyProject? {
        guard !isAllProjects else { return nil }
        return projects.first(where: { $0.id == selectedProjectID })
    }

    var defaultTargetProject: AgyProject? {
        activeProject ?? projects.first
    }

    var installedAgents: [AgyAgentCLI] {
        (status?.agents ?? []).filter(\.installed)
    }

    var activeAgentID: String {
        status?.default_agent ?? installedAgents.first?.id ?? "agy"
    }

    var effectiveAgentFilter: String {
        if selectedAgentFilter == Self.allAgentsID {
            return Self.allAgentsID
        }
        if !selectedAgentFilter.isEmpty {
            return selectedAgentFilter
        }
        return activeAgentID
    }

    var filteredSessions: [AgySessionSummary] {
        let filterAgent = effectiveAgentFilter.lowercased()
        guard filterAgent != Self.allAgentsID else { return sessions }
        return sessions.filter { s in
            let sAgent = (s.agent?.isEmpty == false ? s.agent! : "agy").lowercased()
            return sAgent == filterAgent
        }
    }

    func setAgentFilter(_ id: String) {
        selectedAgentFilter = id
        UserDefaults.standard.set(id, forKey: "mac.agy.agentFilter.\(server.id)")
    }

    func selectAgent(_ agentID: String) async {
        setAgentFilter(agentID)
        do {
            let st: AgyStatus = try await client.send("POST", "/api/agy/agent", body: ["agent": agentID])
            status = st
            error = nil
        } catch where error.isCancellation {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadAll() async {
        loading = true
        error = nil
        do {
            async let stReq: AgyStatus = client.get("/api/agy/status")
            async let prReq: [AgyProject] = client.get("/api/agy/projects")
            let (st, projs) = try await (stReq, prReq)
            status = st
            projects = projs
            if !isAllProjects && !projs.contains(where: { $0.id == selectedProjectID }) {
                selectProject(Self.allProjectsID)
            }
            let pid = isAllProjects ? Self.allProjectsID : (activeProject?.id ?? Self.allProjectsID)
            sessions = (try? await client.get("/api/agy/sessions", query: [URLQueryItem(name: "project_id", value: pid)])) ?? []
        } catch where error.isCancellation {
            loading = false
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    func refreshStatus() async {
        do {
            let st: AgyStatus = try await client.get("/api/agy/status")
            if status != st {
                status = st
            }
        } catch where error.isCancellation {
            return
        } catch {
            // 静默保留缓存状态
        }
    }

    func selectProject(_ id: String) {
        let next = id.isEmpty ? Self.allProjectsID : id
        selectedProjectID = next
        UserDefaults.standard.set(next, forKey: "mac.agy.project.\(server.id)")
    }

    func refreshSessions() async {
        let pid = isAllProjects ? Self.allProjectsID : (activeProject?.id ?? Self.allProjectsID)
        do {
            sessions = try await client.get("/api/agy/sessions", query: [URLQueryItem(name: "project_id", value: pid)])
            error = nil
        } catch where error.isCancellation {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    func createProject(name: String, path: String) async throws -> AgyProject {
        let p: AgyProject = try await client.send("POST", "/api/agy/projects", body: ["name": name, "path": path])
        if !projects.contains(where: { $0.id == p.id }) {
            projects.append(p)
        }
        selectProject(p.id)
        await refreshSessions()
        return p
    }

    func deleteProject(_ p: AgyProject, deleteFiles: Bool) async throws {
        var q: [URLQueryItem] = []
        if deleteFiles { q.append(URLQueryItem(name: "delete_files", value: "1")) }
        try await client.post("/api/agy/projects/\(p.id)", method: "DELETE", query: q)
        projects.removeAll { $0.id == p.id }
        if selectedProjectID == p.id {
            selectProject(Self.allProjectsID)
        }
        await refreshSessions()
    }

    func browseDirs(path: String = "", showHidden: Bool = false, discover: Bool = false) async throws -> AgyDirBrowseResult {
        var q: [URLQueryItem] = []
        if !path.isEmpty { q.append(URLQueryItem(name: "path", value: path)) }
        if showHidden { q.append(URLQueryItem(name: "show_hidden", value: "1")) }
        if discover { q.append(URLQueryItem(name: "discover", value: "1")) }
        return try await client.get("/api/agy/fs/dirs", query: q)
    }

    func createSubDir(parent: String, name: String) async throws -> AgyDirEntry {
        try await client.send("POST", "/api/agy/fs/dirs", body: ["parent": parent, "name": name])
    }

    func createSession(projectID: String? = nil, mode: String = "", model: String = "", agent: String = "") async throws -> AgySessionSummary {
        guard let pid = (projectID?.isEmpty == false ? projectID : defaultTargetProject?.id) else {
            throw APIError.invalid("请先新建或关联一个项目文件夹")
        }
        let targetAgent = agent.isEmpty ? activeAgentID : agent
        let res = try await client.post("/api/agy/sessions", body: ["project_id": pid, "agent": targetAgent, "mode": mode, "model": model])
        let s = res["session"]
        let summary = AgySessionSummary(
            id: s["id"].str,
            project_id: s["project_id"].str,
            cwd: s["cwd"].str,
            git_branch: s["git_branch"].string,
            git_repo_root: s["git_repo_root"].string,
            git_worktree: s["git_worktree"].string,
            agent: s["agent"].string,
            agent_name: s["agent_name"].string,
            title: s["title"].str.isEmpty ? "新对话" : s["title"].str,
            mode: s["mode"].str.isEmpty ? "auto" : s["mode"].str,
            model: s["model"].string,
            thinking_depth: s["thinking_depth"].string,
            fast_mode: s["fast_mode"].bool,
            busy: s["busy"].bool,
            pending_permissions: Int(s["pending_permissions"].double ?? 0),
            queued_count: s["queued_count"].int,
            updated_at: s["updated_at"].str
        )
        sessions.removeAll { $0.id == summary.id }
        sessions.insert(summary, at: 0)
        return summary
    }

    func loadFiles(projectID: String = "", rootPath: String = "", dir: String = "") async throws -> [AgyFileEntry] {
        var q: [URLQueryItem] = []
        if !dir.isEmpty { q.append(URLQueryItem(name: "dir", value: dir)) }
        if !rootPath.isEmpty || projectID.isEmpty || projectID.hasPrefix("cwd:") {
            if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
            if !rootPath.isEmpty { q.append(URLQueryItem(name: "root", value: rootPath)) }
            return try await client.get("/api/agy/files", query: q)
        }
        let enc = projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectID
        return try await client.get("/api/agy/projects/\(enc)/files", query: q)
    }

    func readFile(projectID: String = "", rootPath: String = "", path: String) async throws -> Data {
        var q = [URLQueryItem(name: "path", value: path)]
        if !rootPath.isEmpty || projectID.isEmpty || projectID.hasPrefix("cwd:") {
            if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
            if !rootPath.isEmpty { q.append(URLQueryItem(name: "root", value: rootPath)) }
            return try await client.data("/api/agy/files", query: q)
        }
        let enc = projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectID
        return try await client.data("/api/agy/projects/\(enc)/files", query: q)
    }

    func loadWorktrees(projectID: String = "", path: String = "") async -> [AgyGitWorktree] {
        var q: [URLQueryItem] = []
        if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
        if !path.isEmpty { q.append(URLQueryItem(name: "path", value: path)) }
        guard !q.isEmpty else { return [] }
        return (try? await client.get("/api/agy/worktrees", query: q)) ?? []
    }

    func deleteSession(_ id: String) async throws {
        try await client.post("/api/agy/sessions/\(id)", method: "DELETE")
        sessions.removeAll { $0.id == id }
    }
}

// MARK: - 单个 Coding 对话的实时 SSE 会话

@MainActor
@Observable
final class AgyChatSession {
    let server: ServerEntry
    let sessionID: String
    let projectID: String

    var title: String
    var cwd = ""
    var gitBranch = ""
    var gitRepoRoot = ""
    var gitWorktree = ""
    var agent = ""
    var agentName = ""
    var mode = "auto"
    var model = ""
    var busy = false
    var ready = false
    var connected = false

    var messages: [AgyMessage] = []
    var permissions: [AgyPermission] = []
    var queue: [AgyQueuedPrompt] = []
    var streaming = ""
    var thinking = ""
    var thinkStart: Double = 0
    var thinkEnd: Double = 0
    var liveTools: [AgyToolCall] = []
    var usedTokens: Int = 0
    var maxTokens: Int = 0
    var modes: [AgyModeOption] = []
    var models: [AgyModelOption] = []
    var commands: [AgyCommandOption] = []
    var draft = ""

    @ObservationIgnored private var streamTask: Task<Void, Never>?

    init(server: ServerEntry, sessionID: String, projectID: String, initialTitle: String) {
        self.server = server
        self.sessionID = sessionID
        self.projectID = projectID
        self.title = initialTitle
    }

    var client: ServerClient { server.client }

    var pendingPermissions: [AgyPermission] {
        permissions.filter { $0.status == "pending" }
    }

    func start() {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let unauth = await self.streamOnce()
                if Task.isCancelled { return }
                self.connected = false
                if unauth {
                    self.streamTask = nil
                    self.server.markNeedsLogin()
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        connected = false
    }

    private func streamOnce() async -> Bool {
        let encoded = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        var req = client.makeRequest("GET", "/api/agy/sessions/\(encoded)/stream",
                                     query: [URLQueryItem(name: "project_id", value: projectID)])
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 90
        do {
            let (statusCode, lines) = try await client.streamLines(for: req)
            if statusCode == 401 { return true }
            guard statusCode == 200 else { return false }
            connected = true
            for try await line in lines {
                guard line.hasPrefix("data:") else { continue }
                var payload = line.dropFirst(5)
                if payload.first == " " { payload = payload.dropFirst() }
                guard let ev = JSON.parse(Data(payload.utf8)) else { continue }
                apply(ev)
            }
        } catch {
            // 外层循环自动重连
        }
        return false
    }

    private func apply(_ ev: JSON) {
        let d = ev["data"]
        switch ev["kind"].str {
        case "snapshot":
            ready = true
            connected = true
            let s = d["session"]
            if !s["title"].str.isEmpty { title = s["title"].str }
            cwd = s["cwd"].str
            if !s["git_branch"].str.isEmpty { gitBranch = s["git_branch"].str }
            if !s["git_repo_root"].str.isEmpty { gitRepoRoot = s["git_repo_root"].str }
            if !s["git_worktree"].str.isEmpty { gitWorktree = s["git_worktree"].str }
            if !s["agent"].str.isEmpty { agent = s["agent"].str }
            if !s["agent_name"].str.isEmpty { agentName = s["agent_name"].str }
            if !s["mode"].str.isEmpty { mode = s["mode"].str }
            model = s["model"].str
            busy = s["busy"].bool
            messages = d["messages"].array.map(AgyMessage.init)
            permissions = d["permissions"].array.map(AgyPermission.init)
            queue = d["queue"].array.map(AgyQueuedPrompt.init)
            streaming = d["streaming"].str
            thinking = d["thinking"].str
            thinkStart = d["think_start"].double ?? 0
            thinkEnd = d["think_end"].double ?? 0
            liveTools = d["live_tools"].array.map(AgyToolCall.init)
            usedTokens = Int(d["used_tokens"].double ?? 0)
            maxTokens = Int(d["max_tokens"].double ?? 0)
            let mds = d["modes"].array.map { AgyModeOption(id: $0["id"].str, name: $0["name"].str, description: $0["description"].string) }
            if !mds.isEmpty { modes = mds }
            let mls = d["models"].array.map { AgyModelOption(id: $0["id"].str, name: $0["name"].str) }
            if !mls.isEmpty { models = mls }
            let cmds = d["commands"].array.map { AgyCommandOption(name: $0["name"].str, description: $0["description"].string, input_hint: $0["input_hint"].string) }
            if !cmds.isEmpty { commands = cmds }

        case "queue.update":
            queue = d.array.map(AgyQueuedPrompt.init)

        case "commands":
            commands = d.array.map { AgyCommandOption(name: $0["name"].str, description: $0["description"].string, input_hint: $0["input_hint"].string) }

        case "message":
            let m = AgyMessage(d)
            if !messages.contains(where: { $0.id == m.id }) {
                messages.append(m)
            }
            if m.role == "assistant" {
                streaming = ""; thinking = ""; thinkStart = 0; thinkEnd = 0; liveTools = []
            }

        case "thinking.delta":
            if thinkStart == 0 { thinkStart = Stamp.now }
            thinkEnd = 0
            thinking += d["text"].str

        case "text.delta":
            if thinkStart > 0 && thinkEnd == 0 { thinkEnd = Stamp.now }
            streaming += d["text"].str

        case "tool.upsert":
            if thinkStart > 0 && thinkEnd == 0 { thinkEnd = Stamp.now }
            let tc = AgyToolCall(d)
            if let i = liveTools.firstIndex(where: { $0.id == tc.id }) {
                liveTools[i] = tc
            } else {
                liveTools.append(tc)
            }

        case "permission.upsert":
            let pr = AgyPermission(d)
            if let i = permissions.firstIndex(where: { $0.id == pr.id }) {
                permissions[i] = pr
            } else {
                permissions.append(pr)
            }

        case "status":
            busy = d["busy"].bool
            if let t = d["title"].string, !t.isEmpty { title = t }

        case "session.meta":
            let s = d["session"]
            if !s["title"].str.isEmpty { title = s["title"].str }
            if !s["git_branch"].str.isEmpty { gitBranch = s["git_branch"].str }
            if !s["git_repo_root"].str.isEmpty { gitRepoRoot = s["git_repo_root"].str }
            if !s["git_worktree"].str.isEmpty { gitWorktree = s["git_worktree"].str }
            if !s["mode"].str.isEmpty { mode = s["mode"].str }
            if !s["model"].str.isEmpty { model = s["model"].str }
            if let u = d["used_tokens"].double, u > 0 { usedTokens = Int(u) }
            if let mx = d["max_tokens"].double, mx > 0 { maxTokens = Int(mx) }

        case "turn.done":
            busy = d["busy"].bool
            streaming = ""; thinking = ""; thinkStart = 0; thinkEnd = 0; liveTools = []

        default:
            break
        }
    }

    // MARK: 操作

    func send(_ text: String, behavior: String? = nil) async throws {
        let encoded = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        var body: [String: Any] = ["project_id": projectID, "text": text]
        if let behavior { body["behavior"] = behavior }
        try await client.post("/api/agy/sessions/\(encoded)/messages", body: body)
    }

    func cancelQueued(_ queueID: String) async throws {
        let sid = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        let qid = queueID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? queueID
        try await client.post("/api/agy/sessions/\(sid)/queue/\(qid)", method: "DELETE")
    }

    func stopPrompt() async throws {
        let encoded = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        try await client.post("/api/agy/sessions/\(encoded)/stop")
    }

    func decide(permID: String, optionID: String) async throws {
        let sid = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        let pid = permID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? permID
        try await client.post("/api/agy/sessions/\(sid)/permissions/\(pid)", body: ["option_id": optionID])
    }

    func setConfig(mode: String? = nil, model: String? = nil) async throws {
        let sid = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        var body: [String: Any] = [:]
        if let mode { body["mode"] = mode }
        if let model { body["model"] = model }
        let out = try await client.post("/api/agy/sessions/\(sid)/config", body: body)
        if !out["mode"].str.isEmpty { self.mode = out["mode"].str }
        if !out["model"].str.isEmpty { self.model = out["model"].str }
    }

    func uploadProjectFile(projectID: String, file: URL) async throws -> Attachment {
        let pid = projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectID
        return try await client.upload("/api/agy/projects/\(pid)/uploads", file: file)
    }

    func uploadProjectData(projectID: String, name: String, data: Data) async throws -> Attachment {
        let pid = projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectID
        return try await client.upload("/api/agy/projects/\(pid)/uploads", name: name, data: data)
    }

    func readProjectFile(projectID: String?, root: String?, path: String) async throws -> Data {
        var qs: [URLQueryItem] = [URLQueryItem(name: "path", value: path)]
        if let root, !root.isEmpty { qs.append(URLQueryItem(name: "root", value: root)) }
        let useFlat = (root != nil && !(root ?? "").isEmpty) || projectID == nil || (projectID ?? "").isEmpty || (projectID ?? "").hasPrefix("cwd:")
        if useFlat {
            if let pid = projectID, !pid.isEmpty { qs.append(URLQueryItem(name: "project_id", value: pid)) }
            return try await client.data("/api/agy/files", query: qs)
        }
        let pid = (projectID ?? "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? (projectID ?? "")
        return try await client.data("/api/agy/projects/\(pid)/files", query: qs)
    }
}
