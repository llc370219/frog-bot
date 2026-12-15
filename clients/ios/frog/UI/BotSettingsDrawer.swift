import SwiftUI

/// 右侧边栏样式的 Bot 设置面板：全部直连真实后端接口
/// 顺序：① 自动化日程 ② Bot 设置 ③ 目标与规划 ④ 可用 Agent ⑤ Bot 互联
struct BotSettingsDrawer: View {
    let session: BotSession
    let workspace: HostWorkspaceStore
    @Binding var isPresented: Bool
    var isPinned: Bool = false
    var onTogglePin: (() -> Void)? = nil
    var onOpenAdvancedSettings: (() -> Void)? = nil
    var onOpenTasks: (() -> Void)? = nil

    private enum ModelPickerTarget: Identifiable {
        case brain(cliID: String)
        case agent(AgyAgentCLI)

        var id: String {
            switch self {
            case .brain(let cliID): return "brain:\(cliID)"
            case .agent(let ag): return "agent:\(ag.id)"
            }
        }
    }

    @State private var dragOffset: CGFloat = 0
    @State private var showingAllAgents = false
    @State private var showingAddSchedule = false
    @State private var newScheduleTitle = ""
    @State private var newSchedulePrompt = ""
    @State private var newScheduleKind = "daily"
    @State private var newScheduleTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    @State private var schedules: [Schedule] = []
    @State private var apiSettings: APISettings?
    @State private var wsConfig: BotWorkspaceConfig = .default
    @State private var botMemory: BotMemoryView?
    @State private var focusDraft = ""
    @State private var showingFocusSheet = false
    @State private var showSavedMemories = false
    @State private var savingFocus = false
    @State private var switchingModel = false
    @State private var modelPickerTarget: ModelPickerTarget?
    @State private var drawerError: String?

    /// 仅展示宿主机实际已安装的 CLI Agent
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

    private var installedBrainCLIs: [AgyAgentCLI] {
        let supported = Set(["claude", "codex", "agy", "grok", "pi"])
        return availableAgents.filter { supported.contains($0.id.lowercased()) }
    }

    private func brainAgentMeta(_ id: String) -> AgyAgentCLI? {
        availableAgents.first { $0.id.lowercased() == id.lowercased() }
    }

    private struct PeerBotOption: Identifiable {
        let id: String // device|bot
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
                            if let drawerError {
                                Text(drawerError)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.danger)
                                    .padding(.horizontal, 4)
                            }
                            schedulesSection
                            modelSection
                            focusSection
                            controlAgentSection
                            linkedBotsSection
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 34)
                    }
                }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
                .background(Theme.homeCanvas.ignoresSafeArea(edges: .bottom))
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 26,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 26,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous
                    )
                    .strokeBorder(Theme.line, lineWidth: 0.75)
                )
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(isPresented ? 0.28 : 0), radius: 24, x: -6, y: 0)
                .offset(x: panelOffset)
                .allowsHitTesting(isPresented)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in
                            if v.translation.width > 0 { dragOffset = v.translation.width }
                        }
                        .onEnded { v in
                            if v.translation.width > drawerWidth * 0.26 || v.predictedEndTranslation.width > drawerWidth * 0.42 {
                                close()
                            } else {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                    dragOffset = 0
                                }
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
                drawerError = nil
                // Local-First：侧边栏展开瞬间直接呈现本地缓存的日程与配置，随后后台静默校准
                if !session.cachedSchedules.isEmpty {
                    schedules = session.cachedSchedules
                }
                if session.isLocalDevice, let cachedCfg = workspace.workspaceConfigs[session.ref.bot] {
                    wsConfig = cachedCfg
                } else {
                    wsConfig = session.workspaceConfig
                }
                Task { await refreshData() }
            }
        }
        .onChange(of: session.scheduleRevision) {
            if isPresented { Task { await loadSchedulesOnly() } }
        }
        .sheet(isPresented: $showingAddSchedule) {
            quickAddScheduleSheet
        }
        .sheet(isPresented: $showingFocusSheet) {
            focusMemorySheet
        }
        .sheet(item: $modelPickerTarget) { target in
            modelPickerSheet(for: target)
        }
    }

    @ViewBuilder
    private func modelPickerSheet(for target: ModelPickerTarget) -> some View {
        switch target {
        case .brain(let cliID):
            let meta = brainAgentMeta(cliID)
            let curModel = (apiSettings?.chat_cli_model ?? session.info?.chat_cli_model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let curEffort = (apiSettings?.chat_cli_effort ?? session.info?.chat_cli_effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            CodingModelPickerSheet(
                agentID: cliID,
                agentName: meta?.name ?? CodingAgentMeta.displayName(cliID),
                models: meta?.models ?? [],
                currentModelID: curModel,
                currentEffort: CodingEffortLevel.from(curEffort),
                allowFastMode: false,
                allowDefault: true
            ) { modelID, effort, _ in
                pickCLIBrain(cli: cliID, model: modelID ?? "", effort: effort?.rawValue ?? "")
            }
        case .agent(let agent):
            let binding = bindingForAgent(agent)
            CodingModelPickerSheet(
                agentID: agent.id,
                agentName: agent.name,
                models: agent.models ?? [],
                currentModelID: binding.model ?? "",
                currentEffort: CodingEffortLevel.from(binding.effort ?? ""),
                allowFastMode: false,
                allowDefault: true
            ) { modelID, effort, _ in
                setAgentModelAndEffort(agent, model: modelID ?? "", effort: effort?.rawValue ?? "")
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

    private func refreshData() async {
        let hasPendingCfg = session.isLocalDevice && workspace.hasPendingWorkspaceConfig(for: session.ref.bot)
        async let schedTask: [Schedule]? = try? await session.schedules()
        async let setTask: APISettings? = try? await session.loadSettings()
        async let memTask: BotMemoryView? = try? await session.loadMemory()
        async let statusTask: Void = workspace.agy.refreshStatus()
        if !hasPendingCfg {
            await session.loadWorkspaceConfig()
        }
        let (s, st, mv, _) = await (schedTask, setTask, memTask, statusTask)
        if let s { schedules = s }
        if let st { apiSettings = st }
        if let mv {
            botMemory = mv
            focusDraft = mv.focus?.content ?? ""
        }
        if hasPendingCfg, let pendingCfg = workspace.workspaceConfigs[session.ref.bot] {
            wsConfig = pendingCfg
        } else {
            wsConfig = session.workspaceConfig
        }
    }

    private func loadSchedulesOnly() async {
        if let s = try? await session.schedules() {
            schedules = s
        }
    }

    private func persistWorkspaceConfig(_ updated: BotWorkspaceConfig) {
        wsConfig = updated
        drawerError = nil
        Task {
            do {
                let saved: BotWorkspaceConfig
                if session.isLocalDevice {
                    saved = try await workspace.saveWorkspaceConfig(botID: session.ref.bot, config: updated)
                    session.workspaceConfig = saved
                    session.persistSnapshot()
                } else {
                    saved = try await session.saveWorkspaceConfig(updated)
                }
                wsConfig = saved
            } catch {
                drawerError = error.localizedDescription
            }
        }
    }

    // MARK: - 顶部概览

    private var drawerHeader: some View {
        HStack(spacing: 12) {
            BotAvatar(client: session.client, profile: session.profile, size: 38)

            Text(session.profile.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)

            Spacer()

            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.fg2)
                    .frame(width: 34, height: 34)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("关闭侧边栏")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.line).frame(height: 0.5)
        }
    }

    // MARK: - 1. 自动化日程

    private var schedulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("自动化日程") {
                Button {
                    Haptics.tap()
                    newScheduleTitle = ""
                    newSchedulePrompt = ""
                    newScheduleKind = "daily"
                    showingAddSchedule = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                        .frame(width: 24, height: 24)
                        .background(Theme.s2, in: Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                if schedules.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.fg4)
                        Text("暂无自动化日程")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                } else {
                    ForEach(schedules) { item in
                        HStack(spacing: 10) {
                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(item.enabled ? Theme.fg : Theme.fg4)
                                .frame(width: 22)

                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(item.title)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(item.enabled ? Theme.fg : Theme.fg3)
                                    .lineLimit(1)
                                Text(Self.scheduleBrief(item))
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.fg4)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 8)

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { item.enabled },
                                    set: { newValue in toggleSchedule(item, enabled: newValue) }
                                )
                            )
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9.5)

                        if item.id != schedules.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 44)
                        }
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func toggleSchedule(_ item: Schedule, enabled: Bool) {
        if let idx = schedules.firstIndex(where: { $0.id == item.id }) {
            schedules[idx].enabled = enabled
        }
        Task {
            do {
                try await session.schedule(item.id, enabled ? "resume" : "pause")
                await loadSchedulesOnly()
                await workspace.refreshSchedules()
            } catch {
                drawerError = error.localizedDescription
                await loadSchedulesOnly()
            }
        }
    }

    static func scheduleBrief(_ s: Schedule) -> String {
        let hh = String(format: "%02d:%02d", s.hour ?? 9, s.minute ?? 0)
        switch s.kind {
        case "daily":
            return "每天 \(hh)"
        case "weekly":
            let map = ["日", "一", "二", "三", "四", "五", "六"]
            let days = (s.weekdays ?? []).compactMap { (0..<7).contains($0) ? "周" + map[$0] : nil }
            if days.isEmpty { return "每周 \(hh)" }
            return "每" + days.joined(separator: "、") + " \(hh)"
        case "once":
            if let at = s.at_local, !at.isEmpty {
                return "单次 " + String(at.prefix(16))
            }
            return "单次 \(hh)"
        default:
            return hh
        }
    }

    // MARK: - 2. Bot 设置

    private struct ModelChoice: Identifiable {
        let channelID: String
        let channelName: String
        let model: String
        var id: String { "\(channelID)|\(model)" }
    }

    private var modelChoices: [ModelChoice] {
        guard let st = apiSettings else { return [] }
        let enabled = st.channels.filter(\.enabled)
        var list: [ModelChoice] = []
        for ch in enabled {
            for m in ch.visibleModels {
                list.append(ModelChoice(channelID: ch.id, channelName: ch.name, model: m))
            }
        }
        return list
    }

    private var modelSection: some View {
        let choices = modelChoices
        let isCLIBrain = apiSettings?.isCLIBrain ?? (session.info?.chat_engine == "cli")
        let brainCLI = apiSettings?.brainCLIID ?? (session.info?.chat_cli ?? "agy")
        let brainModel: String = {
            let raw = (apiSettings?.chat_cli_model ?? session.info?.chat_cli_model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.lowercased() == "default" ? "" : raw
        }()
        let brainEffort: String = {
            let raw = (apiSettings?.chat_cli_effort ?? session.info?.chat_cli_effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return raw == "default" ? "" : raw
        }()
        let installedCLIs = installedBrainCLIs
        let activeCLI = installedCLIs.first(where: { $0.id.lowercased() == brainCLI.lowercased() }) ?? installedCLIs.first
        let summary = CodingAgentMeta.modelSummary(
            agentID: activeCLI?.id ?? brainCLI,
            models: activeCLI?.models ?? [],
            modelID: brainModel,
            effortRaw: brainEffort
        )
        let currentChannel = apiSettings?.chatChannelID ?? ""
        let currentModel = session.info?.chat_model ?? apiSettings?.chatModel ?? ""

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Bot 设置") {
                if switchingModel {
                    ProgressView().controlSize(.mini)
                }
            }

            VStack(spacing: 0) {
                Picker("工作模式", selection: Binding(
                    get: { isCLIBrain ? "cli" : "api" },
                    set: { mode in
                        if mode == "cli" {
                            let targetCLI = installedCLIs.contains(where: { $0.id.lowercased() == brainCLI.lowercased() })
                                ? brainCLI
                                : (installedCLIs.first?.id ?? brainCLI)
                            pickCLIBrain(cli: targetCLI)
                        } else if let first = choices.first {
                            pickModel(channelID: first.channelID, model: first.model)
                        } else {
                            switchToAPIModeEmpty()
                        }
                    }
                )) {
                    Text("API").tag("api")
                    Text("CLI").tag("cli")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().overlay(Theme.line).padding(.leading, 12)

                if isCLIBrain {
                    if installedCLIs.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "terminal")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.fg4)
                            Text("主机未检测到可用 CLI")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.fg3)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                    } else {
                        ForEach(installedCLIs) { item in
                            let active = brainCLI.lowercased() == item.id.lowercased()
                            Button {
                                pickCLIBrain(cli: item.id, model: "", effort: "")
                            } label: {
                                HStack(spacing: 10) {
                                    AgentIcon(id: item.id, size: 22)
                                    Text(item.name)
                                        .font(.system(size: 14.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? Theme.fg : Theme.fg2)
                                        .lineLimit(1)
                                    Spacer()
                                    if active {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(Theme.fg)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Divider().overlay(Theme.line).padding(.leading, 12)
                        }

                        // 模型与思考强度（复用 Coding 模式选择面板）
                        Button {
                            Haptics.tap()
                            modelPickerTarget = .brain(cliID: activeCLI?.id ?? brainCLI)
                        } label: {
                            HStack(spacing: 8) {
                                Text("模型与思考强度")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.fg2)
                                Spacer(minLength: 6)
                                modelSummaryPill(modelName: summary.modelName, effort: summary.effort)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider().overlay(Theme.line).padding(.leading, 12)

                        Button {
                            resetBrainNow()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                                Text("重置会话")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.fg2)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else if choices.isEmpty {
                    HStack(spacing: 8) {
                        Text(currentModel.isEmpty ? "未配置 API 渠道模型" : currentModel)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                        Spacer()
                        if let onOpenAdvancedSettings {
                            Button("配置") {
                                close()
                                onOpenAdvancedSettings()
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10.5)
                } else {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { idx, item in
                        let active = (item.channelID == currentChannel && item.model == currentModel)
                            || (currentChannel.isEmpty && item.model == currentModel)
                        Button {
                            pickModel(channelID: item.channelID, model: item.model)
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.model)
                                    .font(.system(size: 14.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? Theme.fg : Theme.fg2)
                                    .lineLimit(1)

                                Spacer()

                                if active {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Theme.fg)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < choices.count - 1 {
                            Divider().overlay(Theme.line).padding(.leading, 12)
                        }
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func modelSummaryPill(modelName: String, effort: CodingEffortLevel?) -> some View {
        HStack(spacing: 5) {
            Text(modelName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
            if let effort {
                Text(effort.label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(CodingAgentMeta.effortAccentColor(for: effort))
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(CodingAgentMeta.effortAccentColor(for: effort).opacity(0.14), in: Capsule())
            }
        }
    }

    private func pickCLIBrain(cli: String, model: String? = nil, effort: String? = nil) {
        Haptics.tap()
        switchingModel = true
        drawerError = nil
        Task {
            do {
                let saved = try await session.setCLIBrain(
                    cli: cli,
                    model: model ?? (apiSettings?.chat_cli_model ?? ""),
                    effort: effort ?? (apiSettings?.chat_cli_effort ?? ""),
                    fallbackAPI: apiSettings?.chat_cli_fallback_api ?? false
                )
                apiSettings = saved
                Haptics.success()
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
            switchingModel = false
        }
    }

    private func switchToAPIModeEmpty() {
        Haptics.tap()
        switchingModel = true
        drawerError = nil
        Task {
            do {
                let s = try await session.loadSettings()
                let saved = try await session.saveRoutes(
                    chatChannel: s.default_provider_id ?? "",
                    chatModel: s.model ?? "",
                    agentChannel: s.agent_provider_id ?? "",
                    agentModel: s.agent_model ?? "",
                    chatEngine: "api"
                )
                apiSettings = saved
                Haptics.success()
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
            switchingModel = false
        }
    }

    private func resetBrainNow() {
        Haptics.tap()
        switchingModel = true
        drawerError = nil
        Task {
            do {
                try await session.resetBrain()
                Haptics.success()
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
            switchingModel = false
        }
    }

    // MARK: - 2.5 目标与规划清单

    private var focusSection: some View {
        let preview = (botMemory?.focus?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let used = botMemory?.focus?.usage?.used_chars ?? preview.count

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("目标与规划") {
                Text("\(used)/600")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
            }

            Button {
                Haptics.tap()
                focusDraft = botMemory?.focus?.content ?? ""
                showingFocusSheet = true
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checklist")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preview.isEmpty ? "暂无目标与规划" : preview)
                            .font(.system(size: 13.5))
                            .foregroundStyle(preview.isEmpty ? Theme.fg3 : Theme.fg)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        Text("Bot 会自动整理目标与规划清单，你随时可以编辑")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private var focusMemorySheet: some View {
        let trimmed = focusDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = trimmed.count
        let userItems = botMemory?.user.entries ?? []
        let memItems = botMemory?.memory.entries ?? []
        let totalMemories = userItems.count + memItems.count

        return NavigationStack {
            Form {
                Section {
                    ZStack(alignment: .topLeading) {
                        if focusDraft.isEmpty {
                            Text("记录本 Bot 当前的长期目标与规划清单。\n\n例如：\n目标：本周完成版本上线\n规划：\n1. 完成登录模块联调\n2. 补充单元测试并发布")
                                .font(.system(size: 14.5))
                                .foregroundStyle(Theme.fg4)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $focusDraft)
                            .font(.system(size: 15))
                            .frame(minHeight: 180)
                    }
                } header: {
                    HStack {
                        Text("目标与规划清单")
                        Spacer()
                        Text("\(count) / 600 字")
                            .foregroundStyle(count > 600 ? Theme.danger : Theme.fg3)
                    }
                } footer: {
                    Text("Bot 会根据对话进展维护这份目标与规划，你也可以随时直接补充或修改。")
                }

                if !trimmed.isEmpty {
                    Section {
                        Button("清空目标与规划", role: .destructive) {
                            saveFocusFromSheet(clear: true)
                        }
                        .disabled(savingFocus)
                    }
                }

                if totalMemories > 0 {
                    Section {
                        DisclosureGroup("Bot 已记住的内容 · \(totalMemories)", isExpanded: $showSavedMemories) {
                            if !userItems.isEmpty {
                                Text("关于你的偏好")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.fg3)
                                ForEach(userItems) { e in
                                    Text("• \(e.content)").font(.footnote)
                                }
                            }
                            if !memItems.isEmpty {
                                Text("本 Bot 记住的经验")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.fg3)
                                ForEach(memItems) { e in
                                    Text("• \(e.content)").font(.footnote)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("目标与规划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showingFocusSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(savingFocus ? "保存中…" : "保存") {
                        saveFocusFromSheet(clear: false)
                    }
                    .disabled(savingFocus || count > 600)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(Theme.accent)
    }

    private func saveFocusFromSheet(clear: Bool) {
        savingFocus = true
        let content = clear ? "" : focusDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let res = try await session.saveFocus(content, action: clear ? "clear" : "set")
                focusDraft = res.content
                if let mv = try? await session.loadMemory() {
                    botMemory = mv
                }
                Haptics.success()
                showingFocusSheet = false
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
            savingFocus = false
        }
    }

    private func pickModel(channelID: String, model: String) {
        Haptics.tap()
        switchingModel = true
        drawerError = nil
        Task {
            do {
                try await session.setChatModel(channel: channelID, model: model)
                apiSettings = try? await session.loadSettings()
                Haptics.success()
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
            switchingModel = false
        }
    }

    // MARK: - 3. 可用 Agent（仅展示宿主机已安装 CLI + Coding 样式模型与思考强度选择）

    private var controlAgentSection: some View {
        let all = availableAgents
        let visible = showingAllAgents ? all : Array(all.prefix(6))

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("可用 Agent") {
                if all.count > 6 {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) { showingAllAgents.toggle() }
                    } label: {
                        Text(showingAllAgents ? "收起" : "全部 \(all.count)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                    }
                    .buttonStyle(.plain)
                }
            }

            if visible.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "terminal")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.fg4)
                    Text(workspace.agy.loading ? "正在检测主机已安装的 CLI…" : "主机暂未检测到已安装的 Agent CLI")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            } else {
                VStack(spacing: 0) {
                    ForEach(visible) { agent in
                        let binding = bindingForAgent(agent)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                AgentIcon(id: agent.id, size: 24)

                                Text(agent.name)
                                    .font(.system(size: 14, weight: binding.enabled ? .semibold : .regular))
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

                                HStack(spacing: 7) {
                                    agentPermissionControl(agent: agent, current: binding.permission ?? agent.default_mode ?? "auto")

                                    Button {
                                        Haptics.tap()
                                        modelPickerTarget = .agent(agent)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "cpu")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Theme.fg3)
                                            modelSummaryPill(modelName: summary.modelName, effort: summary.effort)
                                            Spacer(minLength: 4)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(Theme.fg4)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(Theme.homeCanvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.leading, 34)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8.5)

                        if agent.id != visible.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 45)
                        }
                    }
                }
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }
        }
    }

    private func bindingForAgent(_ agent: AgyAgentCLI) -> BotAgentBinding {
        if let found = wsConfig.agents.first(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            return found
        }
        return BotAgentBinding(id: agent.id, enabled: false, permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto", model: nil, effort: nil)
    }

    private func setAgentEnabled(_ agent: AgyAgentCLI, enabled: Bool) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].enabled = enabled
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: enabled, permission: agent.default_mode ?? "auto", model: nil, effort: nil))
        }
        persistWorkspaceConfig(next)
    }

    private func setAgentPermission(_ agent: AgyAgentCLI, permission: String) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id.lowercased() == agent.id.lowercased() }) {
            next.agents[idx].permission = permission
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: permission, model: nil, effort: nil))
        }
        persistWorkspaceConfig(next)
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
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: agent.default_mode ?? "auto", model: modelVal, effort: effortVal))
        }
        persistWorkspaceConfig(next)
    }

    @ViewBuilder
    private func agentPermissionControl(agent: AgyAgentCLI, current: String) -> some View {
        let modes = agent.modes ?? []
        if modes.count > 1 {
            Menu {
                ForEach(modes) { mode in
                    let label = CodingAgentMeta.stripParenthetical(mode.name)
                    Button {
                        Haptics.tap()
                        setAgentPermission(agent, permission: mode.id)
                    } label: {
                        if current == mode.id {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(shortPermissionLabel(current))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.homeCanvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5))
            }
            .fixedSize()
        } else {
            Text(shortPermissionLabel(current))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Theme.s3, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .fixedSize()
        }
    }

    private func shortPermissionLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "accept-edits", "acceptedits": return "Edits"
        case "full-access", "bypasspermissions", "yolo": return "Full"
        case "on-request", "default": return "Ask"
        case "plan": return "Plan"
        case "auto": return "Auto"
        default: return raw
        }
    }

    // MARK: - 4. Bot 互联

    private var linkedBotsSection: some View {
        let peers = otherBots

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Bot 互联")

            VStack(spacing: 0) {
                if peers.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.fg4)
                        Text("当前主机暂无其他 Bot")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                } else {
                    ForEach(peers) { peer in
                        let enabled = wsConfig.linked_bots.contains(peer.id)
                        HStack(spacing: 10) {
                            ZStack(alignment: .bottomTrailing) {
                                BotAvatar(client: session.client, profile: peer.profile, size: 30)
                                    .opacity(peer.online ? 1 : 0.45)

                                Circle()
                                    .fill(peer.online ? Theme.statusOnline : Theme.fg4)
                                    .frame(width: 8, height: 8)
                                    .overlay(Circle().strokeBorder(Theme.s2, lineWidth: 1.5))
                            }

                            HStack(spacing: 6) {
                                Text(peer.profile.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.fg)
                                    .lineLimit(1)
                                Text(peer.deviceName)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Theme.s3, in: Capsule())
                            }

                            Spacer(minLength: 6)

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { enabled },
                                    set: { val in togglePeerBot(peer.id, enabled: val) }
                                )
                            )
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)

                        if peer.id != peers.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 52)
                        }
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func togglePeerBot(_ id: String, enabled: Bool) {
        var next = wsConfig
        next.linked_bots.removeAll { $0 == id }
        if enabled { next.linked_bots.append(id) }
        persistWorkspaceConfig(next)
    }

    // MARK: - 快速新建自动化日程弹窗

    private var quickAddScheduleSheet: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("标题", text: $newScheduleTitle)
                    TextField("执行内容", text: $newSchedulePrompt, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("触发节奏") {
                    Picker("重复", selection: $newScheduleKind) {
                        Text("每天").tag("daily")
                        Text("工作日").tag("weekdays")
                        Text("单次").tag("once")
                    }
                    DatePicker("时间", selection: $newScheduleTime, displayedComponents: newScheduleKind == "once" ? [.date, .hourAndMinute] : [.hourAndMinute])
                }
            }
            .navigationTitle("新建自动化日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showingAddSchedule = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { saveQuickSchedule() }
                        .disabled(newScheduleTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
        .tint(Theme.accent)
    }

    private func saveQuickSchedule() {
        let title = newScheduleTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = newSchedulePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: newScheduleTime)
        let hour = comps.hour ?? 9
        let minute = comps.minute ?? 0

        let kind: String
        var weekdays: [Int]? = nil
        var atLocal: String? = nil
        if newScheduleKind == "weekdays" {
            kind = "weekly"
            weekdays = [1, 2, 3, 4, 5]
        } else if newScheduleKind == "once" {
            kind = "once"
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm"
            atLocal = f.string(from: newScheduleTime)
        } else {
            kind = "daily"
        }

        let payload = ScheduleDraftPayload(
            title: title,
            prompt: prompt.isEmpty ? title : prompt,
            kind: kind,
            timezone: TimeZone.current.identifier,
            at_local: atLocal,
            hour: hour,
            minute: minute,
            weekdays: weekdays,
            enabled: true
        )
        showingAddSchedule = false
        Task {
            do {
                _ = try await session.createSchedule(payload)
                await loadSchedulesOnly()
                await workspace.refreshSchedules()
                Haptics.success()
            } catch {
                drawerError = error.localizedDescription
                Haptics.error()
            }
        }
    }

    // MARK: - 分组标题辅助

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.fg3)
            .padding(.horizontal, 4)
    }

    private func sectionTitle<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.fg3)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 4)
    }
}
