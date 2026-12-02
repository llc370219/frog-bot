import AppKit
import SwiftUI

/// Frog Bot V2 原生总控面板（Popover / Sheet）：
/// 集成三大核心交互组件：1) 审查审批卡（支持永久加白名单）2) 就绪重放过验证画布 3) CLI 实时日志抽屉 + 跨服 Mesh 状态。
@MainActor
struct V2ControlDrawerView: View {
    let server: ServerEntry
    var botID: String = "main"
    @State private var tab = 0
    @State private var selectedTaskID: String?
    @State private var taskDiff: V2CLIDiffReport?
    @State private var cliActionMsg: String?
    @State private var memoryView: BotMemoryView?
    @State private var focusDraft = ""
    @State private var memoryBusy = false
    @State private var captchaText = ""
    @State private var dragStartNorm: CGPoint?

    private var gw: GatewayClient { server.gateway }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Frog V2 总控中心", systemImage: "shield.lefthalf.filled")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Circle()
                    .fill(gw.connected ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(gw.nodeID.isEmpty ? (gw.connected ? "WS 在线" : "重连中") : gw.nodeID)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Button {
                    Task { await gw.refreshStatusREST(server) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Picker("", selection: $tab) {
                Text("审批 (\(gw.pendingApprovals.count))").tag(0)
                Text("过验证 (\(gw.verifySessions.count))").tag(1)
                Text("多 Agent (\(gw.cliTasks.count))").tag(2)
                Text("记忆/方向").tag(3)
                Text("Mesh (\(gw.meshPeers.count))").tag(4)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Divider()

            Group {
                switch tab {
                case 0: approvalsPane
                case 1: verifyPane
                case 2: cliLogsPane
                case 3: memoryFocusPane
                default: meshPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 500)
        .onAppear {
            Task {
                await gw.refreshStatusREST(server)
                await loadMemoryFocus()
            }
        }
        .onChange(of: tab) { _, next in
            if next == 3 {
                Task { await loadMemoryFocus() }
            }
        }
    }

    // MARK: 1. 审查审批卡片（批准一次 / 批准并加白名单 / 拒绝）

    private var approvalsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if gw.pendingApprovals.isEmpty {
                    ContentUnavailableView("暂无待审批安全项", systemImage: "checkmark.shield", description: Text("所有密钥访问与敏感动作均处于安全状态"))
                        .padding(.top, 60)
                } else {
                    ForEach(gw.pendingApprovals) { card in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(card.action)
                                    .font(.system(size: 12, weight: .semibold))
                                if card.tainted {
                                    Text("含外部污点")
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Text("来源: \(card.triggerSource)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            if let dom = card.targetDomain, !dom.isEmpty {
                                Text("目标域名：\(dom)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Text(card.summary)
                                .font(.system(size: 12))
                            Text(card.reason)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Button("批准一次") {
                                    gw.decideApproval(cardID: card.id, choice: "allow_once")
                                }
                                .buttonStyle(.borderedProminent)
                                if card.canWhitelist, let dom = card.whitelistDomain {
                                    Button("批准并加白名单 (\(dom))") {
                                        gw.decideApproval(cardID: card.id, choice: "allow_whitelist", whitelistDomain: dom)
                                    }
                                    .buttonStyle(.bordered)
                                }
                                Spacer()
                                Button("拒绝", role: .destructive) {
                                    gw.decideApproval(cardID: card.id, choice: "deny")
                                }
                                .buttonStyle(.bordered)
                            }
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .padding(12)
        }
    }

    // MARK: 2. 远程过验证触控/键鼠画布（就绪重放 Ready-to-Verify）

    private var verifyPane: some View {
        VStack(spacing: 10) {
            if let activeID = gw.activeVerifyID {
                VStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack {
                            Color.black.opacity(0.88)
                            if let img = gw.latestFrame {
                                Image(nsImage: img)
                                    .resizable()
                                    .scaledToFit()
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onEnded { val in
                                                let w = max(1, geo.size.width)
                                                let h = max(1, geo.size.height)
                                                let x0 = Double(val.startLocation.x / w)
                                                let y0 = Double(val.startLocation.y / h)
                                                let x1 = Double(val.location.x / w)
                                                let y1 = Double(val.location.y / h)
                                                let dist = hypot(val.translation.width, val.translation.height)
                                                if dist < 6 {
                                                    gw.sendVerifyClick(sessionID: activeID, normX: x1, normY: y1)
                                                } else {
                                                    gw.sendVerifyDrag(sessionID: activeID, x0: x0, y0: y0, x1: x1, y1: y1)
                                                }
                                            }
                                    )
                            } else {
                                ProgressView("正在冷启浏览器并连接 CDP 画面推流…")
                                    .foregroundStyle(.white)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .frame(height: 270)

                    HStack(spacing: 8) {
                        TextField("输入图形/短信验证码…", text: $captchaText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                guard !captchaText.isEmpty else { return }
                                gw.sendVerifyText(sessionID: activeID, text: captchaText)
                                captchaText = ""
                            }
                        Button("发送文本") {
                            guard !captchaText.isEmpty else { return }
                            gw.sendVerifyText(sessionID: activeID, text: captchaText)
                            captchaText = ""
                        }
                        Button("完成验证") {
                            gw.completeVerify(sessionID: activeID)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("关闭") {
                            gw.cancelVerify(sessionID: activeID)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(12)
            } else if gw.verifySessions.isEmpty {
                ContentUnavailableView("暂无待验证任务", systemImage: "hand.tap", description: Text("后台遇到滑块/登录过期时会释放内存挂起，等你点击「开始验证」再实时重放"))
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(gw.verifySessions) { sess in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sess.reason).font(.system(size: 12.5, weight: .medium))
                                    Text("\(sess.botID) · \(sess.url)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Button("我现在有空，开始验证") {
                                    gw.startVerify(sessionID: sess.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    // MARK: 3. 多 Agent 并行池与 Worktree 分支管理

    private var cliLogsPane: some View {
        let selectedTask = gw.cliTasks.first { $0.id == selectedTaskID }
        return HSplitView {
            List(gw.cliTasks, selection: $selectedTaskID) { t in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text("\(t.cli) · \(t.mode)").font(.system(size: 11.5, weight: .semibold))
                        if let role = t.role, !role.isEmpty {
                            Text(role)
                                .font(.system(size: 9.5, weight: .medium))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Theme.accent.opacity(0.14), in: Capsule())
                                .foregroundStyle(Theme.accent)
                        }
                        Spacer()
                        Text(t.status).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if let branch = t.branch, !branch.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch").font(.system(size: 9))
                            Text(branch).font(.system(size: 10, design: .monospaced)).lineLimit(1)
                            if t.merged == true {
                                Text("已合并")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.green)
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    Text(t.promptBrief ?? t.id).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .tag(t.id)
            }
            .frame(minWidth: 185, maxWidth: 235)
            .onChange(of: selectedTaskID) { _, tid in
                taskDiff = nil
                cliActionMsg = nil
                if let tid { gw.subscribeCLILog(taskID: tid) }
            }

            VStack(spacing: 0) {
                if let tid = selectedTaskID {
                    HStack(spacing: 6) {
                        Text(tid).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                        Spacer()
                        if let branch = selectedTask?.branch, !branch.isEmpty {
                            Button(taskDiff == nil ? "查看 Diff" : "看日志") {
                                if taskDiff != nil {
                                    taskDiff = nil
                                } else {
                                    Task {
                                        do {
                                            taskDiff = try await gw.fetchCLIDiff(server, taskID: tid)
                                        } catch {
                                            cliActionMsg = error.localizedDescription
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if selectedTask?.merged != true {
                                Button("合并分支") {
                                    Task {
                                        do {
                                            let res = try await gw.mergeCLITask(server, taskID: tid, cleanup: true)
                                            cliActionMsg = res.summary
                                        } catch {
                                            cliActionMsg = error.localizedDescription
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            if selectedTask?.cleanedUp != true {
                                Button("清理") {
                                    Task {
                                        do {
                                            try await gw.cleanupCLIWorktree(server, taskID: tid)
                                            cliActionMsg = "已清理 Worktree"
                                        } catch {
                                            cliActionMsg = error.localizedDescription
                                        }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        Button("叫停", role: .destructive) {
                            gw.cancelCLITask(taskID: tid)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(8)
                    if let msg = cliActionMsg, !msg.isEmpty {
                        Text(msg)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                    }
                    Divider()
                    ScrollView {
                        if let diff = taskDiff {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(diff.base_branch) → \(diff.branch)（\((diff.files ?? []).count) 个文件）")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.green)
                                if let stat = diff.stat, !stat.isEmpty {
                                    Text(stat).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                                }
                                Text(diff.patch ?? "无代码差异")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        } else {
                            Text(gw.cliLogs[tid] ?? selectedTask?.structuredOutput ?? selectedTask?.summary ?? "正在加载日志流…")
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                    }
                } else {
                    Text("选择左侧多 Agent 任务查看实时日志、Git Diff 或合并分支").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: 4. 记忆与方向（FOCUS.md + USER.md + MEMORY.md）

    private var memoryFocusPane: some View {
        let count = focusDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("FOCUS.md · 当前方向便利贴（Bot: \(botID)）", systemImage: "safari")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("\(count) / 600 字")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(count > 600 ? Color.red : .secondary)
                    }
                    TextEditor(text: $focusDraft)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 100)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 8) {
                        Button("保存 FOCUS.md") {
                            Task { await saveMemoryFocus(clear: false) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(memoryBusy || count > 600)

                        Button("清空") {
                            Task { await saveMemoryFocus(clear: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(memoryBusy)

                        Spacer()

                        Button("重置大脑 / 刷新静态快照") {
                            Task {
                                memoryBusy = true
                                defer { memoryBusy = false }
                                do {
                                    try await gw.resetBotBrain(server, botID: botID)
                                    cliActionMsg = "已重置大脑会话并刷新记忆快照"
                                } catch {
                                    cliActionMsg = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(memoryBusy)
                    }
                    if let msg = cliActionMsg, !msg.isEmpty {
                        Text(msg).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

                if let mv = memoryView {
                    HStack(alignment: .top, spacing: 10) {
                        memoryCard(title: "USER.md（共享画像）", block: mv.user)
                        memoryCard(title: "MEMORY.md（本 Bot 经验）", block: mv.memory)
                    }
                }
            }
            .padding(12)
        }
    }

    private func memoryCard(title: String, block: BotMemoryBlockSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text("\(block.usage.used_chars)/\(block.usage.max_chars)")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            let entries = block.entries ?? []
            if entries.isEmpty {
                Text("暂无条目").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                ForEach(entries) { e in
                    Text("[#\(e.id)] \(e.content)")
                        .font(.system(size: 11))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }

    private func loadMemoryFocus() async {
        memoryBusy = true
        defer { memoryBusy = false }
        if let mv = try? await gw.fetchBotMemory(server, botID: botID) {
            memoryView = mv
            focusDraft = mv.focus?.content ?? ""
        }
    }

    private func saveMemoryFocus(clear: Bool) async {
        memoryBusy = true
        defer { memoryBusy = false }
        do {
            let content = clear ? "" : focusDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let res = try await gw.saveBotFocus(server, botID: botID, content: content, action: clear ? "clear" : "set")
            focusDraft = res.content
            cliActionMsg = res.note ?? "FOCUS.md 已更新"
            await loadMemoryFocus()
        } catch {
            cliActionMsg = error.localizedDescription
        }
    }

    // MARK: 5. FrogLink Mesh 跨服节点漫游

    private var meshPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if gw.meshPeers.isEmpty {
                    ContentUnavailableView("暂未配对跨服节点", systemImage: "network", description: Text("使用 frogctl pair 生成配对码连接家用 NAS 或其他服务器"))
                        .padding(.top, 60)
                } else {
                    ForEach(gw.meshPeers) { peer in
                        HStack {
                            Circle().fill(peer.online ? Color.green : Color.gray).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(peer.nodeID) \(peer.networkTag ?? "")").font(.system(size: 12.5, weight: .semibold))
                                Text("Bots: \((peer.bots ?? []).joined(separator: ", "))").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(peer.connectedVia ?? (peer.online ? "在线" : "离线"))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(12)
        }
    }
}
