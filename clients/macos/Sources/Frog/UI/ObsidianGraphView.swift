import AppKit
import Observation
import SwiftUI

// MARK: - Obsidian 风格 2D 链路图谱数据模型（机器 / Bot 真头像 / Agent 官方 Logo / 项目 / 对话）

enum GraphNodeKind: String, CaseIterable, Hashable, Identifiable {
    case machine = "机器"
    case bot = "Bot"
    case agent = "Agent"
    case project = "项目"
    case conversation = "对话"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .machine: return "desktopcomputer"
        case .bot: return "bubble.left.and.bubble.right"
        case .agent: return "cpu"
        case .project: return "folder.fill"
        case .conversation: return "text.bubble"
        }
    }

    var color: Color {
        switch self {
        case .machine: return Color.dynamic(0x3672e8, 0x5ea1ff)
        case .bot: return Color.dynamic(0x22995d, 0x45d68c)
        case .agent: return Color.dynamic(0x7654e8, 0xa88aff)
        case .project: return Color.dynamic(0xd1861d, 0xf2b355)
        case .conversation: return Color.dynamic(0x737682, 0x9aa0b0)
        }
    }

    /// Obsidian 2D 节点基础半径（克制纤细比例，给连线与留白留出呼吸空间）
    var baseRadius: CGFloat {
        switch self {
        case .bot: return 9.8
        case .machine: return 7.0
        case .agent: return 7.6
        case .project: return 5.8
        case .conversation: return 3.8
        }
    }
}

enum GraphDataMode: String, CaseIterable, Hashable {
    case showcase = "演示"
    case live = "实时"
}

enum GraphNodeAction: Hashable {
    case server(UUID)
    case bot(BotRef)
    case agent(serverID: UUID, agentID: String)
    case project(serverID: UUID, projectID: String)
    case codingSession(serverID: UUID, summary: AgySessionSummary)
    case botConversation(BotRef)
}

struct GraphNode: Identifiable, Hashable {
    let id: String
    let kind: GraphNodeKind
    let label: String
    let subtitle: String
    let isBusy: Bool
    let isWarning: Bool
    let isOffline: Bool
    let botAvatarFile: String?
    let agentIconID: String?
    let action: GraphNodeAction?

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(kind)
        hasher.combine(label)
        hasher.combine(isBusy)
        hasher.combine(isWarning)
        hasher.combine(isOffline)
        hasher.combine(botAvatarFile)
        hasher.combine(agentIconID)
    }

    static func == (lhs: GraphNode, rhs: GraphNode) -> Bool {
        lhs.id == rhs.id && lhs.kind == rhs.kind && lhs.label == rhs.label &&
        lhs.subtitle == rhs.subtitle && lhs.isBusy == rhs.isBusy &&
        lhs.isWarning == rhs.isWarning && lhs.isOffline == rhs.isOffline &&
        lhs.botAvatarFile == rhs.botAvatarFile && lhs.agentIconID == rhs.agentIconID
    }
}

struct GraphEdge: Identifiable, Hashable {
    let source: String
    let target: String
    let relation: String
    let dashed: Bool
    let strong: Bool

    var id: String {
        source < target ? "\(source)--\(target)|\(relation)" : "\(target)--\(source)|\(relation)"
    }
}

struct WorkspaceGraphSnapshot: Equatable {
    var nodes: [GraphNode]
    var edges: [GraphEdge]
    var activeNodeID: String?
}

// MARK: - 真实运行态 + 复杂展示拓扑构建器

@MainActor
enum WorkspaceGraphBuilder {
    static func build(
        model: AppModel,
        visibleKinds: Set<GraphNodeKind>,
        localFocusOnly: Bool,
        dataMode: GraphDataMode
    ) -> WorkspaceGraphSnapshot {
        var nodesByID: [String: GraphNode] = [:]
        var edgesByID: [String: GraphEdge] = [:]

        func addNode(_ n: GraphNode) {
            if nodesByID[n.id] == nil { nodesByID[n.id] = n }
        }

        func addEdge(source: String, target: String, relation: String, dashed: Bool = false, strong: Bool = false) {
            guard source != target else { return }
            let e = GraphEdge(source: source, target: target, relation: relation, dashed: dashed, strong: strong)
            if edgesByID[e.id] == nil { edgesByID[e.id] = e }
        }

        var primaryMachineID: String?
        var primaryBotID: String?
        var primaryProjectID: String?
        var liveAgentNodeByKey: [String: String] = [:]

        for server in model.servers {
            let srvID = "machine:\(server.id.uuidString)"
            if primaryMachineID == nil { primaryMachineID = srvID }
            let srvSub: String = {
                switch server.status {
                case .online: return server.config.isLocalHost ? "本机 · 在线" : (server.config.tunnelBadge ?? "在线")
                case .connecting: return "连接中…"
                case .needsLogin: return "需要重新登录"
                case .offline: return "离线"
                }
            }()
            addNode(GraphNode(
                id: srvID,
                kind: .machine,
                label: server.name,
                subtitle: srvSub,
                isBusy: false,
                isWarning: server.status == .needsLogin,
                isOffline: !server.isOnline,
                botAvatarFile: nil,
                agentIconID: nil,
                action: .server(server.id)
            ))

            let ws = model.workspace(for: server)
            let agy = ws.agy

            for group in server.devices where group.id != "local" {
                let peerID = "peer:\(server.id.uuidString):\(group.id)"
                addNode(GraphNode(
                    id: peerID,
                    kind: .machine,
                    label: group.name,
                    subtitle: group.online ? "互联机器 · 在线" : "互联机器 · 离线",
                    isBusy: false,
                    isWarning: false,
                    isOffline: !group.online,
                    botAvatarFile: nil,
                    agentIconID: nil,
                    action: .server(server.id)
                ))
                addEdge(source: srvID, target: peerID, relation: "mesh", dashed: true)
            }
            for peer in server.gateway.meshPeers {
                let peerID = "mesh:\(server.id.uuidString):\(peer.nodeID)"
                addNode(GraphNode(
                    id: peerID,
                    kind: .machine,
                    label: peer.name.isEmpty ? peer.nodeID : peer.name,
                    subtitle: peer.online ? "Mesh · \(peer.connectedVia ?? "在线")" : "Mesh · 离线",
                    isBusy: false,
                    isWarning: false,
                    isOffline: !peer.online,
                    botAvatarFile: nil,
                    agentIconID: nil,
                    action: .server(server.id)
                ))
                addEdge(source: srvID, target: peerID, relation: "mesh", dashed: true)
            }

            var botNodeIDByBotID: [String: String] = [:]
            for group in server.devices {
                let hostNodeID = group.id == "local" ? srvID : "peer:\(server.id.uuidString):\(group.id)"
                for bot in group.bots {
                    let ref = BotRef(server: server.id, device: group.id, bot: bot.id)
                    let bid = "bot:\(ref.key)"
                    if primaryBotID == nil { primaryBotID = bid }
                    if group.id == "local" { botNodeIDByBotID[bot.id] = bid }
                    let sess = model.session(ref)
                    let busy = (sess?.busy == true) || (sess?.working == true)
                    let warn = (sess?.pendingApprovals ?? 0) > 0
                    let sub: String = {
                        if warn { return "\(sess?.pendingApprovals ?? 0) 个操作待确认" }
                        if busy { return "正在工作中" }
                        if !group.online { return "所属机器离线" }
                        return group.id == "local" ? server.name : group.name
                    }()
                    addNode(GraphNode(
                        id: bid,
                        kind: .bot,
                        label: bot.name,
                        subtitle: sub,
                        isBusy: busy,
                        isWarning: warn,
                        isOffline: !group.online,
                        botAvatarFile: BotAvatar.file(bot),
                        agentIconID: nil,
                        action: .bot(ref)
                    ))
                    addEdge(source: hostNodeID, target: bid, relation: "hosts", strong: true)

                    if let sess {
                        let msgCount = sess.msgs.count
                        let liveTask = sess.running.first
                        if liveTask != nil || msgCount > 0 {
                            let convID = "bconv:\(ref.key)"
                            let convTitle = liveTask?.title ?? "\(bot.name) 对话"
                            let convSub = liveTask != nil ? "运行中任务" : "\(msgCount) 条消息"
                            addNode(GraphNode(
                                id: convID,
                                kind: .conversation,
                                label: convTitle,
                                subtitle: convSub,
                                isBusy: busy,
                                isWarning: warn,
                                isOffline: false,
                                botAvatarFile: nil,
                                agentIconID: nil,
                                action: .botConversation(ref)
                            ))
                            addEdge(source: bid, target: convID, relation: "chat")
                        }
                    }
                }
            }

            var agentNodeIDByKey: [String: String] = [:]
            for cli in agy.installedAgents {
                let key = cli.id.lowercased()
                let aid = "agent:\(server.id.uuidString):\(key)"
                agentNodeIDByKey[key] = aid
                if liveAgentNodeByKey[key] == nil { liveAgentNodeByKey[key] = aid }
                addNode(GraphNode(
                    id: aid,
                    kind: .agent,
                    label: cli.name,
                    subtitle: cli.version.map { "CLI · \($0)" } ?? "Coding CLI",
                    isBusy: false,
                    isWarning: false,
                    isOffline: false,
                    botAvatarFile: nil,
                    agentIconID: key,
                    action: .agent(serverID: server.id, agentID: cli.id)
                ))
                addEdge(source: srvID, target: aid, relation: "cli")
            }

            var projectNodeIDByID: [String: String] = [:]
            for proj in agy.projects {
                let pid = "proj:\(server.id.uuidString):\(proj.id)"
                if primaryProjectID == nil { primaryProjectID = pid }
                projectNodeIDByID[proj.id] = pid
                let changed = proj.changed_files ?? 0
                let subParts = [proj.branch, changed > 0 ? "\(changed) 改动" : nil].compactMap { $0 }.filter { !$0.isEmpty }
                let sub = subParts.isEmpty ? (proj.path.isEmpty ? server.name : Fmt.base(proj.path)) : subParts.joined(separator: " · ")
                let projBusy = agy.sessions.contains { $0.project_id == proj.id && $0.busy }
                addNode(GraphNode(
                    id: pid,
                    kind: .project,
                    label: proj.name,
                    subtitle: sub,
                    isBusy: projBusy,
                    isWarning: false,
                    isOffline: false,
                    botAvatarFile: nil,
                    agentIconID: nil,
                    action: .project(serverID: server.id, projectID: proj.id)
                ))
                addEdge(source: srvID, target: pid, relation: "project", strong: true)
            }

            for (botID, cfg) in ws.workspaceConfigs {
                guard let bNodeID = botNodeIDByBotID[botID] else { continue }
                for link in cfg.linked_projects {
                    if let pNodeID = projectNodeIDByID[link.project_id] {
                        addEdge(source: bNodeID, target: pNodeID, relation: "bot-project", strong: link.writable)
                    }
                }
                for peerBotID in cfg.linked_bots {
                    if let targetBNode = botNodeIDByBotID[peerBotID] {
                        addEdge(source: bNodeID, target: targetBNode, relation: "bot-bot", dashed: true)
                    }
                }
                var boundAgents = Set(cfg.agents.filter(\.enabled).map { $0.id.lowercased() })
                if let primary = cfg.primary_agent?.lowercased(), !primary.isEmpty {
                    boundAgents.insert(primary)
                }
                for agKey in boundAgents {
                    let aid = agentNodeIDByKey[agKey] ?? "agent:\(server.id.uuidString):\(agKey)"
                    if nodesByID[aid] == nil {
                        agentNodeIDByKey[agKey] = aid
                        addNode(GraphNode(
                            id: aid,
                            kind: .agent,
                            label: CodingAgentMeta.displayName(agKey),
                            subtitle: "Bot 绑定 Agent",
                            isBusy: false,
                            isWarning: false,
                            isOffline: false,
                            botAvatarFile: nil,
                            agentIconID: agKey,
                            action: .agent(serverID: server.id, agentID: agKey)
                        ))
                        addEdge(source: srvID, target: aid, relation: "cli")
                    }
                    addEdge(source: bNodeID, target: aid, relation: "bot-agent")
                }
            }

            for sess in agy.sessions.prefix(14) {
                let cid = "csess:\(server.id.uuidString):\(sess.id)"
                let agKey = (sess.agent?.isEmpty == false ? sess.agent! : "agy").lowercased()
                let agDisplay = CodingAgentMeta.displayName(agKey, fallback: sess.agent_name)
                addNode(GraphNode(
                    id: cid,
                    kind: .conversation,
                    label: sess.title.isEmpty ? "新对话" : sess.title,
                    subtitle: "\(agDisplay) · \(sess.mode)",
                    isBusy: sess.busy,
                    isWarning: sess.pending_permissions > 0,
                    isOffline: false,
                    botAvatarFile: nil,
                    agentIconID: nil,
                    action: .codingSession(serverID: server.id, summary: sess)
                ))

                if let pNodeID = projectNodeIDByID[sess.project_id] {
                    addEdge(source: pNodeID, target: cid, relation: "proj-session")
                } else {
                    addEdge(source: srvID, target: cid, relation: "srv-session")
                }

                let aid = agentNodeIDByKey[agKey] ?? "agent:\(server.id.uuidString):\(agKey)"
                if nodesByID[aid] == nil {
                    agentNodeIDByKey[agKey] = aid
                    addNode(GraphNode(
                        id: aid,
                        kind: .agent,
                        label: agDisplay,
                        subtitle: "Coding CLI",
                        isBusy: false,
                        isWarning: false,
                        isOffline: false,
                        botAvatarFile: nil,
                        agentIconID: agKey,
                        action: .agent(serverID: server.id, agentID: agKey)
                    ))
                    addEdge(source: srvID, target: aid, relation: "cli")
                }
                addEdge(source: aid, target: cid, relation: "agent-session")
            }
        }

        // 丰富复杂 Obsidian 2D 演示拓扑（多机器集群 + 7 Bot 真实头像 + 6 Agent + 6 项目 + 12 对话）
        if dataMode == .showcase {
            let rootMachine = primaryMachineID ?? {
                let id = "demo:machine:local"
                addNode(GraphNode(id: id, kind: .machine, label: "MacBook Pro", subtitle: "本机 · 在线", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
                return id
            }()

            let nasMachine = "demo:machine:nas"
            let tokyoMachine = "demo:machine:tokyo"
            addNode(GraphNode(id: nasMachine, kind: .machine, label: "家庭 NAS", subtitle: "Mesh · 局域网直连", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addNode(GraphNode(id: tokyoMachine, kind: .machine, label: "东京云节点", subtitle: "E2EE · WSS 隧道", isBusy: true, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addEdge(source: rootMachine, target: nasMachine, relation: "mesh", dashed: true, strong: true)
            addEdge(source: rootMachine, target: tokyoMachine, relation: "mesh", dashed: true, strong: true)
            addEdge(source: nasMachine, target: tokyoMachine, relation: "mesh-ring", dashed: true)

            let demoBots: [(id: String, name: String, sub: String, slot: Int, host: String, busy: Bool, warn: Bool)] = [
                ("demo:bot:arch", "架构师小蛙", "正在梳理模块依赖", 14, rootMachine, true, false),
                ("demo:bot:review", "代码审查员", "实时 PR 审计", 37, rootMachine, true, false),
                ("demo:bot:ops", "运维值守", "东京云节点 · 自动巡检", 61, tokyoMachine, false, false),
                ("demo:bot:research", "研究助手", "资料检索与知识汇总", 88, rootMachine, false, false),
                ("demo:bot:sched", "日程管家", "每日 09:00 早报调度", 112, nasMachine, false, false),
                ("demo:bot:sec", "安全哨兵", "1 个敏感操作待确认", 145, tokyoMachine, false, true),
            ]
            for b in demoBots {
                let avatar = String(format: "avatar-%03d.webp", b.slot)
                addNode(GraphNode(
                    id: b.id, kind: .bot, label: b.name, subtitle: b.sub,
                    isBusy: b.busy, isWarning: b.warn, isOffline: false,
                    botAvatarFile: avatar, agentIconID: nil, action: nil
                ))
                addEdge(source: b.host, target: b.id, relation: "hosts", strong: true)
            }

            let leadBot = primaryBotID ?? "demo:bot:arch"
            addEdge(source: leadBot, target: "demo:bot:arch", relation: "bot-bot", dashed: true)
            addEdge(source: leadBot, target: "demo:bot:sched", relation: "bot-bot", dashed: true)
            addEdge(source: "demo:bot:arch", target: "demo:bot:review", relation: "bot-bot", dashed: true)
            addEdge(source: "demo:bot:ops", target: "demo:bot:sec", relation: "bot-bot", dashed: true)
            addEdge(source: "demo:bot:research", target: leadBot, relation: "bot-bot", dashed: true)

            func ensureAgent(_ key: String, name: String, host: String) -> String {
                if let existing = liveAgentNodeByKey[key] { return existing }
                let id = "demo:agent:\(key)"
                addNode(GraphNode(id: id, kind: .agent, label: name, subtitle: "Coding CLI", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: key, action: nil))
                addEdge(source: host, target: id, relation: "cli")
                return id
            }
            let agAgy = ensureAgent("agy", name: "Antigravity", host: rootMachine)
            let agClaude = ensureAgent("claude", name: "Claude Code", host: rootMachine)
            let agCodex = ensureAgent("codex", name: "Codex", host: rootMachine)
            let agGemini = ensureAgent("gemini", name: "Gemini CLI", host: nasMachine)
            let agGrok = ensureAgent("grok", name: "Grok CLI", host: tokyoMachine)
            let agOpen = ensureAgent("opencode", name: "OpenCode", host: nasMachine)

            let pMain = primaryProjectID ?? {
                let id = "demo:proj:frog"
                addNode(GraphNode(id: id, kind: .project, label: "frog-bot", subtitle: "main · 4 改动", isBusy: true, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
                addEdge(source: rootMachine, target: id, relation: "project", strong: true)
                return id
            }()
            let pMac = "demo:proj:macos"
            let pIOS = "demo:proj:ios"
            let pRelay = "demo:proj:relay"
            let pVault = "demo:proj:vault"
            let pK8s = "demo:proj:k8s"
            addNode(GraphNode(id: pMac, kind: .project, label: "frog-macos", subtitle: "refactor/home · 6 改动", isBusy: true, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addNode(GraphNode(id: pIOS, kind: .project, label: "frog-ios", subtitle: "main · 2 改动", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addNode(GraphNode(id: pRelay, kind: .project, label: "e2ee-relay", subtitle: "prod · 稳定运行", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addNode(GraphNode(id: pVault, kind: .project, label: "obsidian-vault", subtitle: "知识库 · 自动同步", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))
            addNode(GraphNode(id: pK8s, kind: .project, label: "homelab-infra", subtitle: "nas-stack · 1 改动", isBusy: false, isWarning: false, isOffline: false, botAvatarFile: nil, agentIconID: nil, action: nil))

            addEdge(source: rootMachine, target: pMac, relation: "project", strong: true)
            addEdge(source: rootMachine, target: pIOS, relation: "project", strong: true)
            addEdge(source: tokyoMachine, target: pRelay, relation: "project", strong: true)
            addEdge(source: nasMachine, target: pVault, relation: "project", strong: true)
            addEdge(source: nasMachine, target: pK8s, relation: "project", strong: true)

            addEdge(source: leadBot, target: pMain, relation: "bot-project", strong: true)
            addEdge(source: leadBot, target: agAgy, relation: "bot-agent")
            addEdge(source: "demo:bot:arch", target: pMac, relation: "bot-project", strong: true)
            addEdge(source: "demo:bot:arch", target: agClaude, relation: "bot-agent")
            addEdge(source: "demo:bot:review", target: pMain, relation: "bot-project", strong: true)
            addEdge(source: "demo:bot:review", target: pIOS, relation: "bot-project")
            addEdge(source: "demo:bot:review", target: agCodex, relation: "bot-agent")
            addEdge(source: "demo:bot:ops", target: pRelay, relation: "bot-project", strong: true)
            addEdge(source: "demo:bot:ops", target: pK8s, relation: "bot-project", strong: true)
            addEdge(source: "demo:bot:ops", target: agGrok, relation: "bot-agent")
            addEdge(source: "demo:bot:research", target: pVault, relation: "bot-project", strong: true)
            addEdge(source: "demo:bot:research", target: agGemini, relation: "bot-agent")
            addEdge(source: "demo:bot:sec", target: pRelay, relation: "bot-project")
            addEdge(source: "demo:bot:sched", target: pVault, relation: "bot-project")

            let demoConvs: [(id: String, title: String, sub: String, busy: Bool, warn: Bool, links: [String])] = [
                ("demo:conv:1", "首页三栏重构", "Antigravity · auto", true, false, [pMac, agAgy, "demo:bot:arch"]),
                ("demo:conv:2", "关系图谱交互", "Claude Code · high", true, false, [pMac, agClaude]),
                ("demo:conv:3", "iOS 离线同步", "Codex · xhigh", false, false, [pIOS, agCodex]),
                ("demo:conv:4", "E2EE 隧道压测", "Grok CLI · auto", true, false, [pRelay, agGrok, "demo:bot:ops"]),
                ("demo:conv:5", "PR 安全审查", "Codex · review", false, false, [pMain, agCodex, "demo:bot:review"]),
                ("demo:conv:6", "双链知识索引", "Gemini CLI · fast", false, false, [pVault, agGemini, "demo:bot:research"]),
                ("demo:conv:7", "NAS 镜像巡检", "OpenCode · auto", false, false, [pK8s, agOpen, "demo:bot:ops"]),
                ("demo:conv:8", "早间汇总调度", "Bot 自动化对话", false, false, ["demo:bot:sched", pVault]),
                ("demo:conv:9", "高危密钥审批", "待人工确认", false, true, ["demo:bot:sec", pRelay]),
                ("demo:conv:10", "模型额度探针", "Antigravity · auto", false, false, [pMain, agAgy, leadBot]),
                ("demo:conv:11", "SwiftUI 列表优化", "Claude Code · high", false, false, [pIOS, agClaude]),
                ("demo:conv:12", "CLI 鉴权网关", "Gemini CLI · auto", false, false, [pMain, agGemini]),
            ]
            for c in demoConvs {
                addNode(GraphNode(
                    id: c.id, kind: .conversation, label: c.title, subtitle: c.sub,
                    isBusy: c.busy, isWarning: c.warn, isOffline: false,
                    botAvatarFile: nil, agentIconID: nil, action: nil
                ))
                for target in c.links {
                    addEdge(source: c.id, target: target, relation: "conv-link")
                }
            }
        }

        let activeNodeID: String? = {
            if model.workspaceMode == .coding, let sel = model.codingSelection {
                let cid = "csess:\(sel.server.uuidString):\(sel.sessionID)"
                if nodesByID[cid] != nil { return cid }
                let pid = "proj:\(sel.server.uuidString):\(sel.projectID)"
                if nodesByID[pid] != nil { return pid }
            }
            if let ref = model.selection {
                let bid = "bot:\(ref.key)"
                if nodesByID[bid] != nil { return bid }
            }
            if let srv = model.activeServer {
                let mid = "machine:\(srv.id.uuidString)"
                if nodesByID[mid] != nil { return mid }
            }
            return primaryBotID ?? primaryMachineID
        }()

        var allowedIDs = Set(nodesByID.values.filter { visibleKinds.contains($0.kind) }.map(\.id))

        if localFocusOnly, let center = activeNodeID, allowedIDs.contains(center) {
            var adj: [String: Set<String>] = [:]
            for e in edgesByID.values where allowedIDs.contains(e.source) && allowedIDs.contains(e.target) {
                adj[e.source, default: []].insert(e.target)
                adj[e.target, default: []].insert(e.source)
            }
            var keep: Set<String> = [center]
            var frontier: Set<String> = [center]
            for _ in 0..<2 {
                var next: Set<String> = []
                for u in frontier {
                    for v in adj[u] ?? [] where !keep.contains(v) {
                        keep.insert(v)
                        next.insert(v)
                    }
                }
                frontier = next
            }
            allowedIDs = keep
        }

        let finalNodes = nodesByID.values
            .filter { allowedIDs.contains($0.id) }
            .sorted { $0.id < $1.id }
        let finalEdges = edgesByID.values
            .filter { allowedIDs.contains($0.source) && allowedIDs.contains($0.target) }
            .sorted { $0.id < $1.id }

        return WorkspaceGraphSnapshot(
            nodes: finalNodes,
            edges: finalEdges,
            activeNodeID: activeNodeID.flatMap { allowedIDs.contains($0) ? $0 : nil }
        )
    }
}

// MARK: - Obsidian 2D 力导向物理布局引擎（收敛后自动休眠 0% CPU）

@MainActor
@Observable
final class ObsidianGraphEngine2D {
    var nodes: [GraphNode] = []
    var edges: [GraphEdge] = []
    var positions: [String: CGPoint] = [:]
    var degrees: [String: Int] = [:]
    var isSimulating = false
    var renderTick: Int = 0

    @ObservationIgnored private var velocities: [String: CGVector] = [:]
    @ObservationIgnored private var pinnedNodeID: String? = nil
    @ObservationIgnored private var simTask: Task<Void, Never>?
    @ObservationIgnored private var lastTopologySignature: String = ""

    deinit {
        simTask?.cancel()
    }

    func update(snapshot: WorkspaceGraphSnapshot) {
        let sig = snapshot.nodes.map(\.id).joined(separator: ",") + "|" + snapshot.edges.map(\.id).joined(separator: ",")
        let topologyChanged = sig != lastTopologySignature
        lastTopologySignature = sig

        nodes = snapshot.nodes
        edges = snapshot.edges

        var deg: [String: Int] = [:]
        var adj: [String: [String]] = [:]
        for e in edges {
            deg[e.source, default: 0] += 1
            deg[e.target, default: 0] += 1
            adj[e.source, default: []].append(e.target)
            adj[e.target, default: []].append(e.source)
        }
        degrees = deg

        let validIDs = Set(nodes.map(\.id))
        positions = positions.filter { validIDs.contains($0.key) }
        velocities = velocities.filter { validIDs.contains($0.key) }

        for node in nodes where positions[node.id] == nil {
            let angle = Self.deterministicAngle(for: node.id)
            if let neighborID = (adj[node.id] ?? []).first(where: { positions[$0] != nil }),
               let np = positions[neighborID] {
                let dist: CGFloat = 105
                positions[node.id] = CGPoint(x: np.x + cos(angle) * dist, y: np.y + sin(angle) * dist)
            } else {
                let ring: CGFloat = {
                    switch node.kind {
                    case .machine: return 95
                    case .bot: return 195
                    case .project: return 235
                    case .agent: return 260
                    case .conversation: return 320
                    }
                }()
                positions[node.id] = CGPoint(x: cos(angle) * ring, y: sin(angle) * ring)
            }
            velocities[node.id] = .zero
        }

        if topologyChanged && !nodes.isEmpty {
            for _ in 0..<120 {
                _ = stepPhysics(dt: 0.34)
            }
            recenterPositions()
            renderTick &+= 1
            wakeSimulation()
        } else {
            renderTick &+= 1
        }
    }

    func beginDrag(nodeID: String, worldPoint: CGPoint) {
        pinnedNodeID = nodeID
        positions[nodeID] = worldPoint
        velocities[nodeID] = .zero
        wakeSimulation()
    }

    func updateDrag(nodeID: String, worldPoint: CGPoint) {
        positions[nodeID] = worldPoint
        velocities[nodeID] = .zero
        renderTick &+= 1
        if !isSimulating { wakeSimulation() }
    }

    func endDrag() {
        pinnedNodeID = nil
        wakeSimulation()
    }

    func wakeSimulation() {
        guard !nodes.isEmpty else { return }
        if isSimulating && simTask != nil { return }
        isSimulating = true
        simTask?.cancel()
        simTask = Task { [weak self] in
            var frames = 0
            while !Task.isCancelled && frames < 160 {
                guard let self else { return }
                let energy = self.stepPhysics(dt: 0.26)
                self.renderTick &+= 1
                frames += 1
                if energy < 0.06 && self.pinnedNodeID == nil && frames > 14 {
                    break
                }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            self?.isSimulating = false
            self?.simTask = nil
        }
    }

    private func recenterPositions() {
        guard !positions.isEmpty else { return }
        var sumX: CGFloat = 0, sumY: CGFloat = 0
        for p in positions.values { sumX += p.x; sumY += p.y }
        let cx = sumX / CGFloat(positions.count)
        let cy = sumY / CGFloat(positions.count)
        for id in positions.keys {
            if let p = positions[id] {
                positions[id] = CGPoint(x: p.x - cx, y: p.y - cy)
            }
        }
    }

    private func stepPhysics(dt: CGFloat) -> CGFloat {
        let count = nodes.count
        guard count > 0 else { return 0 }

        var forces: [String: CGVector] = [:]
        forces.reserveCapacity(count)
        for n in nodes { forces[n.id] = .zero }

        // 1. 库仑斥力 + 显式最小间距防碰撞（保证节点绝不互相叠压）
        let repulsion: CGFloat = 11500
        for i in 0..<count {
            let nodeA = nodes[i]
            let idA = nodeA.id
            guard let pA = positions[idA] else { continue }
            for j in (i + 1)..<count {
                let nodeB = nodes[j]
                let idB = nodeB.id
                guard let pB = positions[idB] else { continue }
                var dx = pA.x - pB.x
                var dy = pA.y - pB.y
                var distSq = dx * dx + dy * dy
                if distSq < 9 {
                    dx = 2.4; dy = -2.1; distSq = 10.17
                }
                let dist = sqrt(distSq)
                let nx = dx / dist
                let ny = dy / dist

                var f = min(repulsion / distSq, 220)
                let minDist = (nodeA.kind.baseRadius + nodeB.kind.baseRadius) * 2.6 + 38
                if dist < minDist {
                    f += (minDist - dist) * 1.45
                }
                let fx = nx * f
                let fy = ny * f
                forces[idA]!.dx += fx
                forces[idA]!.dy += fy
                forces[idB]!.dx -= fx
                forces[idB]!.dy -= fy
            }
        }

        // 2. 连边胡克弹簧引力（舒展的 Obsidian 边长比例）
        let stiffness: CGFloat = 0.036
        for e in edges {
            guard let pA = positions[e.source], let pB = positions[e.target] else { continue }
            let dx = pB.x - pA.x
            let dy = pB.y - pA.y
            let dist = max(1, hypot(dx, dy))
            let degFactor = CGFloat(min(10, (degrees[e.source] ?? 1) + (degrees[e.target] ?? 1))) * 5.2
            let restLen: CGFloat = (e.dashed ? 142 : 102) + degFactor
            let diff = dist - restLen
            let fx = (dx / dist) * diff * stiffness
            let fy = (dy / dist) * diff * stiffness
            forces[e.source]?.dx += fx
            forces[e.source]?.dy += fy
            forces[e.target]?.dx -= fx
            forces[e.target]?.dy -= fy
        }

        // 3. 极轻中心引力（只防止孤岛漂走，不挤压星团）
        let gravity: CGFloat = 0.0065
        for n in nodes {
            guard let p = positions[n.id] else { continue }
            forces[n.id]?.dx -= p.x * gravity
            forces[n.id]?.dy -= p.y * gravity
        }

        // 4. 阻尼积分
        let damping: CGFloat = 0.80
        var totalEnergy: CGFloat = 0
        for n in nodes {
            if n.id == pinnedNodeID { continue }
            guard let p = positions[n.id], let f = forces[n.id] else { continue }
            var v = velocities[n.id] ?? .zero
            v.dx = (v.dx + f.dx * dt) * damping
            v.dy = (v.dy + f.dy * dt) * damping
            let speed = hypot(v.dx, v.dy)
            if speed > 26 {
                v.dx = v.dx / speed * 26
                v.dy = v.dy / speed * 26
            }
            velocities[n.id] = v
            positions[n.id] = CGPoint(x: p.x + v.dx, y: p.y + v.dy)
            totalEnergy += speed * speed
        }
        return totalEnergy / CGFloat(max(1, count))
    }

    func boundingBox() -> CGRect {
        guard !positions.isEmpty else { return CGRect(x: -120, y: -120, width: 240, height: 240) }
        var minX = CGFloat.infinity, minY = CGFloat.infinity
        var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for p in positions.values {
            minX = min(minX, p.x)
            minY = min(minY, p.y)
            maxX = max(maxX, p.x)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(80, maxX - minX), height: max(80, maxY - minY))
    }

    private static func deterministicAngle(for key: String) -> CGFloat {
        var h: UInt32 = 2166136261
        for u in key.utf16 { h = (h ^ UInt32(u)) &* 16777619 }
        return CGFloat(h % 3600) / 3600.0 * .pi * 2
    }
}

// MARK: - Obsidian 风格 2D 链路关系图谱主视图（干净扁平 2D + Bot 真圆形头像 + 悬停邻域高亮）

@MainActor
struct ObsidianGraphView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    var isExpandedModal: Bool = false

    @State private var engine = ObsidianGraphEngine2D()
    @State private var dataMode: GraphDataMode = .showcase
    @State private var visibleKinds: Set<GraphNodeKind> = Set(GraphNodeKind.allCases)
    @State private var localFocusOnly = false
    @State private var hoveredNodeID: String? = nil
    @State private var draggingNodeID: String? = nil
    @State private var dragStartCanvasPoint: CGPoint? = nil
    @State private var pan: CGSize = .zero
    @State private var panAtDragStart: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var zoomAtPinchStart: CGFloat = 1.0
    @State private var canvasSize: CGSize = CGSize(width: 310, height: 280)
    @State private var hasFittedOnce = false
    @State private var isHoveringCanvas = false
    @State private var scrollMonitor: Any? = nil

    private var snapshot: WorkspaceGraphSnapshot {
        WorkspaceGraphBuilder.build(
            model: model,
            visibleKinds: visibleKinds,
            localFocusOnly: localFocusOnly,
            dataMode: dataMode
        )
    }

    private var dataSignature: String {
        var parts: [String] = [
            dataMode.rawValue,
            model.workspaceMode.rawValue,
            model.selection?.key ?? "",
            model.codingSelection?.key ?? "",
            localFocusOnly ? "1" : "0",
            visibleKinds.map(\.rawValue).sorted().joined(separator: ",")
        ]
        for s in model.servers {
            let ws = model.workspace(for: s)
            let botCount = s.devices.reduce(0) { $0 + $1.bots.count }
            let cfgSig = ws.workspaceConfigs.keys.sorted().map { bid -> String in
                guard let c = ws.workspaceConfigs[bid] else { return bid }
                let projs = c.linked_projects.map { "\($0.project_id):\($0.writable ? 1 : 0)" }.joined(separator: ",")
                let ags = c.agents.filter(\.enabled).map(\.id).sorted().joined(separator: ",")
                let bots = c.linked_bots.sorted().joined(separator: ",")
                return "\(bid)[p=\(c.primary_agent ?? "")|a=\(ags)|r=\(projs)|b=\(bots)]"
            }.joined(separator: ";")
            parts.append("\(s.id.uuidString):\(s.isOnline ? 1 : 0):\(botCount):\(ws.agy.projects.count):\(ws.agy.sessions.count):\(cfgSig)")
        }
        return parts.joined(separator: "|")
    }

    var body: some View {
        let snap = snapshot
        VStack(spacing: 0) {
            headerBar(snap: snap)
            Rectangle().fill(Theme.line).frame(height: 0.5)

            ZStack(alignment: .bottomLeading) {
                graphCanvasArea(snap: snap)

                if snap.nodes.isEmpty {
                    emptyOverlay
                } else {
                    if let hid = hoveredNodeID, let node = snap.nodes.first(where: { $0.id == hid }) {
                        hoveredBadge(node, degree: engine.degrees[node.id] ?? 0)
                            .padding(8)
                            .transition(.opacity)
                    }

                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            zoomControls
                        }
                        .padding(8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Rectangle().fill(Theme.line).frame(height: 0.5)
            filterLegendBar
        }
        .background(Theme.inspectorCanvas)
        .onAppear {
            engine.update(snapshot: snap)
            if !hasFittedOnce && !snap.nodes.isEmpty {
                hasFittedOnce = true
                DispatchQueue.main.async { fitToView(animated: false) }
            }
            installScrollZoomMonitor()
        }
        .onDisappear {
            removeScrollZoomMonitor()
        }
        .onChange(of: dataSignature) {
            let next = snapshot
            engine.update(snapshot: next)
            fitToView(animated: true)
        }
    }

    // MARK: 顶栏

    private func headerBar(snap: WorkspaceGraphSnapshot) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.fg2)

            Text("链路图谱")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)

            Text("\(snap.nodes.count)")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.fg4)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Theme.s2, in: Capsule())

            Spacer(minLength: 4)

            AppleSegmentedControl(
                options: GraphDataMode.allCases,
                selection: $dataMode,
                compact: true,
                title: { $0.rawValue }
            )

            Button {
                withAnimation(.snappy(duration: 0.16)) { localFocusOnly.toggle() }
            } label: {
                Image(systemName: localFocusOnly ? "scope" : "globe")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(TitlebarIconButtonStyle(active: localFocusOnly))
            .help(localFocusOnly ? "聚焦模式（仅当前 2 跳），点击切回全局" : "全局模式，点击聚焦当前焦点")

            if !isExpandedModal {
                Button {
                    model.graphExpanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(TitlebarIconButtonStyle(active: false))
                .help("展开大图浏览关系网")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 34)
        .background(Theme.inspectorCanvas)
    }

    // MARK: Obsidian 2D 交互画布

    private func graphCanvasArea(snap: WorkspaceGraphSnapshot) -> some View {
        let isDark = (colorScheme == .dark)

        return GeometryReader { geo in
            let size = geo.size
            let _ = engine.renderTick
            let focusID = hoveredNodeID ?? snap.activeNodeID
            let neighborSet = neighbors(of: focusID, in: snap.edges)

            Canvas { ctx, sz in
                drawDotGrid(in: &ctx, size: sz)

                let center = CGPoint(x: sz.width / 2 + pan.width, y: sz.height / 2 + pan.height)

                // 1. Obsidian 风格极细 2D 连线
                for edge in snap.edges {
                    guard let wA = engine.positions[edge.source], let wB = engine.positions[edge.target] else { continue }
                    let pA = worldToCanvas(wA, center: center)
                    let pB = worldToCanvas(wB, center: center)

                    let isHighlighted = (focusID != nil) && (edge.source == focusID || edge.target == focusID)
                    let dimmed = (hoveredNodeID != nil) && !isHighlighted

                    var path = Path()
                    path.move(to: pA)
                    path.addLine(to: pB)

                    let lineColor: Color = {
                        if isHighlighted {
                            return Theme.fg.opacity(isDark ? 0.68 : 0.62)
                        }
                        if dimmed {
                            return Theme.fg4.opacity(0.08)
                        }
                        return Theme.fg4.opacity(edge.strong ? 0.36 : 0.24)
                    }()

                    let width: CGFloat = isHighlighted ? 1.35 : (edge.strong ? 1.0 : 0.8)
                    let style = edge.dashed
                        ? StrokeStyle(lineWidth: width, lineCap: .round, dash: [3.5, 3.5])
                        : StrokeStyle(lineWidth: width, lineCap: .round)

                    ctx.stroke(path, with: .color(lineColor), style: style)
                }

                // 2. Obsidian 2D 节点绘制（先画全部节点，再单独做防重叠标签绘制）
                var screenNodes: [(node: GraphNode, pt: CGPoint, r: CGFloat, dimmed: Bool, isHovered: Bool, isActive: Bool, isNeighbor: Bool)] = []
                screenNodes.reserveCapacity(snap.nodes.count)
                let radiusScale = max(0.58, min(1.32, CGFloat(pow(Double(zoom), 0.72))))

                for node in snap.nodes {
                    guard let wP = engine.positions[node.id] else { continue }
                    let pt = worldToCanvas(wP, center: center)
                    let deg = engine.degrees[node.id] ?? 0
                    let r = nodeRadius(for: node, degree: deg) * radiusScale

                    let isHovered = (hoveredNodeID == node.id)
                    let isActive = (snap.activeNodeID == node.id)
                    let isNeighbor = neighborSet.contains(node.id)
                    let dimmed = (hoveredNodeID != nil) && !isHovered && !isNeighbor
                    let alpha: Double = dimmed ? 0.14 : (node.isOffline ? 0.45 : 1.0)
                    let dotRect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)

                    screenNodes.append((node, pt, r, dimmed, isHovered, isActive, isNeighbor))

                    if isHovered || isActive || node.isBusy || node.isWarning {
                        let haloColor: Color = node.isWarning ? Theme.warnDot : (node.isBusy ? Theme.statusOnline : node.kind.color)
                        let hr = r + (isHovered ? 4.2 : 2.8)
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: pt.x - hr, y: pt.y - hr, width: hr * 2, height: hr * 2)),
                            with: .color(haloColor.opacity((isHovered ? 0.24 : 0.16) * alpha))
                        )
                    }

                    switch node.kind {
                    case .bot:
                        let bg = (isDark ? Color(nsColor: NSColor(hex: 0xededf0)) : Color.white).opacity(alpha)
                        ctx.fill(Path(ellipseIn: dotRect), with: .color(bg))
                        if let file = node.botAvatarFile, let nsImg = BundledImage.named("bot-avatars/" + file) {
                            ctx.drawLayer { layer in
                                layer.opacity = alpha
                                layer.clip(to: Path(ellipseIn: dotRect.insetBy(dx: 0.8, dy: 0.8)))
                                layer.blendMode = .multiply
                                let resolved = layer.resolve(Image(nsImage: nsImg))
                                layer.draw(resolved, in: dotRect.insetBy(dx: r * 0.12, dy: r * 0.12))
                            }
                        } else {
                            let ch = Text(String(node.label.prefix(1)))
                                .font(.system(size: max(7, r * 0.85), weight: .semibold, design: .rounded))
                                .foregroundStyle(Color.black.opacity(0.65 * alpha))
                            ctx.draw(ch, at: pt, anchor: .center)
                        }
                        let strokeColor: Color = node.isWarning ? Theme.warnDot : (node.isBusy ? Theme.statusOnline : (isHovered || isActive ? Theme.fg : Theme.line2))
                        ctx.stroke(Path(ellipseIn: dotRect), with: .color(strokeColor.opacity(alpha)), lineWidth: (isHovered || isActive || node.isBusy || node.isWarning) ? 1.35 : 0.75)

                    case .agent:
                        let bg = (isDark ? Color(nsColor: NSColor(hex: 0x2a2933)) : Color(nsColor: NSColor(hex: 0xf4f3f8))).opacity(alpha)
                        ctx.fill(Path(ellipseIn: dotRect), with: .color(bg))
                        if let aid = node.agentIconID, let nsImg = BundledImage.named("agent-icons/" + Self.agentIconFile(aid)) {
                            ctx.drawLayer { layer in
                                layer.opacity = alpha
                                layer.clip(to: Path(ellipseIn: dotRect.insetBy(dx: 0.8, dy: 0.8)))
                                let resolved = layer.resolve(Image(nsImage: nsImg))
                                layer.draw(resolved, in: dotRect.insetBy(dx: r * 0.2, dy: r * 0.2))
                            }
                        } else {
                            ctx.fill(Path(ellipseIn: dotRect), with: .color(node.kind.color.opacity(0.88 * alpha)))
                        }
                        let strokeColor: Color = (isHovered || isActive) ? Theme.fg : node.kind.color.opacity(0.6)
                        ctx.stroke(Path(ellipseIn: dotRect), with: .color(strokeColor.opacity(alpha)), lineWidth: isHovered || isActive ? 1.25 : 0.8)

                    case .machine, .project, .conversation:
                        ctx.fill(Path(ellipseIn: dotRect), with: .color(node.kind.color.opacity(0.92 * alpha)))
                        if isHovered || isActive {
                            ctx.stroke(
                                Path(ellipseIn: dotRect.insetBy(dx: -1, dy: -1)),
                                with: .color(Theme.fg.opacity(0.85 * alpha)),
                                lineWidth: 1.15
                            )
                        }
                    }
                }

                // 3. Obsidian 优先级标签布局 + 严格碰撞剔除（永不重叠、随缩放平滑渐显）
                let sortedForLabels = screenNodes.sorted { a, b in
                    labelPriority(a) < labelPriority(b)
                }
                var placedLabels: [CGRect] = []
                let nodeCircles = screenNodes.map { CGRect(x: $0.pt.x - $0.r - 1, y: $0.pt.y - $0.r - 1, width: ($0.r + 1) * 2, height: ($0.r + 1) * 2) }

                for item in sortedForLabels {
                    let isHover = item.isHovered
                    let isHoverNeighbor = (hoveredNodeID != nil) && item.isNeighbor

                    // 决定当前缩放下该节点是否有资格显示标签
                    let eligible: Bool = {
                        if isHover || isHoverNeighbor || item.isActive { return true }
                        if hoveredNodeID != nil { return false } // 悬停时只清晰显示焦点及其邻域文字，画面极度清爽
                        if isExpandedModal { return zoom >= 0.45 || item.node.kind == .machine || item.node.kind == .bot }
                        switch item.node.kind {
                        case .machine, .bot: return true
                        case .project, .agent: return zoom >= 0.68
                        case .conversation: return zoom >= 0.96
                        }
                    }()
                    guard eligible else { continue }

                    let labelStr = shortLabel(item.node.label)
                    let estWidth = estimateLabelWidth(labelStr)
                    let estHeight: CGFloat = 13.5
                    let labelY = item.pt.y + item.r + 4
                    let labelRect = CGRect(
                        x: item.pt.x - estWidth * 0.5,
                        y: labelY,
                        width: estWidth,
                        height: estHeight
                    )

                    // 除当前悬停节点外，均执行严格防碰撞检测（避免文字互相压字、也避免压在其他节点圆点上）
                    if !isHover {
                        let padded = labelRect.insetBy(dx: -3.5, dy: -2)
                        if placedLabels.contains(where: { $0.intersects(padded) }) { continue }
                        let hitsOtherNode = screenNodes.contains { other in
                            other.node.id != item.node.id && CGRect(x: other.pt.x - other.r, y: other.pt.y - other.r, width: other.r * 2, height: other.r * 2).intersects(labelRect)
                        }
                        if hitsOtherNode && !isHoverNeighbor && !item.isActive { continue }
                    }

                    placedLabels.append(labelRect)

                    // 按缩放比例平滑渐显（Obsidian Text Fade Threshold）
                    let zoomFade: Double = {
                        if isHover || isHoverNeighbor || item.isActive { return 1.0 }
                        if item.node.kind == .machine || item.node.kind == .bot {
                            return max(0.55, min(0.88, Double(zoom) * 1.15))
                        }
                        return max(0.0, min(0.82, (Double(zoom) - 0.58) / 0.42))
                    }()
                    guard zoomFade > 0.08 else { continue }

                    // 悬停或激活标签垫一层极轻半透明胶囊，保证穿线时依然清晰锐利
                    if isHover || isHoverNeighbor {
                        let bgPill = labelRect.insetBy(dx: -4, dy: -1.5)
                        ctx.fill(
                            Path(roundedRect: bgPill, cornerRadius: 4),
                            with: .color(Theme.inspectorCanvas.opacity(0.82))
                        )
                    }

                    let text = Text(labelStr)
                        .font(.system(size: isHover ? 10.5 : 9.5, weight: (isHover || item.isActive || item.node.kind == .machine) ? .semibold : .regular))
                        .foregroundStyle(Theme.fg.opacity(isHover ? 0.98 : zoomFade))
                    ctx.draw(text, at: CGPoint(x: item.pt.x, y: labelY), anchor: .top)
                }
                _ = nodeCircles
            }
            .contentShape(Rectangle())
            .onAppear {
                canvasSize = size
                if !hasFittedOnce && !snap.nodes.isEmpty {
                    hasFittedOnce = true
                    fitToView(animated: false)
                }
            }
            .onChange(of: size) { _, newSize in
                canvasSize = newSize
                if !hasFittedOnce && !snap.nodes.isEmpty {
                    hasFittedOnce = true
                    fitToView(animated: false)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    isHoveringCanvas = true
                    let hit = hitTestNode(at: loc, in: size, nodes: snap.nodes)
                    if hoveredNodeID != hit { hoveredNodeID = hit }
                case .ended:
                    isHoveringCanvas = false
                    if draggingNodeID == nil { hoveredNodeID = nil }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartCanvasPoint == nil {
                            dragStartCanvasPoint = value.startLocation
                            if let hit = hitTestNode(at: value.startLocation, in: size, nodes: snap.nodes) {
                                draggingNodeID = hit
                                hoveredNodeID = hit
                                engine.beginDrag(nodeID: hit, worldPoint: canvasToWorld(value.location, in: size))
                            } else {
                                panAtDragStart = pan
                            }
                        }

                        if let dragID = draggingNodeID {
                            engine.updateDrag(nodeID: dragID, worldPoint: canvasToWorld(value.location, in: size))
                        } else {
                            pan = CGSize(
                                width: panAtDragStart.width + value.translation.width,
                                height: panAtDragStart.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { value in
                        let moved = hypot(value.translation.width, value.translation.height)
                        if let dragID = draggingNodeID {
                            engine.endDrag()
                            if moved < 4.5, let node = snap.nodes.first(where: { $0.id == dragID }) {
                                navigate(to: node)
                            }
                        }
                        draggingNodeID = nil
                        dragStartCanvasPoint = nil
                    }
            )
            .gesture(
                MagnificationGesture()
                    .onChanged { scale in
                        zoom = max(0.35, min(2.6, zoomAtPinchStart * scale))
                    }
                    .onEnded { _ in
                        zoomAtPinchStart = zoom
                    }
            )
        }
    }

    private func drawDotGrid(in ctx: inout GraphicsContext, size: CGSize) {
        let step: CGFloat = max(14, 22 * zoom)
        let ox = (size.width / 2 + pan.width).truncatingRemainder(dividingBy: step)
        let oy = (size.height / 2 + pan.height).truncatingRemainder(dividingBy: step)
        var x = ox < 0 ? ox + step : ox
        let dotColor = Theme.fg4.opacity(0.11)
        while x < size.width {
            var y = oy < 0 ? oy + step : oy
            while y < size.height {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)), with: .color(dotColor))
                y += step
            }
            x += step
        }
    }

    private static func agentIconFile(_ id: String) -> String {
        switch id.lowercased() {
        case "agy", "antigravity": return "agy.png"
        case "claude", "claude-code": return "claude.png"
        case "codex", "openai": return "codex.png"
        case "gemini", "gemini-cli": return "gemini.png"
        case "opencode": return "opencode.png"
        case "grok", "grok-cli": return "grok.png"
        case "pi": return "pi.png"
        default: return "\(id.lowercased()).png"
        }
    }

    // MARK: 悬浮节点信息 & 缩放控件 & 底部图例

    private func hoveredBadge(_ node: GraphNode, degree: Int) -> some View {
        HStack(spacing: 7) {
            if node.kind == .bot, let file = node.botAvatarFile, let img = BundledImage.named("bot-avatars/" + file) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .blendMode(.multiply)
                    .padding(2)
                    .frame(width: 22, height: 22)
                    .background(Color.white, in: Circle())
                    .clipShape(Circle())
            } else if node.kind == .agent, let aid = node.agentIconID {
                AgentIcon(id: aid, size: 20)
            } else {
                Circle()
                    .fill(node.kind.color)
                    .frame(width: 8, height: 8)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(node.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    Text(node.kind.rawValue)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(node.kind.color)
                }
                Text("\(node.subtitle) · \(degree) 条连线")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
        .allowsHitTesting(false)
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    zoom = max(0.35, zoom / 1.2)
                    zoomAtPinchStart = zoom
                }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("缩小")

            Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

            Button {
                fitToView(animated: true)
            } label: {
                Image(systemName: "dot.scope")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("居中适配全部节点")

            Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    zoom = min(2.6, zoom * 1.2)
                    zoomAtPinchStart = zoom
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("放大")
        }
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 0.5))
    }

    private var filterLegendBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(GraphNodeKind.allCases) { kind in
                    let on = visibleKinds.contains(kind)
                    AppleFilterChip(
                        title: kind.rawValue,
                        icon: AnyView(
                            Circle()
                                .fill(on ? kind.color : Theme.fg4.opacity(0.35))
                                .frame(width: 6, height: 6)
                        ),
                        active: on
                    ) {
                        withAnimation(.snappy(duration: 0.16)) {
                            if on {
                                if visibleKinds.count > 1 { visibleKinds.remove(kind) }
                            } else {
                                visibleKinds.insert(kind)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
        }
        .frame(height: 33)
        .background(Theme.inspectorCanvas)
    }

    private var emptyOverlay: some View {
        VStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.fg4)
            Text("连接主机后自动生成关系网图")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.fg4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 坐标变换、命中测试、滚轮缩放与跳转

    private func worldToCanvas(_ world: CGPoint, center: CGPoint) -> CGPoint {
        CGPoint(x: center.x + world.x * zoom, y: center.y + world.y * zoom)
    }

    private func canvasToWorld(_ pt: CGPoint, in size: CGSize) -> CGPoint {
        let cx = size.width / 2 + pan.width
        let cy = size.height / 2 + pan.height
        return CGPoint(x: (pt.x - cx) / max(0.01, zoom), y: (pt.y - cy) / max(0.01, zoom))
    }

    private func labelPriority(_ item: (node: GraphNode, pt: CGPoint, r: CGFloat, dimmed: Bool, isHovered: Bool, isActive: Bool, isNeighbor: Bool)) -> Int {
        if item.isHovered { return 0 }
        if hoveredNodeID != nil && item.isNeighbor { return 1 }
        if item.isActive { return 2 }
        let deg = engine.degrees[item.node.id] ?? 0
        switch item.node.kind {
        case .machine: return 10 - min(8, deg)
        case .bot: return 20 - min(8, deg)
        case .project: return 30 - min(8, deg)
        case .agent: return 40 - min(8, deg)
        case .conversation: return 50 - min(8, deg)
        }
    }

    private func estimateLabelWidth(_ text: String) -> CGFloat {
        var w: CGFloat = 0
        for ch in text {
            w += ch.isASCII ? 5.8 : 9.8
        }
        return max(24, w + 6)
    }

    private func nodeRadius(for node: GraphNode, degree: Int) -> CGFloat {
        let boost = min(2.8, CGFloat(degree) * 0.32)
        return node.kind.baseRadius + boost
    }

    private func hitTestNode(at loc: CGPoint, in size: CGSize, nodes: [GraphNode]) -> String? {
        let center = CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height)
        let radiusScale = max(0.58, min(1.32, CGFloat(pow(Double(zoom), 0.72))))
        var bestID: String?
        var bestDist: CGFloat = 22
        for node in nodes {
            guard let wP = engine.positions[node.id] else { continue }
            let pt = worldToCanvas(wP, center: center)
            let d = hypot(pt.x - loc.x, pt.y - loc.y)
            let hitRadius = max(11, nodeRadius(for: node, degree: engine.degrees[node.id] ?? 0) * radiusScale + 5)
            if d <= hitRadius && d < bestDist {
                bestDist = d
                bestID = node.id
            }
        }
        return bestID
    }

    private func neighbors(of nodeID: String?, in edges: [GraphEdge]) -> Set<String> {
        guard let nodeID else { return [] }
        var set: Set<String> = []
        for e in edges {
            if e.source == nodeID { set.insert(e.target) }
            else if e.target == nodeID { set.insert(e.source) }
        }
        return set
    }

    private func shortLabel(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count <= 12 { return clean }
        return String(clean.prefix(11)) + "…"
    }

    private func fitToView(animated: Bool) {
        let box = engine.boundingBox()
        let pad: CGFloat = 34
        let availW = max(80, canvasSize.width - pad * 2)
        let availH = max(80, canvasSize.height - pad * 2)
        let targetZoom = max(0.28, min(1.18, min(availW / max(120, box.width), availH / max(120, box.height))))
        let targetPan = CGSize(width: -box.midX * targetZoom, height: -box.midY * targetZoom)

        if animated {
            withAnimation(.easeOut(duration: 0.24)) {
                zoom = targetZoom
                zoomAtPinchStart = targetZoom
                pan = targetPan
            }
        } else {
            zoom = targetZoom
            zoomAtPinchStart = targetZoom
            pan = targetPan
        }
    }

    private func installScrollZoomMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard isHoveringCanvas else { return event }
            let dy = event.scrollingDeltaY
            guard abs(dy) > 0.1 else { return event }
            let factor: CGFloat = dy > 0 ? 1.06 : 0.94
            let next = max(0.35, min(2.6, zoom * factor))
            zoom = next
            zoomAtPinchStart = next
            return nil
        }
    }

    private func removeScrollZoomMonitor() {
        if let m = scrollMonitor {
            NSEvent.removeMonitor(m)
            scrollMonitor = nil
        }
    }

    private func navigate(to node: GraphNode) {
        guard let action = node.action else { return }
        switch action {
        case .server(let sid):
            if let s = model.server(sid) { model.selectServer(s) }
        case .bot(let ref), .botConversation(let ref):
            model.workspaceMode = .bot
            model.route = .chat
            model.selection = ref
        case .agent(let sid, let aid):
            if let s = model.server(sid) {
                model.activeServerID = sid
                model.workspaceMode = .coding
                model.agyStore(for: s).setAgentFilter(aid)
            }
        case .project(let sid, let pid):
            if let s = model.server(sid) {
                model.activeServerID = sid
                model.workspaceMode = .coding
                let store = model.agyStore(for: s)
                store.selectProject(pid)
                model.rightCodingTab = .fileTree
                if let firstSess = store.sessions.first(where: { $0.project_id == pid }) {
                    model.selectCodingSession(server: s, summary: firstSess)
                }
            }
        case .codingSession(let sid, let summary):
            if let s = model.server(sid) {
                model.selectCodingSession(server: s, summary: summary)
            }
        }
        if isExpandedModal {
            model.graphExpanded = false
        }
    }
}

// MARK: - 2D 大尺寸弹出关系图 Modal

@MainActor
struct ExpandedGraphSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("全局链路关系图谱", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                Text("拖拽节点拉动弹簧 · 拖拽空白平移 · 滚轮缩放 · 点击节点跳转")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg4)
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Theme.s1)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            ObsidianGraphView(isExpandedModal: true)
        }
        .frame(width: 960, height: 680)
    }
}
