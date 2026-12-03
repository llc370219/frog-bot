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
        enabledAgents.first?.id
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
                    Text("可用 Agent")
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
        .help("Bot 设置与可用 Agent")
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

// MARK: - Bot 右上控制面板（Bot 设置 / 可用 Agent / Bot 互联）

@MainActor
struct BotAgentControlPopover: View {
    @Environment(AppModel.self) private var model
    let session: BotSession
    @Binding var isPresented: Bool

    @State private var wsConfig: BotWorkspaceConfig = .default
    @State private var apiSettings: APISettings?
    @State private var savingBrain = false
    @State private var loading = false
    @State private var error: String?
    @State private var editRevision = 0
    @State private var showingBrainModelPicker = false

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

                    // 0. Bot 设置
                    chatBrainSection

                    // 1. 可用 Agent（仅展示已安装 CLI + Coding 样式模型与思考强度选择）
                    BotControlAgentSection(
                        server: session.server,
                        workspace: workspace,
                        wsConfig: $wsConfig,
                        onSave: persistWorkspaceConfig
                    )

                    // 2. Bot 互联
                    linkedBotsSection
                }
                .padding(14)
            }
            .frame(maxHeight: 500)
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
                Text("Bot 设置与可用 Agent")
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

    // MARK: Bot 设置

    private struct APIModelChoice: Identifiable {
        let channelID: String
        let channelName: String
        let model: String
        var id: String { "\(channelID)|\(model)" }
    }

    private var apiModelChoices: [APIModelChoice] {
        guard let st = apiSettings else { return [] }
        var list: [APIModelChoice] = []
        for ch in st.channels where ch.enabled {
            for m in ch.visibleModels {
                list.append(APIModelChoice(channelID: ch.id, channelName: ch.name, model: m))
            }
        }
        return list
    }

    private var installedBrainCLIs: [AgyAgentCLI] {
        let supported = Set(["agy", "claude"])
        return (workspace.agy.status?.agents ?? []).filter {
            $0.installed && supported.contains($0.id.lowercased())
        }
    }

    private var chatBrainSection: some View {
        let isCLI = apiSettings?.isCLIBrain ?? (session.info?.chat_engine == "cli")
        let cliID = apiSettings?.brainCLIID ?? (session.info?.chat_cli ?? "agy")
        let cliModel: String = {
            let raw = (apiSettings?.chat_cli_model ?? session.info?.chat_cli_model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.lowercased() == "default" ? "" : raw
        }()
        let cliEffort: String = {
            let raw = (apiSettings?.chat_cli_effort ?? session.info?.chat_cli_effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return raw == "default" ? "" : raw
        }()
        let installedCLIs = installedBrainCLIs
        let activeCLI = installedCLIs.first(where: { $0.id.lowercased() == cliID.lowercased() }) ?? installedCLIs.first
        let summary = CodingAgentMeta.modelSummary(
            agentID: activeCLI?.id ?? cliID,
            models: activeCLI?.models ?? [],
            modelID: cliModel,
            effortRaw: cliEffort
        )
        let apiChoices = apiModelChoices
        let currentChannel = apiSettings?.chatChannelID ?? ""
        let currentModel: String = {
            let fromSettings = apiSettings?.chatModel ?? ""
            if !fromSettings.isEmpty { return fromSettings }
            return session.info?.chat_model ?? ""
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Bot 设置")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                if savingBrain {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 8) {
                Picker("", selection: Binding(
                    get: { isCLI ? "cli" : "api" },
                    set: { mode in
                        let targetCLI = installedCLIs.first?.id ?? cliID
                        switchChatEngine(
                            mode: mode,
                            cli: mode == "cli"
                                ? (installedCLIs.contains(where: { $0.id.lowercased() == cliID.lowercased() }) ? cliID : targetCLI)
                                : cliID
                        )
                    }
                )) {
                    Text("API").tag("api")
                    Text("CLI").tag("cli")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(savingBrain)

                if isCLI {
                    if installedCLIs.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "terminal")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg4)
                            Text("主机未检测到可用 CLI")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg3)
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    } else {
                        HStack(spacing: 6) {
                            ForEach(installedCLIs) { item in
                                let active = cliID.lowercased() == item.id.lowercased()
                                Button {
                                    switchChatEngine(mode: "cli", cli: item.id, model: "", effort: "")
                                } label: {
                                    HStack(spacing: 5) {
                                        AgentIcon(id: item.id, size: 13)
                                        Text(item.name)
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
                            .help("重置会话")
                            .disabled(savingBrain)
                        }

                        Button {
                            showingBrainModelPicker = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "cpu")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                                MacModelSummaryPill(modelName: summary.modelName, effort: summary.effort)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(savingBrain)
                        .popover(isPresented: $showingBrainModelPicker, arrowEdge: .trailing) {
                            let targetCLI = activeCLI?.id ?? cliID
                            MacCodingModelPickerPopover(
                                agentID: targetCLI,
                                agentName: activeCLI?.name ?? CodingAgentMeta.displayName(targetCLI),
                                models: activeCLI?.models ?? [],
                                currentModelID: cliModel,
                                currentEffort: CodingEffortLevel.from(cliEffort),
                                allowDefault: true
                            ) { modelID, effort in
                                switchChatEngine(
                                    mode: "cli",
                                    cli: targetCLI,
                                    model: modelID ?? "",
                                    effort: effort?.rawValue ?? ""
                                )
                            }
                        }
                    }
                } else if apiChoices.isEmpty {
                    HStack(spacing: 6) {
                        Text(currentModel.isEmpty ? "未配置 API 渠道模型" : currentModel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("配置…") {
                            isPresented = false
                            model.sheet = .editBot(session.ref)
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                    .padding(.vertical, 2)
                } else {
                    Menu {
                        if let st = apiSettings {
                            ForEach(st.channels.filter(\.enabled)) { ch in
                                Section(ch.name) {
                                    ForEach(ch.visibleModels, id: \.self) { m in
                                        let active = (ch.id == currentChannel && m == currentModel)
                                            || (currentChannel.isEmpty && m == currentModel)
                                        Button {
                                            pickAPIModel(channel: ch.id, model: m)
                                        } label: {
                                            if active {
                                                Label(m, systemImage: "checkmark")
                                            } else {
                                                Text(m)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("编辑 Bot 和任务模型…") {
                            isPresented = false
                            model.sheet = .editBot(session.ref)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                            Text(currentModel.isEmpty ? "选择 API 模型" : currentModel)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .disabled(savingBrain)
                }
            }
            .padding(10)
            .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func pickAPIModel(channel: String, model: String) {
        savingBrain = true
        error = nil
        Task {
            do {
                try await session.setChatModel(channel: channel, model: model)
                apiSettings = try await session.loadSettings()
            } catch {
                self.error = error.localizedDescription
            }
            savingBrain = false
        }
    }

    private func switchChatEngine(mode: String, cli: String, model: String? = nil, effort: String? = nil) {
        savingBrain = true
        error = nil
        Task {
            do {
                let s = try await session.loadSettings()
                let saved: APISettings
                if mode == "cli" {
                    saved = try await session.setCLIBrain(
                        cli: cli,
                        model: model ?? (s.chat_cli_model ?? ""),
                        effort: effort ?? (s.chat_cli_effort ?? ""),
                        fallbackAPI: s.chat_cli_fallback_api ?? false
                    )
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

    // MARK: 数据读写

    private func refresh(forceAgy: Bool = false) async {
        let rev = editRevision
        loading = true
        defer { loading = false }
        if forceAgy || workspace.agy.status == nil {
            await workspace.agy.loadAll()
        } else {
            await workspace.agy.refreshStatus()
        }
        async let settingsTask: APISettings? = try? await session.loadSettings()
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
        if let st = await settingsTask {
            apiSettings = st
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

// MARK: - 可复用的「可用 Agent」列表组件

@MainActor
struct BotControlAgentSection: View {
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    @Binding var wsConfig: BotWorkspaceConfig
    let onSave: (BotWorkspaceConfig) -> Void

    @State private var showingAll = false
    @State private var activeModelPickerAgentID: String?

    /// 仅展示宿主机已安装的 Coding CLI Agent
    private var availableAgents: [AgyAgentCLI] {
        let live = workspace.agy.status?.agents ?? []
        var result: [AgyAgentCLI] = []
        var seen = Set<String>()
        for agent in live where agent.installed {
            let key = agent.id.lowercased()
            if seen.insert(key).inserted {
                result.append(agent)
            }
        }
        return result
    }

    var body: some View {
        let all = availableAgents
        let visible = showingAll ? all : Array(all.prefix(6))

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("可用 Agent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.fg3)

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
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg4)
                    Text(workspace.agy.loading ? "正在检测主机已安装的 Agent CLI…" : "主机暂未检测到已安装的 Agent CLI")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                }
                .padding(10)
                .background(Theme.s2.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { agent in
                        let binding = bindingForAgent(agent)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                AgentIcon(id: agent.id, size: 22)

                                Text(agent.name)
                                    .font(.system(size: 12.5, weight: binding.enabled ? .semibold : .regular))
                                    .foregroundStyle(binding.enabled ? Theme.fg : Theme.fg3)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                MonochromeSwitch(
                                    isOn: Binding(
                                        get: { binding.enabled },
                                        set: { enabled in setAgentEnabled(agent, enabled: enabled) }
                                    )
                                )
                            }

                            if binding.enabled {
                                let summary = CodingAgentMeta.modelSummary(
                                    agentID: agent.id,
                                    models: agent.models ?? [],
                                    modelID: binding.model ?? "",
                                    effortRaw: binding.effort ?? ""
                                )
                                HStack(spacing: 6) {
                                    agentPermissionControl(
                                        agent: agent,
                                        current: binding.permission ?? agent.default_mode ?? agent.modes?.first?.id ?? "auto"
                                    )

                                    Button {
                                        activeModelPickerAgentID = agent.id
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "cpu")
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundStyle(Theme.fg3)
                                            MacModelSummaryPill(modelName: summary.modelName, effort: summary.effort)
                                            Spacer(minLength: 4)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 8.5, weight: .semibold))
                                                .foregroundStyle(Theme.fg4)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4.5)
                                        .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .popover(
                                        isPresented: Binding(
                                            get: { activeModelPickerAgentID == agent.id },
                                            set: { open in if !open && activeModelPickerAgentID == agent.id { activeModelPickerAgentID = nil } }
                                        ),
                                        arrowEdge: .trailing
                                    ) {
                                        MacCodingModelPickerPopover(
                                            agentID: agent.id,
                                            agentName: agent.name,
                                            models: agent.models ?? [],
                                            currentModelID: binding.model ?? "",
                                            currentEffort: CodingEffortLevel.from(binding.effort ?? ""),
                                            allowDefault: true
                                        ) { modelID, effort in
                                            setAgentModelAndEffort(agent, model: modelID ?? "", effort: effort?.rawValue ?? "")
                                        }
                                    }
                                }
                                .padding(.leading, 30)
                            }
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
            permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto",
            model: nil,
            effort: nil
        )
    }

    private func setAgentEnabled(_ agent: AgyAgentCLI, enabled: Bool) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].enabled = enabled
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: enabled,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto",
                model: nil,
                effort: nil
            ))
        }
        onSave(next)
    }

    private func setAgentPermission(_ agent: AgyAgentCLI, permission: String) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].permission = permission
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: permission, model: nil, effort: nil))
        }
        onSave(next)
    }

    private func setAgentModelAndEffort(_ agent: AgyAgentCLI, model: String, effort: String) {
        var next = wsConfig
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelVal = (cleanModel.isEmpty || cleanModel.lowercased() == "default") ? nil : cleanModel
        let cleanEffort = effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effortVal = (cleanEffort.isEmpty || cleanEffort == "default") ? nil : cleanEffort
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].model = modelVal
            next.agents[idx].effort = effortVal
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: true,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto",
                model: modelVal,
                effort: effortVal
            ))
        }
        onSave(next)
    }

    @ViewBuilder
    private func agentPermissionControl(agent: AgyAgentCLI, current: String) -> some View {
        let modes = agent.modes ?? []
        if modes.count > 1 {
            Menu {
                ForEach(modes) { mode in
                    let label = CodingAgentMeta.stripParenthetical(mode.name)
                    Button {
                        setAgentPermission(agent, permission: mode.id)
                    } label: {
                        if current.lowercased() == mode.id.lowercased() {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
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
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        } else {
            Text(Self.shortPermissionLabel(current))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Theme.s3, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .fixedSize()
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

// MARK: - Coding 样式模型与思考强度摘要胶囊

@MainActor
struct MacModelSummaryPill: View {
    let modelName: String
    let effort: CodingEffortLevel?

    var body: some View {
        HStack(spacing: 5) {
            Text(modelName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let effort {
                Text(effort.label)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(CodingAgentMeta.effortAccentColor(for: effort))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(CodingAgentMeta.effortAccentColor(for: effort).opacity(0.14), in: Capsule())
            }
        }
    }
}

// MARK: - Coding 样式模型与 Effort 推理强度选择弹出面板（对齐 iOS CodingModelPickerSheet）

@MainActor
struct MacCodingModelPickerPopover: View {
    @Environment(\.dismiss) private var dismiss

    let agentID: String
    let agentName: String
    let families: [CodingModelFamily]
    let onApply: (_ modelID: String?, _ effort: CodingEffortLevel?) -> Void

    @State private var searchText = ""
    @State private var selectedFamilyID: String
    @State private var selectedEffort: CodingEffortLevel

    init(
        agentID: String,
        agentName: String,
        models: [AgyModelOption],
        currentModelID: String,
        currentEffort: CodingEffortLevel,
        allowDefault: Bool = true,
        onApply: @escaping (_ modelID: String?, _ effort: CodingEffortLevel?) -> Void
    ) {
        self.agentID = agentID
        self.agentName = agentName
        var grouped = CodingAgentMeta.groupModels(models, agentID: agentID)
        if allowDefault {
            grouped.removeAll { $0.id.isEmpty || $0.id.lowercased() == "default" }
            grouped.insert(
                CodingModelFamily(
                    id: "",
                    name: "默认模型",
                    effortModelIDs: [:],
                    directModelID: "",
                    supportedEfforts: CodingAgentMeta.defaultEfforts(for: agentID, modelID: "")
                ),
                at: 0
            )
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
    }

    private var selectedFamily: CodingModelFamily? {
        families.first(where: { $0.id == selectedFamilyID })
    }

    private var activeEfforts: [CodingEffortLevel] {
        if let fam = selectedFamily { return fam.supportedEfforts }
        return CodingAgentMeta.defaultEfforts(for: agentID, modelID: selectedFamilyID)
    }

    private var resolvedModelID: String {
        selectedFamily?.resolvedModelID(for: selectedEffort) ?? selectedFamilyID
    }

    private var filteredFamilies: [CodingModelFamily] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return families }
        return families.filter {
            $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                AgentIcon(id: agentID, size: 18)
                Text("\(agentName) 模型设置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.s1)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            VStack(alignment: .leading, spacing: 10) {
                if families.count > 6 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg3)
                        TextField("搜索模型…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(filteredFamilies.enumerated()), id: \.element.id) { idx, fam in
                            let isSelected = fam.id == selectedFamilyID
                            Button {
                                withAnimation(.snappy(duration: 0.16)) {
                                    selectedFamilyID = fam.id
                                    if !fam.supportedEfforts.isEmpty && !fam.supportedEfforts.contains(selectedEffort) {
                                        selectedEffort = fam.supportedEfforts.contains(.high)
                                            ? .high
                                            : (fam.supportedEfforts.contains(.medium) ? .medium : fam.supportedEfforts[0])
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(fam.name)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? Theme.fg : Theme.fg2)
                                        .lineLimit(1)
                                    if isSelected {
                                        Text("当前")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(Theme.fg3)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1)
                                            .background(Theme.s3, in: Capsule())
                                    }
                                    Spacer(minLength: 4)
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Theme.fg)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7.5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < filteredFamilies.count - 1 {
                                Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 10)
                            }
                        }
                    }
                    .background(Theme.s2.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                }
                .frame(maxHeight: 210)

                if !activeEfforts.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("Effort")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                            Spacer()
                            Text(selectedEffort.label)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(CodingAgentMeta.effortAccentColor(for: selectedEffort))
                        }

                        effortTrack(options: activeEfforts)

                        Text(selectedEffort.description)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.fg3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(Theme.s2.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                }
            }
            .padding(12)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            HStack {
                Button("取消") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                Spacer()
                Button("应用") {
                    let targetModel = resolvedModelID.isEmpty ? nil : resolvedModelID
                    let targetEffort: CodingEffortLevel? = activeEfforts.isEmpty ? nil : selectedEffort
                    onApply(targetModel, targetEffort)
                    dismiss()
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.s1)
        }
        .frame(width: 316)
        .background(Theme.canvas)
    }

    private func effortTrack(options: [CodingEffortLevel]) -> some View {
        let activeIdx = options.firstIndex(of: selectedEffort) ?? 0
        let frac: CGFloat = options.count > 1 ? CGFloat(activeIdx) / CGFloat(options.count - 1) : 1
        let itemWidth: CGFloat = 46
        let sideInset: CGFloat = itemWidth / 2

        return VStack(spacing: 5) {
            GeometryReader { geo in
                let usable = max(1, geo.size.width - sideInset * 2)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.line2)
                        .frame(height: 3)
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
                        .frame(width: max(0, usable * frac), height: 3)
                        .padding(.leading, sideInset)

                    HStack(spacing: 0) {
                        ForEach(Array(options.enumerated()), id: \.element.id) { idx, level in
                            let reached = idx <= activeIdx
                            let isCurrent = idx == activeIdx
                            ZStack {
                                if isCurrent {
                                    Circle()
                                        .strokeBorder(CodingAgentMeta.effortAccentColor(for: level), lineWidth: 1.8)
                                        .frame(width: 18, height: 18)
                                }
                                Circle()
                                    .fill(reached ? CodingAgentMeta.effortAccentColor(for: level) : Theme.fg4.opacity(0.45))
                                    .frame(width: isCurrent ? 10 : 8, height: isCurrent ? 10 : 8)
                            }
                            .frame(width: itemWidth, height: 24)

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
                                withAnimation(.snappy(duration: 0.14)) {
                                    selectedEffort = target
                                }
                            }
                        }
                )
            }
            .frame(height: 24)

            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element.id) { idx, level in
                    let isCurrent = idx == activeIdx
                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            selectedEffort = level
                        }
                    } label: {
                        Text(level.label)
                            .font(.system(size: 11, weight: isCurrent ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(isCurrent ? CodingAgentMeta.effortAccentColor(for: level) : Theme.fg3)
                            .frame(width: itemWidth)
                            .lineLimit(1)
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
