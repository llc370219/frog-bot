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
        .help("聊天大脑、目标规划与可用 Agent 配置")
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

                    // 0. 聊天大脑模式 & 目标与规划
                    chatBrainAndFocusSection

                    // 1. 可用 Agent（开关 / 权限 / 模型 / 思考力度）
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
                Text("大脑、目标与可用 Agent")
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

    // MARK: 聊天大脑工作模式 & 目标与规划

    private var installedBrainCLIs: [AgyAgentCLI] {
        let supported = Set(["agy", "claude"])
        return (workspace.agy.status?.agents ?? []).filter {
            $0.installed && supported.contains($0.id.lowercased())
        }
    }

    private func brainAgentMeta(_ id: String) -> AgyAgentCLI? {
        workspace.agy.status?.agents?.first { $0.id.lowercased() == id.lowercased() }
    }

    private func brainModelOptions(for cliID: String, current: String) -> [AgyModelOption] {
        var list: [AgyModelOption] = [AgyModelOption(id: "", name: "默认模型")]
        var seen = Set<String>([""])
        for m in brainAgentMeta(cliID)?.models ?? [] {
            let cid = m.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if cid.isEmpty || cid.lowercased() == "default" { continue }
            if seen.insert(cid).inserted {
                list.append(AgyModelOption(id: cid, name: m.name.isEmpty ? cid : m.name))
            }
        }
        let cur = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cur.isEmpty && cur.lowercased() != "default" && !seen.contains(cur) {
            list.append(AgyModelOption(id: cur, name: cur))
        }
        return list
    }

    private func brainEffortOptions(for cliID: String, current: String) -> [String] {
        let defaults = ["low", "medium", "high", "xhigh", "max"]
        var list = brainAgentMeta(cliID)?.efforts ?? defaults
        if list.isEmpty { list = defaults }
        let cur = current.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cur.isEmpty && cur != "default" && !list.contains(cur) {
            list.append(cur)
        }
        return [""] + list
    }

    private var chatBrainAndFocusSection: some View {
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
        let brainChoices: [(id: String, name: String)] = {
            var res: [(id: String, name: String)] = installedBrainCLIs.map { (id: $0.id, name: $0.name) }
            if !res.contains(where: { $0.id.lowercased() == cliID }) {
                res.append((id: cliID, name: CodingAgentMeta.displayName(cliID)))
            }
            return res
        }()
        let modelOpts = brainModelOptions(for: cliID, current: cliModel)
        let effortOpts = brainEffortOptions(for: cliID, current: cliEffort)
        let focusCount = focusText.trimmingCharacters(in: .whitespacesAndNewlines).count
        let focusDirty = focusText.trimmingCharacters(in: .whitespacesAndNewlines) != focusOriginal.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("聊天大脑")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    if savingBrain {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(isCLI ? "CLI · \(CodingAgentMeta.displayName(cliID))" : "API 模式")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isCLI ? Theme.accent : Theme.fg4)
                    }
                }
                .padding(.horizontal, 2)

                VStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { isCLI ? "cli" : "api" },
                        set: { mode in
                            let targetCLI = installedBrainCLIs.first?.id ?? cliID
                            switchChatEngine(mode: mode, cli: mode == "cli" ? (installedBrainCLIs.contains(where: { $0.id == cliID }) ? cliID : targetCLI) : cliID)
                        }
                    )) {
                        Text("API 模型").tag("api")
                        Text("CLI 大脑（免 Key）").tag("cli")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(savingBrain)

                    if isCLI {
                        HStack(spacing: 6) {
                            ForEach(brainChoices, id: \.id) { item in
                                let active = cliID == item.id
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
                            .help("重置大脑会话")
                            .disabled(savingBrain)
                        }

                        HStack(spacing: 6) {
                            Menu {
                                ForEach(modelOpts) { opt in
                                    Button {
                                        switchChatEngine(mode: "cli", cli: cliID, model: opt.id, effort: cliEffort)
                                    } label: {
                                        if cliModel == opt.id {
                                            Label(opt.name, systemImage: "checkmark")
                                        } else {
                                            Text(opt.name)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("模型:")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.fg4)
                                    Text(modelOpts.first(where: { $0.id == cliModel })?.name ?? (cliModel.isEmpty ? "默认模型" : cliModel))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Theme.fg2)
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .disabled(savingBrain)

                            Menu {
                                ForEach(effortOpts, id: \.self) { eff in
                                    Button {
                                        switchChatEngine(mode: "cli", cli: cliID, model: cliModel, effort: eff)
                                    } label: {
                                        if cliEffort == eff {
                                            Label(BotControlAgentSection.effortDisplayLabel(eff), systemImage: "checkmark")
                                        } else {
                                            Text(BotControlAgentSection.effortDisplayLabel(eff))
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(BotControlAgentSection.shortEffortLabel(cliEffort))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Theme.fg2)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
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
                    Text("目标与规划")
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
                        Text("Bot 会维护这里的目标与规划清单，你随时可改")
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

// MARK: - 可复用的「可用 Agent」列表组件

@MainActor
struct BotControlAgentSection: View {
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    @Binding var wsConfig: BotWorkspaceConfig
    let onSave: (BotWorkspaceConfig) -> Void
    var onOpenCLIAuth: (() -> Void)? = nil

    @State private var showingAll = false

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

                if !all.isEmpty {
                    Text("开启后 Bot 可按需调用")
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
                        Text(workspace.agy.loading ? "正在检测主机已安装的 Agent CLI…" : "主机暂未检测到已安装的 Agent CLI")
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

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                AgentIcon(id: agent.id, size: 22)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(agent.name)
                                        .font(.system(size: 12.5, weight: binding.enabled ? .semibold : .regular))
                                        .foregroundStyle(binding.enabled ? Theme.fg : Theme.fg3)
                                        .lineLimit(1)

                                    if let ver = agent.version, !ver.isEmpty {
                                        Text(ver)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Theme.fg4)
                                            .lineLimit(1)
                                    }
                                }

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

                            if binding.enabled {
                                HStack(spacing: 6) {
                                    agentModelControl(agent: agent, current: binding.model ?? "")
                                    if !(agent.efforts ?? []).isEmpty {
                                        agentEffortControl(agent: agent, current: binding.effort ?? "")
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

    private func setAgentModel(_ agent: AgyAgentCLI, model: String) {
        var next = wsConfig
        let clean = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let val = (clean.isEmpty || clean.lowercased() == "default") ? nil : clean
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].model = val
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: true,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto",
                model: val,
                effort: nil
            ))
        }
        onSave(next)
    }

    private func setAgentEffort(_ agent: AgyAgentCLI, effort: String) {
        var next = wsConfig
        let clean = effort.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let val = (clean.isEmpty || clean == "default") ? nil : clean
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].effort = val
        } else {
            next.agents.append(BotAgentBinding(
                id: agent.id,
                enabled: true,
                permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto",
                model: nil,
                effort: val
            ))
        }
        onSave(next)
    }

    private func modelOptions(for agent: AgyAgentCLI, current: String) -> [AgyModelOption] {
        var list: [AgyModelOption] = [AgyModelOption(id: "", name: "默认模型")]
        var seen = Set<String>([""])
        for m in agent.models ?? [] {
            let cid = m.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if cid.isEmpty || cid.lowercased() == "default" { continue }
            if seen.insert(cid).inserted {
                list.append(AgyModelOption(id: cid, name: m.name.isEmpty ? cid : m.name))
            }
        }
        let cur = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cur.isEmpty && cur.lowercased() != "default" && !seen.contains(cur) {
            list.append(AgyModelOption(id: cur, name: cur))
        }
        return list
    }

    @ViewBuilder
    private func agentModelControl(agent: AgyAgentCLI, current: String) -> some View {
        let cur = current.lowercased() == "default" ? "" : current
        let opts = modelOptions(for: agent, current: cur)
        let label = opts.first(where: { $0.id == cur })?.name ?? (cur.isEmpty ? "默认模型" : cur)
        Menu {
            ForEach(opts) { opt in
                Button {
                    setAgentModel(agent, model: opt.id)
                } label: {
                    if cur == opt.id {
                        Label(opt.name, systemImage: "checkmark")
                    } else {
                        Text(opt.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("选择 \(agent.name) 默认模型")
    }

    @ViewBuilder
    private func agentEffortControl(agent: AgyAgentCLI, current: String) -> some View {
        let cur = current.lowercased() == "default" ? "" : current.lowercased()
        let efforts = [""] + (agent.efforts ?? [])
        Menu {
            ForEach(efforts, id: \.self) { eff in
                Button {
                    setAgentEffort(agent, effort: eff)
                } label: {
                    if cur == eff {
                        Label(Self.effortDisplayLabel(eff), systemImage: "checkmark")
                    } else {
                        Text(Self.effortDisplayLabel(eff))
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(Self.shortEffortLabel(cur))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.canvas.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("选择 \(agent.name) 思考力度")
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

    static func effortDisplayLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "", "default": return "默认力度"
        case "low": return "低 (low)"
        case "medium": return "中 (medium)"
        case "high": return "高 (high)"
        case "xhigh": return "超高 (xhigh)"
        case "max": return "最大 (max)"
        default: return raw
        }
    }

    static func shortEffortLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "", "default": return "默认力度"
        case "low": return "Low"
        case "medium": return "Med"
        case "high": return "High"
        case "xhigh": return "XHigh"
        case "max": return "Max"
        default: return raw
        }
    }
}
