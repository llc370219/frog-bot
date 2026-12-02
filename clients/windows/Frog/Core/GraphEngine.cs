namespace Frog.Core;

public enum GraphNodeKind { Machine, Bot, Agent, Project, Conversation }

public enum GraphDataMode { Showcase, Live }

public static class GraphNodeKindMeta
{
    public static readonly GraphNodeKind[] All =
        [GraphNodeKind.Machine, GraphNodeKind.Bot, GraphNodeKind.Agent, GraphNodeKind.Project, GraphNodeKind.Conversation];

    public static string Label(GraphNodeKind k) => k switch
    {
        GraphNodeKind.Machine => "机器",
        GraphNodeKind.Bot => "Bot",
        GraphNodeKind.Agent => "Agent",
        GraphNodeKind.Project => "项目",
        GraphNodeKind.Conversation => "对话",
        _ => ""
    };

    /// <summary>
    /// 与 macOS 重构版一致的克制 Obsidian 2D 节点半径。
    /// </summary>
    public static double BaseRadius(GraphNodeKind k) => k switch
    {
        GraphNodeKind.Bot => 10.5,
        GraphNodeKind.Machine => 7.4,
        GraphNodeKind.Agent => 8.2,
        GraphNodeKind.Project => 6.0,
        GraphNodeKind.Conversation => 4.0,
        _ => 6.0
    };
}

public abstract record GraphNodeAction
{
    public sealed record Server(Guid ServerId) : GraphNodeAction;
    public sealed record Bot(BotRef Ref) : GraphNodeAction;
    public sealed record Agent(Guid ServerId, string AgentId) : GraphNodeAction;
    public sealed record Project(Guid ServerId, string ProjectId) : GraphNodeAction;
    public sealed record CodingSession(Guid ServerId, AgySessionSummary Summary) : GraphNodeAction;
    public sealed record BotConversation(BotRef Ref) : GraphNodeAction;
}

public sealed record GraphNode(
    string Id,
    GraphNodeKind Kind,
    string Label,
    string Subtitle,
    bool IsBusy,
    bool IsWarning,
    bool IsOffline,
    string? BotAvatarFile,
    string? AgentIconId,
    GraphNodeAction? Action
);

public sealed record GraphEdge(string Source, string Target, string Relation, bool Dashed = false, bool Strong = false)
{
    public string Id => string.CompareOrdinal(Source, Target) < 0
        ? $"{Source}--{Target}|{Relation}"
        : $"{Target}--{Source}|{Relation}";
}

public sealed record WorkspaceGraphSnapshot(
    List<GraphNode> Nodes,
    List<GraphEdge> Edges,
    string? ActiveNodeId
);

public struct Vec2
{
    public double X;
    public double Y;
    public Vec2(double x, double y) { X = x; Y = y; }
}

/// <summary>
/// 构建真实运行态 + 复杂展示态（机器 / Bot 真头像 / Agent 官方 Logo / 项目 / 对话）的 2D 链路拓扑。
/// </summary>
public static class WorkspaceGraphBuilder
{
    public static WorkspaceGraphSnapshot Build(
        AppModel model,
        HashSet<GraphNodeKind> visibleKinds,
        bool localFocusOnly,
        GraphDataMode dataMode)
    {
        var nodesById = new Dictionary<string, GraphNode>();
        var edgesById = new Dictionary<string, GraphEdge>();

        void AddNode(GraphNode n) => nodesById.TryAdd(n.Id, n);
        void AddEdge(string src, string dst, string rel, bool dashed = false, bool strong = false)
        {
            if (src == dst) return;
            var e = new GraphEdge(src, dst, rel, dashed, strong);
            edgesById.TryAdd(e.Id, e);
        }

        string? primaryMachineId = null;
        string? primaryBotId = null;
        string? primaryProjectId = null;
        var liveAgentNodeByKey = new Dictionary<string, string>();

        foreach (var server in model.Servers)
        {
            var srvId = $"machine:{server.Id:D}";
            primaryMachineId ??= srvId;
            var srvSub = server.Status switch
            {
                ServerStatus.Online => server.Config.IsLocalHost ? "本机 · 在线" : (server.Config.TunnelBadge ?? "在线"),
                ServerStatus.Connecting => "连接中…",
                ServerStatus.NeedsLogin => "需要重新登录",
                _ => "离线"
            };
            AddNode(new GraphNode(
                srvId, GraphNodeKind.Machine, server.Name, srvSub,
                false, server.Status == ServerStatus.NeedsLogin, !server.IsOnline,
                null, null, new GraphNodeAction.Server(server.Id)));

            var ws = model.Workspace(server);
            var agy = ws.Agy;

            foreach (var group in server.Devices.Where(d => d.Id != "local"))
            {
                var peerId = $"peer:{server.Id:D}:{group.Id}";
                AddNode(new GraphNode(
                    peerId, GraphNodeKind.Machine, group.Name,
                    group.Online ? "互联机器 · 在线" : "互联机器 · 离线",
                    false, false, !group.Online, null, null,
                    new GraphNodeAction.Server(server.Id)));
                AddEdge(srvId, peerId, "mesh", dashed: true);
            }

            foreach (var peer in server.Gateway.MeshPeers)
            {
                var peerId = $"mesh:{server.Id:D}:{peer.NodeId}";
                AddNode(new GraphNode(
                    peerId, GraphNodeKind.Machine,
                    string.IsNullOrEmpty(peer.Name) ? peer.NodeId : peer.Name,
                    peer.Online ? $"Mesh · {peer.ConnectedVia ?? "在线"}" : "Mesh · 离线",
                    false, false, !peer.Online, null, null,
                    new GraphNodeAction.Server(server.Id)));
                AddEdge(srvId, peerId, "mesh", dashed: true);
            }

            var botNodeIdByBotId = new Dictionary<string, string>();
            foreach (var group in server.Devices)
            {
                var hostNodeId = group.Id == "local" ? srvId : $"peer:{server.Id:D}:{group.Id}";
                foreach (var bot in group.Bots)
                {
                    var bref = new BotRef(server.Id, group.Id, bot.Id);
                    var bid = $"bot:{bref.Key}";
                    primaryBotId ??= bid;
                    if (group.Id == "local") botNodeIdByBotId[bot.Id] = bid;

                    var sess = model.Session(bref);
                    bool busy = sess is { Busy: true } || sess is { Working: true };
                    bool warn = (sess?.PendingApprovals ?? 0) > 0;
                    string sub = warn ? $"{sess!.PendingApprovals} 个操作待确认"
                        : busy ? "正在工作中"
                        : !group.Online ? "所属机器离线"
                        : (group.Id == "local" ? server.Name : group.Name);

                    AddNode(new GraphNode(
                        bid, GraphNodeKind.Bot, bot.Name, sub,
                        busy, warn, !group.Online,
                        bot.ResolveAvatarFile(), null,
                        new GraphNodeAction.Bot(bref)));
                    AddEdge(hostNodeId, bid, "hosts", strong: true);

                    if (sess is not null)
                    {
                        var liveTask = sess.Running.FirstOrDefault();
                        int msgCount = sess.Msgs.Count;
                        if (liveTask is not null || msgCount > 0)
                        {
                            var convId = $"bconv:{bref.Key}";
                            AddNode(new GraphNode(
                                convId, GraphNodeKind.Conversation,
                                liveTask?.Title ?? $"{bot.Name} 对话",
                                liveTask is not null ? "运行中任务" : $"{msgCount} 条消息",
                                busy, warn, false, null, null,
                                new GraphNodeAction.BotConversation(bref)));
                            AddEdge(bid, convId, "chat");
                        }
                    }
                }
            }

            var agentNodeIdByKey = new Dictionary<string, string>();
            foreach (var cli in agy.InstalledAgents)
            {
                var key = cli.Id.ToLowerInvariant();
                var aid = $"agent:{server.Id:D}:{key}";
                agentNodeIdByKey[key] = aid;
                liveAgentNodeByKey.TryAdd(key, aid);
                AddNode(new GraphNode(
                    aid, GraphNodeKind.Agent, cli.Name,
                    string.IsNullOrEmpty(cli.Version) ? "Coding CLI" : $"CLI · {cli.Version}",
                    false, false, false, null, key,
                    new GraphNodeAction.Agent(server.Id, cli.Id)));
                AddEdge(srvId, aid, "cli");
            }

            var projectNodeIdById = new Dictionary<string, string>();
            foreach (var proj in agy.Projects)
            {
                var pid = $"proj:{server.Id:D}:{proj.Id}";
                primaryProjectId ??= pid;
                projectNodeIdById[proj.Id] = pid;
                int changed = proj.ChangedFiles ?? 0;
                var parts = new List<string>();
                if (!string.IsNullOrEmpty(proj.Branch)) parts.Add(proj.Branch);
                if (changed > 0) parts.Add($"{changed} 改动");
                var sub = parts.Count > 0 ? string.Join(" · ", parts) : (string.IsNullOrEmpty(proj.Path) ? server.Name : Fmt.Base(proj.Path));
                bool projBusy = agy.Sessions.Any(s => s.ProjectId == proj.Id && s.Busy);
                AddNode(new GraphNode(
                    pid, GraphNodeKind.Project, proj.Name, sub,
                    projBusy, false, false, null, null,
                    new GraphNodeAction.Project(server.Id, proj.Id)));
                AddEdge(srvId, pid, "project", strong: true);
            }

            foreach (var (botId, cfg) in ws.WorkspaceConfigs)
            {
                if (!botNodeIdByBotId.TryGetValue(botId, out var bNodeId)) continue;
                foreach (var link in cfg.LinkedProjects)
                {
                    if (projectNodeIdById.TryGetValue(link.ProjectId, out var pNodeId))
                        AddEdge(bNodeId, pNodeId, "bot-project", strong: link.Writable);
                }
                foreach (var peerBotId in cfg.LinkedBots)
                {
                    if (botNodeIdByBotId.TryGetValue(peerBotId, out var targetBNode))
                        AddEdge(bNodeId, targetBNode, "bot-bot", dashed: true);
                }
                var boundAgents = new HashSet<string>(cfg.Agents.Where(a => a.Enabled).Select(a => a.Id.ToLowerInvariant()));
                if (!string.IsNullOrWhiteSpace(cfg.PrimaryAgent))
                    boundAgents.Add(cfg.PrimaryAgent.ToLowerInvariant());
                foreach (var agKey in boundAgents)
                {
                    var aid = agentNodeIdByKey.GetValueOrDefault(agKey, $"agent:{server.Id:D}:{agKey}");
                    if (!nodesById.ContainsKey(aid))
                    {
                        agentNodeIdByKey[agKey] = aid;
                        AddNode(new GraphNode(
                            aid, GraphNodeKind.Agent, CodingAgentMeta.DisplayName(agKey),
                            "Bot 绑定 Agent", false, false, false, null, agKey,
                            new GraphNodeAction.Agent(server.Id, agKey)));
                        AddEdge(srvId, aid, "cli");
                    }
                    AddEdge(bNodeId, aid, "bot-agent");
                }
            }

            foreach (var sess in agy.Sessions.Take(14))
            {
                var cid = $"csess:{server.Id:D}:{sess.Id}";
                var agKey = (string.IsNullOrEmpty(sess.Agent) ? "agy" : sess.Agent).ToLowerInvariant();
                var agDisplay = CodingAgentMeta.DisplayName(agKey, sess.AgentName);
                AddNode(new GraphNode(
                    cid, GraphNodeKind.Conversation,
                    string.IsNullOrEmpty(sess.Title) ? "新对话" : sess.Title,
                    $"{agDisplay} · {sess.Mode}",
                    sess.Busy, sess.PendingPermissions > 0, false,
                    null, null, new GraphNodeAction.CodingSession(server.Id, sess)));

                if (projectNodeIdById.TryGetValue(sess.ProjectId, out var pNodeId))
                    AddEdge(pNodeId, cid, "proj-session");
                else
                    AddEdge(srvId, cid, "srv-session");

                var aid = agentNodeIdByKey.GetValueOrDefault(agKey, $"agent:{server.Id:D}:{agKey}");
                if (!nodesById.ContainsKey(aid))
                {
                    agentNodeIdByKey[agKey] = aid;
                    AddNode(new GraphNode(
                        aid, GraphNodeKind.Agent, agDisplay, "Coding CLI",
                        false, false, false, null, agKey,
                        new GraphNodeAction.Agent(server.Id, agKey)));
                    AddEdge(srvId, aid, "cli");
                }
                AddEdge(aid, cid, "agent-session");
            }
        }

        // 复杂多节点 Obsidian 2D 演示拓扑（同步 macOS 演示数据）
        if (dataMode == GraphDataMode.Showcase)
        {
            var rootMachine = primaryMachineId ?? "demo:machine:local";
            if (!nodesById.ContainsKey(rootMachine))
            {
                AddNode(new GraphNode(rootMachine, GraphNodeKind.Machine, "Windows 工作站", "本机 · 在线",
                    false, false, false, null, null, null));
            }
            const string nasMachine = "demo:machine:nas";
            const string tokyoMachine = "demo:machine:tokyo";
            AddNode(new GraphNode(nasMachine, GraphNodeKind.Machine, "家庭 NAS", "Mesh · 局域网直连", false, false, false, null, null, null));
            AddNode(new GraphNode(tokyoMachine, GraphNodeKind.Machine, "东京云节点", "E2EE · WSS 隧道", true, false, false, null, null, null));
            AddEdge(rootMachine, nasMachine, "mesh", dashed: true, strong: true);
            AddEdge(rootMachine, tokyoMachine, "mesh", dashed: true, strong: true);
            AddEdge(nasMachine, tokyoMachine, "mesh-ring", dashed: true);

            (string id, string name, string sub, int slot, string host, bool busy, bool warn)[] demoBots =
            [
                ("demo:bot:arch", "架构师小蛙", "正在梳理模块依赖", 14, rootMachine, true, false),
                ("demo:bot:review", "代码审查员", "实时 PR 审计", 37, rootMachine, true, false),
                ("demo:bot:ops", "运维值守", "东京云节点 · 自动巡检", 61, tokyoMachine, false, false),
                ("demo:bot:research", "研究助手", "资料检索与知识汇总", 88, rootMachine, false, false),
                ("demo:bot:sched", "日程管家", "每日 09:00 早报调度", 112, nasMachine, false, false),
                ("demo:bot:sec", "安全哨兵", "1 个敏感操作待确认", 145, tokyoMachine, false, true),
            ];
            foreach (var b in demoBots)
            {
                AddNode(new GraphNode(b.id, GraphNodeKind.Bot, b.name, b.sub, b.busy, b.warn, false,
                    $"avatar-{b.slot:D3}.webp", null, null));
                AddEdge(b.host, b.id, "hosts", strong: true);
            }

            var leadBot = primaryBotId ?? "demo:bot:arch";
            AddEdge(leadBot, "demo:bot:arch", "bot-bot", dashed: true);
            AddEdge(leadBot, "demo:bot:sched", "bot-bot", dashed: true);
            AddEdge("demo:bot:arch", "demo:bot:review", "bot-bot", dashed: true);
            AddEdge("demo:bot:ops", "demo:bot:sec", "bot-bot", dashed: true);
            AddEdge("demo:bot:research", leadBot, "bot-bot", dashed: true);

            string EnsureAgent(string key, string name, string host)
            {
                if (liveAgentNodeByKey.TryGetValue(key, out var existing)) return existing;
                var id = $"demo:agent:{key}";
                AddNode(new GraphNode(id, GraphNodeKind.Agent, name, "Coding CLI", false, false, false, null, key, null));
                AddEdge(host, id, "cli");
                return id;
            }
            var agAgy = EnsureAgent("agy", "Antigravity", rootMachine);
            var agClaude = EnsureAgent("claude", "Claude Code", rootMachine);
            var agCodex = EnsureAgent("codex", "Codex", rootMachine);
            var agGemini = EnsureAgent("gemini", "Gemini CLI", nasMachine);
            var agGrok = EnsureAgent("grok", "Grok CLI", tokyoMachine);
            var agOpen = EnsureAgent("opencode", "OpenCode", nasMachine);

            var pMain = primaryProjectId ?? "demo:proj:frog";
            if (!nodesById.ContainsKey(pMain))
            {
                AddNode(new GraphNode(pMain, GraphNodeKind.Project, "frog-bot", "main · 4 改动", true, false, false, null, null, null));
                AddEdge(rootMachine, pMain, "project", strong: true);
            }
            const string pWin = "demo:proj:win";
            const string pMac = "demo:proj:macos";
            const string pRelay = "demo:proj:relay";
            const string pVault = "demo:proj:vault";
            const string pK8s = "demo:proj:k8s";
            AddNode(new GraphNode(pWin, GraphNodeKind.Project, "frog-windows", "wpf/native · 6 改动", true, false, false, null, null, null));
            AddNode(new GraphNode(pMac, GraphNodeKind.Project, "frog-macos", "main · 2 改动", false, false, false, null, null, null));
            AddNode(new GraphNode(pRelay, GraphNodeKind.Project, "e2ee-relay", "prod · 稳定运行", false, false, false, null, null, null));
            AddNode(new GraphNode(pVault, GraphNodeKind.Project, "obsidian-vault", "知识库 · 自动同步", false, false, false, null, null, null));
            AddNode(new GraphNode(pK8s, GraphNodeKind.Project, "homelab-infra", "nas-stack · 1 改动", false, false, false, null, null, null));

            AddEdge(rootMachine, pWin, "project", strong: true);
            AddEdge(rootMachine, pMac, "project", strong: true);
            AddEdge(tokyoMachine, pRelay, "project", strong: true);
            AddEdge(nasMachine, pVault, "project", strong: true);
            AddEdge(nasMachine, pK8s, "project", strong: true);

            AddEdge(leadBot, pMain, "bot-project", strong: true);
            AddEdge(leadBot, agAgy, "bot-agent");
            AddEdge("demo:bot:arch", pWin, "bot-project", strong: true);
            AddEdge("demo:bot:arch", agClaude, "bot-agent");
            AddEdge("demo:bot:review", pMain, "bot-project", strong: true);
            AddEdge("demo:bot:review", pMac, "bot-project");
            AddEdge("demo:bot:review", agCodex, "bot-agent");
            AddEdge("demo:bot:ops", pRelay, "bot-project", strong: true);
            AddEdge("demo:bot:ops", pK8s, "bot-project", strong: true);
            AddEdge("demo:bot:ops", agGrok, "bot-agent");
            AddEdge("demo:bot:research", pVault, "bot-project", strong: true);
            AddEdge("demo:bot:research", agGemini, "bot-agent");
            AddEdge("demo:bot:sec", pRelay, "bot-project");
            AddEdge("demo:bot:sched", pVault, "bot-project");

            (string id, string title, string sub, bool busy, bool warn, string[] links)[] demoConvs =
            [
                ("demo:conv:1", "Windows 原生重构", "Antigravity · auto", true, false, [pWin, agAgy, "demo:bot:arch"]),
                ("demo:conv:2", "关系图谱交互", "Claude Code · high", true, false, [pWin, agClaude]),
                ("demo:conv:3", "双端状态同步", "Codex · xhigh", false, false, [pMac, agCodex]),
                ("demo:conv:4", "E2EE 隧道压测", "Grok CLI · auto", true, false, [pRelay, agGrok, "demo:bot:ops"]),
                ("demo:conv:5", "PR 安全审查", "Codex · review", false, false, [pMain, agCodex, "demo:bot:review"]),
                ("demo:conv:6", "双链知识索引", "Gemini CLI · fast", false, false, [pVault, agGemini, "demo:bot:research"]),
                ("demo:conv:7", "NAS 镜像巡检", "OpenCode · auto", false, false, [pK8s, agOpen, "demo:bot:ops"]),
                ("demo:conv:8", "早间汇总调度", "Bot 自动化对话", false, false, ["demo:bot:sched", pVault]),
                ("demo:conv:9", "高危密钥审批", "待人工确认", false, true, ["demo:bot:sec", pRelay]),
                ("demo:conv:10", "模型额度探针", "Antigravity · auto", false, false, [pMain, agAgy, leadBot]),
                ("demo:conv:11", "WPF 渲染调优", "Claude Code · high", false, false, [pWin, agClaude]),
                ("demo:conv:12", "CLI 鉴权网关", "Gemini CLI · auto", false, false, [pMain, agGemini]),
            ];
            foreach (var c in demoConvs)
            {
                AddNode(new GraphNode(c.id, GraphNodeKind.Conversation, c.title, c.sub, c.busy, c.warn, false, null, null, null));
                foreach (var target in c.links) AddEdge(c.id, target, "conv-link");
            }
        }

        string? activeNodeId = null;
        if (model.Mode == WorkspaceMode.Coding && model.CodingSelection is { } csel)
        {
            var cid = $"csess:{csel.ServerId:D}:{csel.SessionId}";
            var pid = $"proj:{csel.ServerId:D}:{csel.ProjectId}";
            activeNodeId = nodesById.ContainsKey(cid) ? cid : (nodesById.ContainsKey(pid) ? pid : null);
        }
        if (activeNodeId is null && model.BotSelection is { } bsel)
        {
            var bid = $"bot:{bsel.Key}";
            if (nodesById.ContainsKey(bid)) activeNodeId = bid;
        }
        if (activeNodeId is null && model.ActiveServer is { } asrv)
        {
            var mid = $"machine:{asrv.Id:D}";
            if (nodesById.ContainsKey(mid)) activeNodeId = mid;
        }
        activeNodeId ??= primaryBotId ?? primaryMachineId;

        var allowed = new HashSet<string>(nodesById.Values.Where(n => visibleKinds.Contains(n.Kind)).Select(n => n.Id));
        if (localFocusOnly && activeNodeId is not null && allowed.Contains(activeNodeId))
        {
            var adj = new Dictionary<string, HashSet<string>>();
            foreach (var e in edgesById.Values)
            {
                if (!allowed.Contains(e.Source) || !allowed.Contains(e.Target)) continue;
                if (!adj.TryGetValue(e.Source, out var s1)) adj[e.Source] = s1 = new();
                if (!adj.TryGetValue(e.Target, out var s2)) adj[e.Target] = s2 = new();
                s1.Add(e.Target);
                s2.Add(e.Source);
            }
            var keep = new HashSet<string> { activeNodeId };
            var frontier = new HashSet<string> { activeNodeId };
            for (int hop = 0; hop < 2; hop++)
            {
                var next = new HashSet<string>();
                foreach (var u in frontier)
                {
                    if (!adj.TryGetValue(u, out var nbrs)) continue;
                    foreach (var v in nbrs)
                    {
                        if (keep.Add(v)) next.Add(v);
                    }
                }
                frontier = next;
            }
            allowed = keep;
        }

        var finalNodes = nodesById.Values.Where(n => allowed.Contains(n.Id)).OrderBy(n => n.Id, StringComparer.Ordinal).ToList();
        var finalEdges = edgesById.Values.Where(e => allowed.Contains(e.Source) && allowed.Contains(e.Target))
            .OrderBy(e => e.Id, StringComparer.Ordinal).ToList();

        return new WorkspaceGraphSnapshot(
            finalNodes, finalEdges,
            activeNodeId is not null && allowed.Contains(activeNodeId) ? activeNodeId : null);
    }
}

/// <summary>
/// Obsidian 2D 力导向物理布局引擎（强斥力 + 最小间距防碰撞 + 收敛自动休眠 0% CPU）。
/// 与 macOS 重构版参数完全一致，避免节点拥挤叠压。
/// </summary>
public sealed class ObsidianGraphEngine2D
{
    public List<GraphNode> Nodes { get; private set; } = new();
    public List<GraphEdge> Edges { get; private set; } = new();
    public Dictionary<string, Vec2> Positions { get; } = new();
    public Dictionary<string, int> Degrees { get; } = new();
    public bool IsSimulating { get; private set; }

    private readonly Dictionary<string, Vec2> _velocities = new();
    private string? _pinnedNodeId;
    private string _lastTopologySignature = "";

    public void Update(WorkspaceGraphSnapshot snapshot)
    {
        var sig = string.Join(",", snapshot.Nodes.Select(n => n.Id)) + "|" +
                  string.Join(",", snapshot.Edges.Select(e => e.Id));
        bool topologyChanged = sig != _lastTopologySignature;
        _lastTopologySignature = sig;

        Nodes = snapshot.Nodes;
        Edges = snapshot.Edges;

        Degrees.Clear();
        var adj = new Dictionary<string, List<string>>();
        foreach (var e in Edges)
        {
            Degrees[e.Source] = Degrees.GetValueOrDefault(e.Source) + 1;
            Degrees[e.Target] = Degrees.GetValueOrDefault(e.Target) + 1;
            if (!adj.TryGetValue(e.Source, out var l1)) adj[e.Source] = l1 = new();
            if (!adj.TryGetValue(e.Target, out var l2)) adj[e.Target] = l2 = new();
            l1.Add(e.Target);
            l2.Add(e.Source);
        }

        var valid = new HashSet<string>(Nodes.Select(n => n.Id));
        foreach (var k in Positions.Keys.Where(k => !valid.Contains(k)).ToList()) Positions.Remove(k);
        foreach (var k in _velocities.Keys.Where(k => !valid.Contains(k)).ToList()) _velocities.Remove(k);

        foreach (var node in Nodes)
        {
            if (Positions.ContainsKey(node.Id)) continue;
            double angle = DeterministicAngle(node.Id);
            Vec2? nbrPos = null;
            if (adj.TryGetValue(node.Id, out var nbrs))
            {
                foreach (var nb in nbrs)
                {
                    if (Positions.TryGetValue(nb, out var np)) { nbrPos = np; break; }
                }
            }
            if (nbrPos.HasValue)
            {
                Positions[node.Id] = new Vec2(nbrPos.Value.X + Math.Cos(angle) * 105, nbrPos.Value.Y + Math.Sin(angle) * 105);
            }
            else
            {
                double ring = node.Kind switch
                {
                    GraphNodeKind.Machine => 95,
                    GraphNodeKind.Bot => 195,
                    GraphNodeKind.Project => 235,
                    GraphNodeKind.Agent => 260,
                    _ => 320
                };
                Positions[node.Id] = new Vec2(Math.Cos(angle) * ring, Math.Sin(angle) * ring);
            }
            _velocities[node.Id] = new Vec2(0, 0);
        }

        if (topologyChanged && Nodes.Count > 0)
        {
            for (int i = 0; i < 120; i++) StepPhysics(0.34);
            RecenterPositions();
            IsSimulating = true;
        }
    }

    public void BeginDrag(string nodeId, Vec2 worldPos)
    {
        _pinnedNodeId = nodeId;
        Positions[nodeId] = worldPos;
        _velocities[nodeId] = new Vec2(0, 0);
        IsSimulating = true;
    }

    public void UpdateDrag(string nodeId, Vec2 worldPos)
    {
        Positions[nodeId] = worldPos;
        _velocities[nodeId] = new Vec2(0, 0);
        IsSimulating = true;
    }

    public void EndDrag()
    {
        _pinnedNodeId = null;
        IsSimulating = true;
    }

    public double TickFrame()
    {
        if (Nodes.Count == 0) { IsSimulating = false; return 0; }
        double energy = StepPhysics(0.26);
        if (energy < 0.06 && _pinnedNodeId is null) IsSimulating = false;
        return energy;
    }

    public (double MinX, double MinY, double Width, double Height) BoundingBox()
    {
        if (Positions.Count == 0) return (-120, -120, 240, 240);
        double minX = double.PositiveInfinity, minY = double.PositiveInfinity;
        double maxX = double.NegativeInfinity, maxY = double.NegativeInfinity;
        foreach (var p in Positions.Values)
        {
            if (p.X < minX) minX = p.X;
            if (p.Y < minY) minY = p.Y;
            if (p.X > maxX) maxX = p.X;
            if (p.Y > maxY) maxY = p.Y;
        }
        return (minX, minY, Math.Max(80, maxX - minX), Math.Max(80, maxY - minY));
    }

    private void RecenterPositions()
    {
        if (Positions.Count == 0) return;
        double sx = 0, sy = 0;
        foreach (var p in Positions.Values) { sx += p.X; sy += p.Y; }
        double cx = sx / Positions.Count, cy = sy / Positions.Count;
        foreach (var k in Positions.Keys.ToList())
        {
            var p = Positions[k];
            Positions[k] = new Vec2(p.X - cx, p.Y - cy);
        }
    }

    public double StepPhysics(double dt)
    {
        int count = Nodes.Count;
        if (count == 0) return 0;

        var forces = new Dictionary<string, Vec2>(count);
        foreach (var n in Nodes) forces[n.Id] = new Vec2(0, 0);

        const double repulsion = 11500.0;
        for (int i = 0; i < count; i++)
        {
            var nodeA = Nodes[i];
            if (!Positions.TryGetValue(nodeA.Id, out var pA)) continue;
            for (int j = i + 1; j < count; j++)
            {
                var nodeB = Nodes[j];
                if (!Positions.TryGetValue(nodeB.Id, out var pB)) continue;

                double dx = pA.X - pB.X;
                double dy = pA.Y - pB.Y;
                double distSq = dx * dx + dy * dy;
                if (distSq < 9) { dx = 2.4; dy = -2.1; distSq = 10.17; }
                double dist = Math.Sqrt(distSq);
                double nx = dx / dist;
                double ny = dy / dist;

                double f = Math.Min(repulsion / distSq, 220.0);
                double minDist = (GraphNodeKindMeta.BaseRadius(nodeA.Kind) + GraphNodeKindMeta.BaseRadius(nodeB.Kind)) * 2.6 + 38.0;
                if (dist < minDist) f += (minDist - dist) * 1.45;

                double fx = nx * f, fy = ny * f;
                var fA = forces[nodeA.Id]; fA.X += fx; fA.Y += fy; forces[nodeA.Id] = fA;
                var fB = forces[nodeB.Id]; fB.X -= fx; fB.Y -= fy; forces[nodeB.Id] = fB;
            }
        }

        const double stiffness = 0.036;
        foreach (var e in Edges)
        {
            if (!Positions.TryGetValue(e.Source, out var pA) || !Positions.TryGetValue(e.Target, out var pB)) continue;
            double dx = pB.X - pA.X, dy = pB.Y - pA.Y;
            double dist = Math.Max(1.0, Math.Sqrt(dx * dx + dy * dy));
            double degFactor = Math.Min(10, Degrees.GetValueOrDefault(e.Source, 1) + Degrees.GetValueOrDefault(e.Target, 1)) * 5.2;
            double restLen = (e.Dashed ? 142.0 : 102.0) + degFactor;
            double diff = dist - restLen;
            double fx = (dx / dist) * diff * stiffness;
            double fy = (dy / dist) * diff * stiffness;

            var fA = forces[e.Source]; fA.X += fx; fA.Y += fy; forces[e.Source] = fA;
            var fB = forces[e.Target]; fB.X -= fx; fB.Y -= fy; forces[e.Target] = fB;
        }

        const double gravity = 0.0065;
        foreach (var n in Nodes)
        {
            if (!Positions.TryGetValue(n.Id, out var p)) continue;
            var f = forces[n.Id]; f.X -= p.X * gravity; f.Y -= p.Y * gravity; forces[n.Id] = f;
        }

        const double damping = 0.80;
        double totalEnergy = 0;
        foreach (var n in Nodes)
        {
            if (n.Id == _pinnedNodeId) continue;
            if (!Positions.TryGetValue(n.Id, out var p)) continue;
            var f = forces[n.Id];
            var v = _velocities.GetValueOrDefault(n.Id);
            v.X = (v.X + f.X * dt) * damping;
            v.Y = (v.Y + f.Y * dt) * damping;
            double speed = Math.Sqrt(v.X * v.X + v.Y * v.Y);
            if (speed > 26.0) { v.X = v.X / speed * 26.0; v.Y = v.Y / speed * 26.0; }
            _velocities[n.Id] = v;
            Positions[n.Id] = new Vec2(p.X + v.X, p.Y + v.Y);
            totalEnergy += speed * speed;
        }
        return totalEnergy / Math.Max(1, count);
    }

    private static double DeterministicAngle(string key)
    {
        uint h = 2166136261u;
        foreach (char c in key) h = (h ^ c) * 16777619u;
        return (h % 3600u) / 3600.0 * Math.PI * 2.0;
    }
}
