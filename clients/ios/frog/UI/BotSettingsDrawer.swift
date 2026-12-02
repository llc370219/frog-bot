import SwiftUI

/// 右侧边栏样式的 Bot 设置面板：全部直连真实后端接口
/// 顺序：① 自动化日程 ② 模型设置 ③ 控制 Agent（官方 Logo + 独立权限）④ 关联项目 ⑤ Bot 互联
struct BotSettingsDrawer: View {
    let session: BotSession
    let workspace: HostWorkspaceStore
    @Binding var isPresented: Bool
    var isPinned: Bool = false
    var onTogglePin: (() -> Void)? = nil
    var onOpenAdvancedSettings: (() -> Void)? = nil
    var onOpenTasks: (() -> Void)? = nil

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
    @State private var showingParallelAgentsSheet = false
    @State private var savingFocus = false
    @State private var switchingModel = false
    @State private var drawerError: String?

    /// 有什么显示什么：只展示宿主机实际已安装的 CLI Agent；
    /// 若某个 Agent 先前已开启绑定但后来卸载，仍保留以便关闭。
    private var availableAgents: [AgyAgentCLI] {
        let live = workspace.agy.status?.agents ?? []
        let enabledIDs = Set(wsConfig.agents.filter(\.enabled).map(\.id))
        var result: [AgyAgentCLI] = []
        var seen = Set<String>()
        for agent in live where agent.installed || enabledIDs.contains(agent.id) {
            if seen.insert(agent.id).inserted {
                result.append(agent)
            }
        }
        // 兼容历史绑定但 status 暂未返回的场景
        for binding in wsConfig.agents where binding.enabled && !seen.contains(binding.id) {
            seen.insert(binding.id)
            result.append(AgyAgentCLI(
                id: binding.id,
                name: CodingAgentMeta.displayName(binding.id),
                installed: false,
                modes: nil,
                default_mode: binding.permission ?? "auto"
            ))
        }
        return result.sorted { a, b in
            if a.installed != b.installed { return a.installed }
            return false
        }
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
                            projectsSection
                            linkedBotsSection
                            footerActions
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
        .sheet(isPresented: $showingParallelAgentsSheet) {
            IOSParallelAgentsSheet(session: session)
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
        let needAgyLoad = workspace.agy.status == nil || workspace.agy.projects.isEmpty
        let hasPendingCfg = session.isLocalDevice && workspace.hasPendingWorkspaceConfig(for: session.ref.bot)
        async let schedTask: [Schedule]? = try? await session.schedules()
        async let setTask: APISettings? = try? await session.loadSettings()
        async let memTask: BotMemoryView? = try? await session.loadMemory()
        if !hasPendingCfg {
            await session.loadWorkspaceConfig()
        }
        if needAgyLoad {
            await workspace.agy.loadAll()
        }
        let (s, st, mv) = await (schedTask, setTask, memTask)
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

    // MARK: - 2. 模型设置（无模型标签、无冗余解释）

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
        let currentChannel = apiSettings?.chatChannelID ?? ""
        let currentModel = session.info?.chat_model ?? apiSettings?.chatModel ?? ""

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("聊天大脑与模型") {
                if switchingModel {
                    ProgressView().controlSize(.mini)
                }
            }

            VStack(spacing: 0) {
                Picker("工作模式", selection: Binding(
                    get: { isCLIBrain ? "cli" : "api" },
                    set: { mode in
                        if mode == "cli" {
                            pickCLIBrain(cli: brainCLI)
                        } else if let first = choices.first {
                            pickModel(channelID: first.channelID, model: first.model)
                        } else {
                            switchToAPIModeEmpty()
                        }
                    }
                )) {
                    Text("API 模型").tag("api")
                    Text("CLI 大脑（免 Key）").tag("cli")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().overlay(Theme.line).padding(.leading, 12)

                if isCLIBrain {
                    ForEach([("agy", "Antigravity (agy)"), ("claude", "Claude Code (claude)")], id: \.0) { cliID, label in
                        let active = brainCLI == cliID
                        Button {
                            pickCLIBrain(cli: cliID)
                        } label: {
                            HStack(spacing: 10) {
                                AgentIcon(id: cliID, size: 22)
                                Text(label)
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

                    Button {
                        resetBrainNow()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                            Text("重置大脑会话并刷新记忆快照")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(Theme.line).padding(.leading, 12)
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
                    Divider().overlay(Theme.line).padding(.leading, 12)
                } else {
                    ForEach(choices) { item in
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

                        Divider().overlay(Theme.line).padding(.leading, 12)
                    }
                }

                HStack {
                    Text("深度思考")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Theme.fg)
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
                .padding(.horizontal, 12)
                .padding(.vertical, 9.5)
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func pickCLIBrain(cli: String) {
        Haptics.tap()
        switchingModel = true
        drawerError = nil
        Task {
            do {
                let saved = try await session.setCLIBrain(
                    cli: cli,
                    model: apiSettings?.chat_cli_model ?? "",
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

    // MARK: - 2.5 方向便利贴 FOCUS.md & 记忆快照

    private var focusSection: some View {
        let preview = (botMemory?.focus?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let used = botMemory?.focus?.usage?.used_chars ?? preview.count

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("方向与记忆 (FOCUS)") {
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
                    Image(systemName: "safari")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preview.isEmpty ? "尚未填写 FOCUS.md 方向便利贴" : preview)
                            .font(.system(size: 13.5))
                            .foregroundStyle(preview.isEmpty ? Theme.fg3 : Theme.fg)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                        Text("只记大方向与可变假设，不破坏 Prompt Cache，点击编辑或查看记忆")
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
        let count = focusDraft.trimmingCharacters(in: .whitespacesAndNewlines).count
        return NavigationStack {
            Form {
                Section {
                    TextEditor(text: $focusDraft)
                        .font(.system(size: 14, design: .monospaced))
                        .frame(minHeight: 130)
                } header: {
                    HStack {
                        Text("FOCUS.md · 方向便利贴")
                        Spacer()
                        Text("\(count) / 600 字")
                            .foregroundStyle(count > 600 ? Theme.danger : Theme.fg3)
                    }
                } footer: {
                    Text("只放当前主线与待验证假设，不写细任务；方向随时可变，下一轮对话立即生效。")
                }

                if !focusDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        Button("清空 FOCUS.md", role: .destructive) {
                            saveFocusFromSheet(clear: true)
                        }
                        .disabled(savingFocus)
                    }
                }

                if let mv = botMemory {
                    Section("USER.md 共享画像（\(mv.user.usage.used_chars)/\(mv.user.usage.max_chars)）") {
                        let items = mv.user.entries ?? []
                        if items.isEmpty {
                            Text("暂无条目").foregroundStyle(Theme.fg3)
                        } else {
                            ForEach(items) { e in
                                Text("[#\(e.id)] \(e.content)").font(.footnote)
                            }
                        }
                    }
                    Section("MEMORY.md 核心经验（\(mv.memory.usage.used_chars)/\(mv.memory.usage.max_chars)）") {
                        let items = mv.memory.entries ?? []
                        if items.isEmpty {
                            Text("暂无条目").foregroundStyle(Theme.fg3)
                        } else {
                            ForEach(items) { e in
                                Text("[#\(e.id)] \(e.content)").font(.footnote)
                            }
                        }
                    }
                }
            }
            .navigationTitle("方向与记忆")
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

    // MARK: - 3. 控制 Agent（纤细单行 + 官方 Logo + 每个 Agent 独立执行权限）

    private var controlAgentSection: some View {
        let all = availableAgents
        let visible = showingAllAgents ? all : Array(all.prefix(5))

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("控制 Agent") {
                if all.count > 5 {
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
                    Text(workspace.agy.loading ? "正在检测主机已安装的 CLI…" : "主机暂未检测到已安装的 Coding CLI")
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
                        let isPrimary = (wsConfig.primary_agent == agent.id)
                        HStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                setPrimaryAgent(agent)
                            } label: {
                                HStack(spacing: 9) {
                                    AgentIcon(id: agent.id, size: 24)
                                        .opacity(agent.installed ? 1 : 0.45)

                                    Text(agent.name)
                                        .font(.system(size: 14, weight: isPrimary ? .semibold : .regular))
                                        .foregroundStyle(binding.enabled ? Theme.fg : Theme.fg3)
                                        .lineLimit(1)

                                    if isPrimary {
                                        Text("主控")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Theme.onAccent)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.accent, in: Capsule())
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 4)

                            if binding.enabled {
                                agentPermissionControl(agent: agent, current: binding.permission ?? agent.default_mode ?? "auto")
                            }

                            MonochromeSwitch(
                                isOn: Binding(
                                    get: { binding.enabled },
                                    set: { enabled in setAgentEnabled(agent, enabled: enabled) }
                                )
                            )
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
        if let found = wsConfig.agents.first(where: { $0.id == agent.id }) {
            return found
        }
        return BotAgentBinding(id: agent.id, enabled: false, permission: agent.default_mode ?? agent.modes?.first?.id ?? "auto")
    }

    private func setPrimaryAgent(_ agent: AgyAgentCLI) {
        var next = wsConfig
        next.primary_agent = agent.id
        if let idx = next.agents.firstIndex(where: { $0.id == agent.id }) {
            next.agents[idx].enabled = true
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: agent.default_mode ?? "auto"))
        }
        persistWorkspaceConfig(next)
    }

    private func setAgentEnabled(_ agent: AgyAgentCLI, enabled: Bool) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id == agent.id }) {
            next.agents[idx].enabled = enabled
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: enabled, permission: agent.default_mode ?? "auto"))
        }
        if !enabled && next.primary_agent == agent.id {
            next.primary_agent = next.agents.first(where: \.enabled)?.id
        }
        persistWorkspaceConfig(next)
    }

    private func setAgentPermission(_ agent: AgyAgentCLI, permission: String) {
        var next = wsConfig
        if let idx = next.agents.firstIndex(where: { $0.id == agent.id }) {
            next.agents[idx].permission = permission
        } else {
            next.agents.append(BotAgentBinding(id: agent.id, enabled: true, permission: permission))
        }
        persistWorkspaceConfig(next)
    }

    @ViewBuilder
    private func agentPermissionControl(agent: AgyAgentCLI, current: String) -> some View {
        let modes = agent.modes ?? []
        if modes.count > 1 {
            Menu {
                ForEach(modes) { mode in
                    Button {
                        Haptics.tap()
                        setAgentPermission(agent, permission: mode.id)
                    } label: {
                        if current == mode.id {
                            Label(mode.name, systemImage: "checkmark")
                        } else {
                            Text(mode.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(shortPermissionLabel(current))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Theme.homeCanvas.opacity(0.7), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 0.5))
            }
        } else {
            Text(shortPermissionLabel(current))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Theme.s3, in: Capsule())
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

    // MARK: - 4. 关联项目

    private var projectsSection: some View {
        let projects = workspace.agy.projects

        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("关联项目")

            VStack(spacing: 0) {
                if projects.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.fg4)
                        Text("暂无可关联项目")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                } else {
                    ForEach(projects) { proj in
                        let link = wsConfig.linked_projects.first(where: { $0.project_id == proj.id })
                        let isLinked = link != nil
                        HStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                toggleProjectLink(proj.id, currentlyLinked: isLinked)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: isLinked ? "folder.fill" : "folder")
                                        .font(.system(size: 14))
                                        .foregroundStyle(isLinked ? Theme.fg : Theme.fg4)
                                        .frame(width: 24, height: 24)
                                        .background(Theme.s3, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        HStack(spacing: 6) {
                                            Text(proj.name)
                                                .font(.system(size: 14, weight: isLinked ? .semibold : .regular))
                                                .foregroundStyle(isLinked ? Theme.fg : Theme.fg3)
                                                .lineLimit(1)
                                            if let branch = proj.branch, !branch.isEmpty {
                                                Text(branch)
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .foregroundStyle(Theme.fg3)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Theme.s3, in: Capsule())
                                            }
                                        }
                                        Text(proj.path)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(Theme.fg4)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 6)

                            if let link {
                                Button {
                                    Haptics.tap()
                                    toggleProjectWritable(proj.id, writable: !link.writable)
                                } label: {
                                    Text(link.writable ? "读写" : "只读")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(link.writable ? Theme.fg : Theme.fg3)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Theme.homeCanvas.opacity(0.65), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    Haptics.tap()
                                    toggleProjectLink(proj.id, currentlyLinked: false)
                                } label: {
                                    Text("关联")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Theme.fg3)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Theme.s3, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)

                        if proj.id != projects.last?.id {
                            Divider().overlay(Theme.line).padding(.leading, 46)
                        }
                    }
                }
            }
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
    }

    private func toggleProjectLink(_ projectID: String, currentlyLinked: Bool) {
        var next = wsConfig
        if currentlyLinked {
            next.linked_projects.removeAll { $0.project_id == projectID }
        } else {
            next.linked_projects.append(BotProjectLink(project_id: projectID, writable: true))
        }
        persistWorkspaceConfig(next)
    }

    private func toggleProjectWritable(_ projectID: String, writable: Bool) {
        var next = wsConfig
        if let idx = next.linked_projects.firstIndex(where: { $0.project_id == projectID }) {
            next.linked_projects[idx].writable = writable
            persistWorkspaceConfig(next)
        }
    }

    // MARK: - 5. Bot 互联（保留设备标签）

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

    // MARK: - 底部快捷操作

    private var footerActions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if let onTogglePin {
                    Button {
                        Haptics.tap()
                        onTogglePin()
                    } label: {
                        Label(isPinned ? "取消置顶" : "置顶对话", systemImage: isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10.5)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(GlassPressStyle())
                }

                if let onOpenAdvancedSettings {
                    Button {
                        Haptics.tap()
                        close()
                        onOpenAdvancedSettings()
                    } label: {
                        Label("Bot 设置", systemImage: "slider.horizontal.3")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10.5)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(GlassPressStyle())
                }
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    showingParallelAgentsSheet = true
                } label: {
                    Label("多 Agent 并行池", systemImage: "arrow.triangle.branch")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10.5)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                }
                .buttonStyle(GlassPressStyle())
            }

            if let onOpenTasks {
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        close()
                        onOpenTasks()
                    } label: {
                        Label("后台任务", systemImage: "checklist")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10.5)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(GlassPressStyle())

                    if session.working || session.busy {
                        Button {
                            Haptics.tap()
                            Task { try? await session.stopAll() }
                            close()
                        } label: {
                            Label("停止全部", systemImage: "stop.circle")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.danger)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10.5)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
            }
        }
    }

    // MARK: - 快速新建自动化日程弹窗

    private var quickAddScheduleSheet: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("标题（如：每日工作摘要）", text: $newScheduleTitle)
                    TextField("执行内容（给 Bot 的指令）", text: $newSchedulePrompt, axis: .vertical)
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

// MARK: - iOS 多 Agent 并行池与 Worktree 分支管理弹窗

private struct IOSParallelAgentsSheet: View {
    let session: BotSession
    @Environment(\.dismiss) private var dismiss

    @State private var tasks: [V2CLITask] = []
    @State private var loading = true
    @State private var activeDiff: V2CLIDiffReport?
    @State private var statusText: String?

    var body: some View {
        NavigationStack {
            List {
                if let statusText, !statusText.isEmpty {
                    Section {
                        Text(statusText).font(.footnote).foregroundStyle(Theme.fg2)
                    }
                }
                if loading && tasks.isEmpty {
                    HStack { ProgressView(); Text("正在加载多 Agent 并行任务…").foregroundStyle(Theme.fg3) }
                } else if tasks.isEmpty {
                    ContentUnavailableView("暂无多 Agent 并行任务", systemImage: "arrow.triangle.branch", description: Text("Bot 派发给 Claude / Codex / AGY / Grok 的 Worktree 任务会显示在这里"))
                } else {
                    ForEach(tasks) { t in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("\(t.cli) · \(t.mode)")
                                    .font(.subheadline.weight(.semibold))
                                if let role = t.role, !role.isEmpty {
                                    Text(role)
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Theme.accent.opacity(0.14), in: Capsule())
                                        .foregroundStyle(Theme.accent)
                                }
                                Spacer()
                                Text(t.status)
                                    .font(.caption)
                                    .foregroundStyle(Theme.fg3)
                            }
                            if let branch = t.branch, !branch.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.branch").font(.caption2)
                                    Text(branch).font(.caption.monospaced()).lineLimit(1)
                                    if t.merged == true {
                                        Text("已合并").font(.caption2.weight(.medium)).foregroundStyle(Theme.ok)
                                    }
                                }
                                .foregroundStyle(Theme.fg3)
                            }
                            if let brief = t.prompt_brief, !brief.isEmpty {
                                Text(brief).font(.caption).foregroundStyle(Theme.fg2).lineLimit(2)
                            }
                            if let summary = t.summary, !summary.isEmpty {
                                Text(summary).font(.caption2.monospaced()).foregroundStyle(Theme.fg3).lineLimit(3)
                            }
                            HStack(spacing: 10) {
                                if let branch = t.branch, !branch.isEmpty {
                                    Button("查看 Diff") {
                                        Task {
                                            do {
                                                activeDiff = try await session.loadCLIDiff(taskID: t.id)
                                            } catch {
                                                statusText = error.localizedDescription
                                            }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    if t.merged != true {
                                        Button("合并分支") {
                                            Task {
                                                do {
                                                    let res = try await session.mergeCLITask(taskID: t.id, cleanup: true)
                                                    statusText = res.summary
                                                    await reload()
                                                    Haptics.success()
                                                } catch {
                                                    statusText = error.localizedDescription
                                                    Haptics.error()
                                                }
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                    if t.cleaned_up != true {
                                        Button("清理") {
                                            Task {
                                                do {
                                                    try await session.cleanupCLIWorktree(taskID: t.id)
                                                    statusText = "已清理 Worktree"
                                                    await reload()
                                                } catch {
                                                    statusText = error.localizedDescription
                                                }
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                                if t.status == "running" || t.status == "queued" {
                                    Button("叫停", role: .destructive) {
                                        Task {
                                            try? await session.cancelCLITask(taskID: t.id)
                                            await reload()
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("多 Agent 并行池")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { await reload() }
            .sheet(item: Binding(
                get: { activeDiff.map { DiffSheetBox(report: $0) } },
                set: { if $0 == nil { activeDiff = nil } }
            )) { box in
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(box.report.base_branch) → \(box.report.branch)")
                                .font(.footnote.monospaced().weight(.semibold))
                            if let stat = box.report.stat, !stat.isEmpty {
                                Text(stat).font(.caption.monospaced()).foregroundStyle(Theme.fg3)
                            }
                            Text(box.report.patch ?? "无差异")
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .navigationTitle("分支代码差异")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { activeDiff = nil }
                        }
                    }
                }
            }
        }
        .tint(Theme.accent)
    }

    private struct DiffSheetBox: Identifiable {
        let report: V2CLIDiffReport
        var id: String { report.task_id + ":" + report.branch }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            tasks = try await session.loadCLITasks()
        } catch {
            statusText = error.localizedDescription
        }
    }
}
