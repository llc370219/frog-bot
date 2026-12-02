import AppKit
import SwiftUI

// MARK: - ChatView 顶栏「控制 Agent」胶囊按钮 + 弹出控制面板（对齐 iOS BotSettingsDrawer 核心能力）

@MainActor
struct BotAgentControlButton: View {
    @Environment(AppModel.self) private var model
    let session: BotSession

    @State private var open = false

    private var workspace: MacHostWorkspaceStore {
        model.workspace(for: session.server)
    }

    private var currentConfig: BotWorkspaceConfig {
        if session.isLocalDevice, let cfg = workspace.workspaceConfigs[session.ref.bot] {
            return cfg
        }
        return session.workspaceConfig
    }

    private var enabledAgents: [BotAgentBinding] {
        currentConfig.agents.filter(\.enabled)
    }

    private var leadAgentID: String? {
        if let p = currentConfig.primary_agent, !p.isEmpty,
           enabledAgents.contains(where: { $0.id.lowercased() == p.lowercased() }) {
            return p
        }
        if let p = currentConfig.primary_agent, !p.isEmpty, enabledAgents.isEmpty {
            return p
        }
        return enabledAgents.first?.id
    }

    var body: some View {
        Button {
            open.toggle()
        } label: {
            HStack(spacing: 5) {
                if let leadID = leadAgentID {
                    AgentIcon(id: leadID, size: 13)
                    Text(CodingAgentMeta.displayName(leadID))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                    if enabledAgents.count > 1 {
                        Text("+\(enabledAgents.count - 1)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.fg3)
                    }
                } else {
                    Image(systemName: "cpu")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                    Text("控制 Agent")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(open ? Theme.segmentActive : Theme.segmentTrack, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Theme.segmentActiveBorder.opacity(open ? 0.9 : 0.65), Theme.line],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("控制 Agent 与协作配置（主控 Agent / 执行权限 / 深度思考 / Bot 互联）")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            BotAgentControlPopover(session: session, isPresented: $open)
                .environment(model)
        }
        .task(id: session.ref) {
            if session.isLocalDevice {
                if workspace.workspaceConfigs.isEmpty {
                    await workspace.refreshWorkspaceConfigs()
                }
                if let cfg = workspace.workspaceConfigs[session.ref.bot] {
                    session.workspaceConfig = cfg
                } else {
                    await session.loadWorkspaceConfig()
                }
            } else {
                await session.loadWorkspaceConfig()
            }
            if workspace.agy.status == nil && session.server.isOnline {
                await workspace.agy.loadAll()
            }
        }
    }
}

// MARK: - 「控制 Agent」弹出面板（控制 Agent / 深度思考 / 关联项目快捷入口 / Bot 互联）

@MainActor
struct BotAgentControlPopover: View {
    @Environment(AppModel.self) private var model
    let session: BotSession
    @Binding var isPresented: Bool

    @State private var wsConfig: BotWorkspaceConfig = .default
    @State private var apiSettings: APISettings?
    @State private var focusText = ""
    @State private var focusOriginal = ""
    @State private var savingFocus = false
    @State private var savingBrain = false
    @State private var loading = false
    @State private var error: String?
    @State private var editRevision = 0

    private var workspace: MacHostWorkspaceStore {
        model.workspace(for: session.server)
    }

    private struct PeerBotOption: Identifiable {
        let id: String
        let profile: BotProfile
        let deviceName: String
        let online: Bool
    }

    private var otherBots: [PeerBotOption] {
        var list: [PeerBotOption] = []
        for group in session.server.devices {
            let devName = group.id == "local" ? "本机" : group.name
            for bot in group.bots {
                if group.id == session.ref.device && bot.id == session.ref.bot { continue }
                let key = group.id == "local" ? bot.id : "\(group.id)/\(bot.id)"
                list.append(PeerBotOption(id: key, profile: bot, deviceName: devName, online: group.online))
            }
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.line).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 11))
                            Text(error)
                                .font(.system(size: 11.5))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button { self.error = nil } label: {
                                Image(systemName: "xmark").font(.system(size: 9.5))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(Theme.danger)
                        .padding(8)
                        .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    // 0. 聊天大脑模式 & FOCUS.md 方向便利贴
                    chatBrainAndFocusSection

                    // 1. 控制 Agent（主控 / 开关 / 独立权限模式）
                    BotControlAgentSection(
                        server: session.server,
                        workspace: workspace,
                        wsConfig: $wsConfig,
                        onSave: persistWorkspaceConfig,
                        onOpenCLIAuth: {
                            isPresented = false
                            model.sheet = .cliAuth(session.server.id)
                        }
                    )

                    // 2. 深度思考与关联项目快捷入口
                    behaviorAndLinksSection

                    // 3. Bot 互联
                    linkedBotsSection
                }
                .padding(14)
            }
            .frame(maxHeight: 460)

            Rectangle().fill(Theme.line).frame(height: 0.5)
            footerBar
        }
        .frame(width: 376)
        .background(Theme.canvas)
        .onAppear {
            if session.isLocalDevice, let cached = workspace.workspaceConfigs[session.ref.bot] {
                wsConfig = cached
            } else {
                wsConfig = session.workspaceConfig
            }
        }
        .task(id: session.ref) {
            await refresh()
        }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 9) {
            BotAvatar(client: session.client, profile: session.profile, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.profile.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Text("控制 Agent 与协作配置")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg3)
            }
            Spacer()
            if loading || workspace.agy.loading {
                ProgressView().controlSize(.mini)
            }
            Button {
                Task { await refresh(forceAgy: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .help("刷新已安装的 CLI Agent 与配置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.s1)
    }

    // MARK: 聊天大脑工作模式 & FOCUS.md 方向便利贴

    private var chatBrainAndFocusSection: some View {
        let isCLI = apiSettings?.isCLIBrain ?? (session.info?.chat_engine == "cli")
        let cliID = apiSettings?.brainCLIID ?? (session.info?.chat_cli ?? "agy")
        let focusCount = focusText.trimmingCharacters(in: .whitespacesAndNewlines).count
        let focusDirty = focusText.trimmingCharacters(in: .whitespacesAndNewlines) != focusOriginal.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("聊天大脑模式")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    if savingBrain {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(isCLI ? "CLI · \(cliID)" : "API 模式")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isCLI ? Theme.accent : Theme.fg4)
                    }
                }
                .padding(.horizontal, 2)

                VStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { isCLI ? "cli" : "api" },
                        set: { mode in switchChatEngine(mode: mode, cli: cliID) }
                    )) {
                        Text("API 模型").tag("api")
                        Text("CLI 大脑（免 Key）").tag("cli")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(savingBrain)

                    if isCLI {
                        HStack(spacing: 6) {
                            ForEach([("agy", "Antigravity"), ("claude", "Claude Code")], id: \.0) { id, label in
                                let active = cliID == id
                                Button {
                                    switchChatEngine(mode: "cli", cli: id)
                                } label: {
                                    HStack(spacing: 5) {
                                        AgentIcon(id: id, size: 13)
                                        Text(label)
                                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5)
                                    .background(active ? Theme.segmentActive : Theme.s3.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(active ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 0.6))
                                }
                                .buttonStyle(.plain)
                                .disabled(savingBrain)
                            }
                            Button {
                                resetBrainNow()
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11, weight: .medium))
                                    .frame(width: 26, height: 26)
                                    .background(Theme.s3.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help("重置大脑会话并刷新记忆快照")
                            .disabled(savingBrain)
                        }
                    }
                }
                .padding(10)
                .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("FOCUS.md · 当前大方向")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    Text("\(focusCount)/600")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(focusCount > 600 ? Theme.danger : Theme.fg4)
                }
                .padding(.horizontal, 2)

                VStack(alignment: .leading, spacing: 6) {
                    TextEditor(text: $focusText)
                        .font(.system(size: 11.5))
                        .scrollContentBackground(.hidden)
                        .frame(height: 68)
                        .padding(6)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))

                    HStack(spacing: 6) {
                        Text("极简主线与假设，不破缓存，下轮生效")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                        Spacer()
                        if !focusOriginal.isEmpty {
                            Button("清空") { saveFocusNow(clear: true) }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                .disabled(savingFocus)
                        }
                        Button(savingFocus ? "保存中…" : "保存") { saveFocusNow(clear: false) }
                            .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                            .disabled(savingFocus || !focusDirty || focusCount > 600)
                    }
                }
                .padding(10)
                .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }
        }
    }

    private func switchChatEngine(mode: String, cli: String) {
        savingBrain = true
        error = nil
        Task {
            do {
                let s = try await session.loadSettings()
                let saved: APISettings
                if mode == "cli" {
                    saved = try await session.setCLIBrain(cli: cli, model: s.chat_cli_model ?? "", fallbackAPI: s.chat_cli_fallback_api ?? false)
                } else {
                    saved = try await session.saveRoutes(
                        chatChannel: s.default_provider_id ?? "",
                        chatModel: s.model ?? "",
                        agentChannel: s.agent_provider_id ?? "",
                        agentModel: s.agent_model ?? "",
                        chatEngine: "api"
                    )
                }
                apiSettings = saved
            } catch {
                self.error = error.localizedDescription
            }
            savingBrain = false
        }
    }

    private func resetBrainNow() {
        savingBrain = true
        error = nil
        Task {
            do {
                try await session.resetBrain()
            } catch {
                self.error = error.localizedDescription
            }
            savingBrain = false
        }
    }

    private func saveFocusNow(clear: Bool) {
        savingFocus = true
        error = nil
        let next = clear ? "" : focusText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let res = try await session.saveFocus(next, action: clear ? "clear" : "set")
                focusText = res.content
                focusOriginal = res.content
            } catch {
                self.error = error.localizedDescription
            }
            savingFocus = false
        }
    }

    // MARK: 行为与关联项目快捷入口

    private var behaviorAndLinksSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("运行与项目")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 2)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "brain")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg2)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("深度思考")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                        Text("允许模型在回答前展示与使用深度推理过程")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.fg4)
                    }
                    Spacer()
                    MonochromeSwitch(
                        isOn: Binding(
                            get: { wsConfig.thinking_enabled },
                            set: { val in
                                var next = wsConfig
                                next.thinking_enabled = val
                                persistWorkspaceConfig(next)
                            }
                        )
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8.5)

                Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 36)

                Button {
                    isPresented = false
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.rightSidebarVisible = true
                        model.rightBotTab = .projects
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg2)
                            .frame(width: 18)
                        Text("关联项目")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                        Spacer()
                        Text(wsConfig.linked_projects.isEmpty ? "未关联" : "已关联 \(wsConfig.linked_projects.count) 个")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg3)
                        Text("右侧栏管理")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    // MARK: Bot 互联

    private var linkedBotsSection: some View {
        let peers = otherBots
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Bot 互联")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                if !wsConfig.linked_bots.isEmpty {
                    Text("已连 \(wsConfig.linked_bots.count)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                if peers.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg4)
                        Text("当前主机暂无其他可互联的 Bot")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                } else {
                    ForEach(peers) { peer in
                        let enabled = wsConfig.linked_bots.contains(peer.id)
                        HStack(spacing: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                BotAvatar(client: session.client, profile: peer.profile, size: 22)
                                    .opacity(peer.online ? 1 : 0.45)
                                Circle()
                                    .fill(peer.online ? Theme.statusOnline : Theme.fg4)
                                    .frame(width: 6.5, height: 6.5)
                                    .overlay(Circle().strokeBorder(Theme.s2, lineWidth: 1.2))
                            }

                            Text(peer.profile.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)

                            Text(peer.deviceName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1)
                                .background(Theme.s3, in: Capsule())

                            Spacer(minLength: 4)

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { enabled },
                                    set: { val in
                                        var next = wsConfig
                                        next.linked_bots.removeAll { $0 == peer.id }
                                        if val { next.linked_bots.append(peer.id) }
                                        persistWorkspaceConfig(next)
                                    }
                                )
                            )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)

                        if peer.id != peers.last?.id {
                            Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 40)
                        }
                    }
                }
            }
            .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    // MARK: 底部操作栏

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                isPresented = false
                model.sheet = .cliAuth(session.server.id)
            } label: {
                Label("CLI 登录", systemImage: "terminal")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            .disabled(!session.server.isOnline)

            Spacer()

            Button {
                isPresented = false
                model.sheet = .editBot(session.ref)
            } label: {
                Label("编辑 Bot 与模型…", systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.s1)
    }

    // MARK: 数据读写

    private func refresh(forceAgy: Bool = false) async {
        let rev = editRevision
        loading = true
        defer { loading = false }
        if forceAgy || workspace.agy.status == nil {
            await workspace.agy.loadAll()
        }
        async let settingsTask: APISettings? = try? await session.loadSettings()
        async let memTask: BotMemoryView? = try? await session.loadMemory()
        await session.loadWorkspaceConfig()
        if session.isLocalDevice {
            await workspace.refreshWorkspaceConfigs()
            guard rev == editRevision else { return }
            wsConfig = workspace.workspaceConfigs[session.ref.bot] ?? session.workspaceConfig
            session.workspaceConfig = wsConfig
        } else {
            guard rev == editRevision else { return }
            wsConfig = session.workspaceConfig
        }
        let (st, mv) = await (settingsTask, memTask)
        if let st { apiSettings = st }
        if let mv {
            let fc = mv.focus?.content ?? ""
            focusText = fc
            focusOriginal = fc
        }
    }

    private func persistWorkspaceConfig(_ updated: BotWorkspaceConfig) {
        let prev = wsConfig
        editRevision &+= 1
        let rev = editRevision
        wsConfig = updated
        error = nil
        Task {
            do {
                let saved: BotWorkspaceConfig
                if session.isLocalDevice {
                    saved = try await workspace.saveWorkspaceConfig(botID: session.ref.bot, config: updated)
                    if rev == editRevision {
                        session.workspaceConfig = saved
                    }
                } else {
                    saved = try await session.saveWorkspaceConfig(updated)
                }
                if rev == editRevision {
                    wsConfig = saved
                }
            } catch {
                if rev == editRevision {
                    wsConfig = prev
                }
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - 可复用的「控制 Agent」列表组件（供 Popover 与 SettingsBotPanes 共同复用）

@MainActor
struct BotControlAgentSection: View {
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    @Binding var wsConfig: BotWorkspaceConfig
    let onSave: (BotWorkspaceConfig) -> Void
    var onOpenCLIAuth: (() -> Void)? = nil

    @State private var showingAll = false

    /// 有什么显示什么：展示宿主机已安装的 Coding CLI；
    /// 若某个 Agent 先前已启用绑定但后来卸载，仍保留以便手动关闭。
    private var availableAgents: [AgyAgentCLI] {
        let live = workspace.agy.status?.agents ?? []
        let enabledIDs = Set(wsConfig.agents.filter(\.enabled).map { $0.id.lowercased() })
        var result: [AgyAgentCLI] = []
        var seen = Set<String>()

        for agent in live where agent.installed || enabledIDs.contains(agent.id.lowercased()) {
            let key = agent.id.lowercased()
            if seen.insert(key).inserted {
                result.append(agent)
            }
        }
        for binding in wsConfig.agents where binding.enabled && !seen.contains(binding.id.lowercased()) {
            let key = binding.id.lowercased()
            seen.insert(key)
            result.append(AgyAgentCLI(
                id: binding.id,
                name: CodingAgentMeta.displayName(binding.id),
                installed: false,
                path: nil,
                version: nil,
                modes: nil,
                models: nil,
                default_mode: binding.permission ?? "auto",
                default_model: nil
            ))
        }
        return result.sorted { a, b in
            if a.installed != b.installed { return a.installed }
            return false
        }
    }

    var body: some View {
        let all = availableAgents
        let visible = showingAll ? all : Array(all.prefix(6))

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("控制 Agent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)

                if !all.isEmpty {
                    Text("点击名称设为主控")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg4)
                }

                Spacer()

                if all.count > 6 {
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { showingAll.toggle() }
                    } label: {
                        Text(showingAll ? "收起" : "全部 \(all.count)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)

            if visible.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "terminal")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg4)
                        Text(workspace.agy.loading ? "正在检测主机已安装的 Coding CLI…" : "主机暂未检测到已安装的 Coding CLI")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                    }
                    if !workspace.agy.loading, let onOpenCLIAuth, server.isOnline {
                        Button("查看官方 CLI 登录与安装…", action: onOpenCLIAuth)
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                }
                .padding(10)
                .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { agent in
                        let binding = bindingForAgent(agent)
                        let isPrimary = (wsConfig.primary_agent?.lowercased() == agent.id.lowercased()) && binding.enabled

                        HStack(spacing: 8) {
                            Button {
                                setPrimaryAgent(agent)
                            } label: {
                                HStack(spacing: 8) {
                                    AgentIcon(id: agent.id, size: 22)
                                        .opacity(agent.installed ? 1 : 0.45)

                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 5) {
                                            Text(agent.name)
                                                .font(.system(size: 12.5, weight: isPrimary ? .semibold : .regular))
                                                .foregroundStyle(binding.enabled ? Theme.fg : Theme.fg3)
                                                .lineLimit(1)

                                            if isPrimary {
                                                Text("主控")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(Theme.onAccent)
                                                    .padding(.horizontal, 5.5)
                                                    .padding(.vertical, 1)
                                                    .background(Theme.accent, in: Capsule())
                                            }

                                            if !agent.installed {
                                                Text("未安装")
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(Theme.fg4)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Theme.s3, in: Capsule())
                                            }
                                        }

                                        if let ver = agent.version, !ver.isEmpty {
                                            Text(ver)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(Theme.fg4)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("点击将 \(agent.name) 设为当前 Bot 的主控 Agent")

                            Spacer(minLength: 4)

                            if binding.enabled {
                                agentPermissionControl(
                                    agent: agent,
                                    current: binding.permission ?? agent.default_mode ?? agent.modes?.first?.id ?? "auto"
                                )
                            }

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { binding.enabled },
                                    set: { enabled in setAgentEnabled(agent, enabled: enabled) }
                                )
                            )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)

                        if agent.id != visible.last?.id {
                            Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 40)
                        }
                    }
                }
                .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }
        }
    }

    private func bindingForAgent(_ agent: AgyAgentCLI) -> BotAgentBinding {
        if let found = wsConfig.agents.first(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            return found
        }
        return BotAgentBinding(
            id: agent.id,
            enabled: false,
            permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto"
        )
    }

    private func setPrimaryAgent(_ agent: AgyAgentCLI) {
        var next = wsConfig
        next.primary_agent = agent.id
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].enabled = true
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: true,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto"
            ))
        }
        onSave(next)
    }

    private func setAgentEnabled(_ agent: AgyAgentCLI, enabled: Bool) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].enabled = enabled
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: enabled,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto"
            ))
        }
        if enabled && (next.primary_agent?.isEmpty ?? true) {
            next.primary_agent = agent.id
        } else if !enabled && next.primary_agent?.lowercased() == agent.id.lowercased() {
            next.primary_agent = next.agents.first(where: \.enabled)?.id
        }
        onSave(next)
    }

    private func setAgentPermission(_ agent: AgyAgentCLI, permission: String) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].permission = permission
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: permission))
        }
        onSave(next)
    }

    @ViewBuilder
    private func agentPermissionControl(agent: AgyAgentCLI, current: String) -> some View {
        let modes = agent.modes ?? []
        if modes.count > 1 {
            Menu {
                ForEach(modes) { mode in
                    Button {
                        setAgentPermission(agent, permission: mode.id)
                    } label: {
                        if current.lowercased() == mode.id.lowercased() {
                            Label(mode.name, systemImage: "checkmark")
                        } else {
                            Text(mode.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(Self.shortPermissionLabel(current))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Theme.canvas.opacity(0.85), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("调整 \(agent.name) 的执行权限模式")
        } else {
            Text(Self.shortPermissionLabel(current))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Theme.s3, in: Capsule())
        }
    }

    static func shortPermissionLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "accept-edits", "acceptedits": return "Edits"
        case "full-access", "bypasspermissions", "yolo": return "Full"
        case "on-request", "default": return "Ask"
        case "plan": return "Plan"
        case "auto": return "Auto"
        default: return raw
        }
    }
}
