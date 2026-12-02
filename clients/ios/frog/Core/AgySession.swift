import Foundation
import Observation

// MARK: - 直连 Antigravity CLI (agy) 数据模型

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

    init(id: String, name: String, description: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        description = try? c.decodeIfPresent(String.self, forKey: .description)
    }
}

struct AgyModelOption: Codable, Hashable, Identifiable {
    var id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
    }
}

struct AgyCommandOption: Codable, Hashable, Identifiable {
    var name: String
    var description: String?
    var input_hint: String?
    var id: String { name }

    init(name: String, description: String? = nil, input_hint: String? = nil) {
        self.name = name
        self.description = description
        self.input_hint = input_hint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        input_hint = try? c.decodeIfPresent(String.self, forKey: .input_hint)
    }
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

    init(
        id: String,
        name: String,
        installed: Bool,
        path: String? = nil,
        version: String? = nil,
        modes: [AgyModeOption]? = nil,
        models: [AgyModelOption]? = nil,
        efforts: [String]? = nil,
        default_mode: String? = nil,
        default_model: String? = nil
    ) {
        self.id = id
        self.name = name
        self.installed = installed
        self.path = path
        self.version = version
        self.modes = modes
        self.models = models
        self.efforts = efforts
        self.default_mode = default_mode
        self.default_model = default_model
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? id
        installed = (try? c.decodeIfPresent(Bool.self, forKey: .installed)) ?? false
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        modes = try? c.decodeIfPresent([AgyModeOption].self, forKey: .modes)
        models = try? c.decodeIfPresent([AgyModelOption].self, forKey: .models)
        efforts = try? c.decodeIfPresent([String].self, forKey: .efforts)
        default_mode = try? c.decodeIfPresent(String.self, forKey: .default_mode)
        default_model = try? c.decodeIfPresent(String.self, forKey: .default_model)
    }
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

    init(
        id: String,
        project_id: String,
        cwd: String,
        git_branch: String? = nil,
        git_repo_root: String? = nil,
        git_worktree: String? = nil,
        agent: String? = nil,
        agent_name: String? = nil,
        title: String,
        mode: String,
        model: String? = nil,
        thinking_depth: String? = nil,
        fast_mode: Bool? = nil,
        busy: Bool = false,
        pending_permissions: Int = 0,
        queued_count: Int? = nil,
        updated_at: String = ""
    ) {
        self.id = id
        self.project_id = project_id
        self.cwd = cwd
        self.git_branch = git_branch
        self.git_repo_root = git_repo_root
        self.git_worktree = git_worktree
        self.agent = agent
        self.agent_name = agent_name
        self.title = title
        self.mode = mode
        self.model = model
        self.thinking_depth = thinking_depth
        self.fast_mode = fast_mode
        self.busy = busy
        self.pending_permissions = pending_permissions
        self.queued_count = queued_count
        self.updated_at = updated_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        project_id = (try? c.decodeIfPresent(String.self, forKey: .project_id)) ?? ""
        cwd = (try? c.decodeIfPresent(String.self, forKey: .cwd)) ?? ""
        git_branch = try? c.decodeIfPresent(String.self, forKey: .git_branch)
        git_repo_root = try? c.decodeIfPresent(String.self, forKey: .git_repo_root)
        git_worktree = try? c.decodeIfPresent(String.self, forKey: .git_worktree)
        agent = try? c.decodeIfPresent(String.self, forKey: .agent)
        agent_name = try? c.decodeIfPresent(String.self, forKey: .agent_name)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? "auto"
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        thinking_depth = try? c.decodeIfPresent(String.self, forKey: .thinking_depth)
        fast_mode = try? c.decodeIfPresent(Bool.self, forKey: .fast_mode)
        busy = (try? c.decodeIfPresent(Bool.self, forKey: .busy)) ?? false
        pending_permissions = (try? c.decodeIfPresent(Int.self, forKey: .pending_permissions)) ?? 0
        queued_count = try? c.decodeIfPresent(Int.self, forKey: .queued_count)
        updated_at = (try? c.decodeIfPresent(String.self, forKey: .updated_at)) ?? ""
    }
}

struct AgyToolCall: Codable, Hashable, Identifiable {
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

struct AgyMessage: Codable, Hashable, Identifiable {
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

// MARK: - 单台服务器的 agy 项目与会话目录管理

@MainActor
@Observable
final class AgyStore {
    static let allProjectsID = "all"
    static let allAgentsID = "all"

    let server: ServerEntry
    var status: AgyStatus?
    var projects: [AgyProject] = []
    var selectedProjectID: String = ""
    var selectedAgentFilter: String = "" // "" 跟随当前选中的 CLI；"all" 显示全部 CLI
    var sessions: [AgySessionSummary] = []
    var loading = false
    var error: String?

    @ObservationIgnored var onDidUpdate: (() -> Void)?

    init(server: ServerEntry) {
        self.server = server
        let saved = UserDefaults.standard.string(forKey: "agy.project.\(server.id)") ?? ""
        self.selectedProjectID = saved.isEmpty ? Self.allProjectsID : saved
        self.selectedAgentFilter = UserDefaults.standard.string(forKey: "agy.agentFilter.\(server.id)") ?? ""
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

    func setAgentFilter(_ id: String) {
        selectedAgentFilter = id
        UserDefaults.standard.set(id, forKey: "agy.agentFilter.\(server.id)")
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
            if status != st { status = st }
            if projects != projs { projects = projs }
            if !isAllProjects && !projs.contains(where: { $0.id == selectedProjectID }) {
                selectProject(Self.allProjectsID)
            }
            let pid = isAllProjects ? Self.allProjectsID : (activeProject?.id ?? Self.allProjectsID)
            if let fetchedSessions: [AgySessionSummary] = try? await client.get("/api/agy/sessions", query: [URLQueryItem(name: "project_id", value: pid)]) {
                if sessions != fetchedSessions { sessions = fetchedSessions }
            }
            onDidUpdate?()
        } catch where error.isCancellation {
            loading = false
            return
        } catch {
            if case APIError.network = error, !projects.isEmpty {
                // 断网且已有本地缓存时静默展示缓存，不弹红字遮挡列表
            } else {
                self.error = error.localizedDescription
            }
        }
        loading = false
    }

    func refreshStatus() async {
        do {
            let st: AgyStatus = try await client.get("/api/agy/status")
            if status != st {
                status = st
                onDidUpdate?()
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
        UserDefaults.standard.set(next, forKey: "agy.project.\(server.id)")
    }

    func refreshSessions() async {
        let pid = isAllProjects ? Self.allProjectsID : (activeProject?.id ?? Self.allProjectsID)
        do {
            let fetched: [AgySessionSummary] = try await client.get("/api/agy/sessions", query: [URLQueryItem(name: "project_id", value: pid)])
            if sessions != fetched { sessions = fetched }
            error = nil
            onDidUpdate?()
        } catch where error.isCancellation {
            return
        } catch {
            if case APIError.network = error, !sessions.isEmpty {
                // 保持本地缓存列表
            } else {
                self.error = error.localizedDescription
            }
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

    func createSession(projectID: String? = nil, mode: String = "", model: String = "", agent: String = "") async throws -> AgySessionSummary {
        guard let pid = (projectID?.isEmpty == false ? projectID : nil) ?? defaultTargetProject?.id else {
            throw APIError.invalid("请先创建或选择一个项目文件夹")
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
            queued_count: Int(s["queued_count"].double ?? 0),
            updated_at: s["updated_at"].str
        )
        sessions.removeAll { $0.id == summary.id }
        sessions.insert(summary, at: 0)
        onDidUpdate?()
        return summary
    }

    func deleteSession(_ id: String) async throws {
        try await client.post("/api/agy/sessions/\(id)", method: "DELETE")
        sessions.removeAll { $0.id == id }
        LocalCacheStore.shared.deleteAgyChat(serverID: server.id, sessionID: id)
        onDidUpdate?()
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

    func loadFiles(projectID: String = "", rootPath: String = "", dir: String = "") async throws -> [AgyFileEntry] {
        var q: [URLQueryItem] = []
        if !dir.isEmpty { q.append(URLQueryItem(name: "dir", value: dir)) }
        if !rootPath.isEmpty || projectID.isEmpty || projectID.hasPrefix("cwd:") {
            if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
            if !rootPath.isEmpty { q.append(URLQueryItem(name: "root", value: rootPath)) }
            return try await client.get("/api/agy/files", query: q)
        }
        return try await client.get("/api/agy/projects/\(projectID)/files", query: q)
    }

    func fileData(projectID: String = "", rootPath: String = "", path: String) async throws -> Data {
        var q = [URLQueryItem(name: "path", value: path)]
        if !rootPath.isEmpty || projectID.isEmpty || projectID.hasPrefix("cwd:") {
            if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
            if !rootPath.isEmpty { q.append(URLQueryItem(name: "root", value: rootPath)) }
            return try await client.data("/api/agy/files", query: q)
        }
        return try await client.data("/api/agy/projects/\(projectID)/files", query: q)
    }

    func loadWorktrees(projectID: String = "", path: String = "") async -> [AgyGitWorktree] {
        var q: [URLQueryItem] = []
        if !projectID.isEmpty { q.append(URLQueryItem(name: "project_id", value: projectID)) }
        if !path.isEmpty { q.append(URLQueryItem(name: "path", value: path)) }
        guard !q.isEmpty else { return [] }
        return (try? await client.get("/api/agy/worktrees", query: q)) ?? []
    }

    func uploadProjectFile(projectID: String, file: URL) async throws -> Attachment {
        try await client.upload("/api/agy/projects/\(projectID)/uploads", file: file)
    }

    func uploadProjectData(projectID: String, name: String, data: Data) async throws -> Attachment {
        try await client.upload("/api/agy/projects/\(projectID)/uploads", name: name, data: data)
    }
}

// MARK: - 单个 agy 对话的实时 SSE 会话

@MainActor
@Observable
final class AgyChatSession {
    let server: ServerEntry
    let sessionID: String
    let projectID: String

    var title: String
    var agentID = "agy"
    var agentName = ""
    var cwd = ""
    var gitBranch = ""
    var gitRepoRoot = ""
    var gitWorktree = ""
    var mode = "auto"
    var model = ""
    var thinkingDepth = "medium"
    var fastMode = false
    var busy = false
    var ready = false
    var connected = false
    var loadError: String? = nil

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
        // Local-First：立即恢复上次本地缓存的 Coding 对话记录与模型配置，点进即看
        if let snap = LocalCacheStore.shared.loadAgyChat(serverID: server.id, sessionID: sessionID) {
            if !snap.title.isEmpty { self.title = snap.title }
            if !snap.agentID.isEmpty { self.agentID = snap.agentID }
            self.agentName = snap.agentName
            self.cwd = snap.cwd
            if let gb = snap.gitBranch, !gb.isEmpty { self.gitBranch = gb }
            if !snap.mode.isEmpty { self.mode = snap.mode }
            self.model = snap.model
            if !snap.thinkingDepth.isEmpty { self.thinkingDepth = snap.thinkingDepth }
            self.fastMode = snap.fastMode
            self.messages = snap.messages
            self.modes = snap.modes
            self.models = snap.models
            self.commands = snap.commands
            self.usedTokens = snap.usedTokens
            self.maxTokens = snap.maxTokens
            self.draft = snap.draft
            self.ready = true
        }
    }

    func persistSnapshot() {
        let snap = AgyChatSnapshot(
            title: title,
            agentID: agentID,
            agentName: agentName,
            cwd: cwd,
            gitBranch: gitBranch.isEmpty ? nil : gitBranch,
            mode: mode,
            model: model,
            thinkingDepth: thinkingDepth,
            fastMode: fastMode,
            messages: messages,
            modes: modes,
            models: models,
            commands: commands,
            usedTokens: usedTokens,
            maxTokens: maxTokens,
            draft: draft,
            savedAt: Date()
        )
        LocalCacheStore.shared.saveAgyChat(snap, serverID: server.id, sessionID: sessionID)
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
        persistSnapshot()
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
            guard statusCode == 200 else {
                var errBody = ""
                for try await line in lines { errBody += line }
                if let j = JSON.parse(Data(errBody.utf8)), let msg = j["error"].string, !msg.isEmpty {
                    loadError = msg
                } else {
                    loadError = "加载会话失败（HTTP \(statusCode)）"
                }
                return false
            }
            connected = true
            loadError = nil
            for try await line in lines {
                guard line.hasPrefix("data:") else { continue }
                var payload = line.dropFirst(5)
                if payload.first == " " { payload = payload.dropFirst() }
                guard let ev = JSON.parse(Data(payload.utf8)) else { continue }
                apply(ev)
            }
        } catch where error.isCancellation {
            return false
        } catch {
            if !ready { loadError = error.localizedDescription }
            // 外层自动重连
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
            if !s["agent"].str.isEmpty { agentID = s["agent"].str }
            if !s["agent_name"].str.isEmpty { agentName = s["agent_name"].str }
            cwd = s["cwd"].str
            if !s["git_branch"].str.isEmpty { gitBranch = s["git_branch"].str }
            if !s["git_repo_root"].str.isEmpty { gitRepoRoot = s["git_repo_root"].str }
            if !s["git_worktree"].str.isEmpty { gitWorktree = s["git_worktree"].str }
            if !s["mode"].str.isEmpty { mode = s["mode"].str }
            model = s["model"].str
            if !s["thinking_depth"].str.isEmpty { thinkingDepth = s["thinking_depth"].str }
            fastMode = s["fast_mode"].bool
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
            persistSnapshot()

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
            persistSnapshot()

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
            if !s["agent"].str.isEmpty { agentID = s["agent"].str }
            if !s["agent_name"].str.isEmpty { agentName = s["agent_name"].str }
            if !s["git_branch"].str.isEmpty { gitBranch = s["git_branch"].str }
            if !s["git_repo_root"].str.isEmpty { gitRepoRoot = s["git_repo_root"].str }
            if !s["git_worktree"].str.isEmpty { gitWorktree = s["git_worktree"].str }
            if !s["mode"].str.isEmpty { mode = s["mode"].str }
            if !s["model"].str.isEmpty { model = s["model"].str }
            if !s["thinking_depth"].str.isEmpty { thinkingDepth = s["thinking_depth"].str }
            if !s["fast_mode"].isNull { fastMode = s["fast_mode"].bool }
            if let u = d["used_tokens"].double, u > 0 { usedTokens = Int(u) }
            if let mx = d["max_tokens"].double, mx > 0 { maxTokens = Int(mx) }
            persistSnapshot()

        case "turn.done":
            busy = d["busy"].bool
            streaming = ""; thinking = ""; thinkStart = 0; thinkEnd = 0; liveTools = []
            persistSnapshot()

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

    func setConfig(
        mode: String? = nil,
        model: String? = nil,
        title: String? = nil,
        thinkingDepth: String? = nil,
        fastMode: Bool? = nil
    ) async throws {
        let sid = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        var body: [String: Any] = [:]
        if let mode { body["mode"] = mode }
        if let model { body["model"] = model }
        if let title { body["title"] = title }
        if let thinkingDepth { body["thinking_depth"] = thinkingDepth }
        if let fastMode { body["fast_mode"] = fastMode }
        let out = try await client.post("/api/agy/sessions/\(sid)/config", body: body)
        if !out["mode"].str.isEmpty { self.mode = out["mode"].str }
        if !out["model"].str.isEmpty { self.model = out["model"].str }
        if !out["title"].str.isEmpty { self.title = out["title"].str }
        if !out["thinking_depth"].str.isEmpty { self.thinkingDepth = out["thinking_depth"].str }
        if !out["fast_mode"].isNull { self.fastMode = out["fast_mode"].bool }
        persistSnapshot()
    }

    func uploadProjectFile(_ file: URL) async throws -> Attachment {
        guard !projectID.isEmpty else { throw APIError.invalid("当前对话未绑定项目目录") }
        return try await client.upload("/api/agy/projects/\(projectID)/uploads", file: file)
    }

    func uploadProjectData(name: String, data: Data) async throws -> Attachment {
        guard !projectID.isEmpty else { throw APIError.invalid("当前对话未绑定项目目录") }
        return try await client.upload("/api/agy/projects/\(projectID)/uploads", name: name, data: data)
    }
}
