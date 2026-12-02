import AppKit
import SwiftUI

// MARK: - API 渠道（属于某个 Bot）

@MainActor
struct ChannelsPane: View {
    let session: BotSession

    @State private var draft: APISettings?
    @State private var saved: APISettings?
    @State private var editing: String?
    @State private var busy = false
    @State private var message: (String, Bool)?

    private var dirty: Bool { draft != nil && draft != saved }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let draft {
                if let id = editing, draft.channel(id) != nil {
                    ChannelEditor(session: session, settings: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }),
                                  channelID: id, onDone: { editing = nil }, onRemove: { remove(id) })
                } else {
                    overview(draft)
                }
                footer
            } else if let message, message.1 {
                Caption(text: message.0, tone: Theme.danger).padding(.top, 20)
            } else {
                ProgressView().controlSize(.small).padding(.top, 30)
            }
        }
        .task { await load() }
    }

    private func overview(_ s: APISettings) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                PaneTitle(title: "API 渠道", desc: "「\(session.deviceName)」上所有 Bot 共用这些渠道，密钥加密保存在那台设备上。下面的聊天模型和任务模型只对「\(session.profile.name)」生效。")
                Spacer(minLength: 12)
                Button("添加渠道") { add() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
            }
            if s.env_override == true {
                Caption(text: "当前模型由启动时的环境变量（BASE_URL / API_KEY / CHAT_MODEL）指定，优先于这里的设置；这里保存的内容要等去掉环境变量、重启后才生效。", tone: Theme.warn)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(s.channels.count) 个渠道").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.fg3)
                Text("保存后，下一轮对话和任务生效").font(.system(size: 11)).foregroundStyle(Theme.fg4)
            }
            .padding(.top, 18)
            .padding(.bottom, 10)
            if s.channels.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "powerplug").font(.system(size: 22)).foregroundStyle(Theme.fg4)
                    Text("还没有 API 渠道").font(.system(size: 13, weight: .medium))
                    Text("添加服务商或本地模型接口，也可以直接下方切换「CLI 大脑模式」免 API Key 使用。").font(.system(size: 12)).foregroundStyle(Theme.fg3)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .card(fill: Theme.groupFill, border: Theme.line)
                routes(s)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(s.channels) { ch in
                        ChannelCard(channel: ch, isDefault: ch.id == s.chatChannelID,
                                    toggle: { setEnabled(ch.id, $0) }, edit: { editing = ch.id })
                    }
                }
                routes(s)
            }
        }
    }

    @ViewBuilder
    private func routes(_ s: APISettings) -> some View {
        GroupHeader(text: "「\(session.profile.name)」的聊天大脑与模型")
        FormGroup {
            FormRow(title: "工作模式") {
                Picker("", selection: Binding(
                    get: { s.isCLIBrain ? "cli" : "api" },
                    set: { mode in
                        draft?.chat_engine = mode
                        if mode == "cli", (draft?.chat_cli ?? "").isEmpty {
                            draft?.chat_cli = "agy"
                        }
                        message = nil
                    }
                )) {
                    Text("API 模型").tag("api")
                    Text("CLI 大脑（免 Key）").tag("cli")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            if s.isCLIBrain {
                RowDivider()
                FormRow(title: "大脑 CLI") {
                    Picker("", selection: Binding(
                        get: { s.brainCLIID },
                        set: { draft?.chat_cli = $0; message = nil }
                    )) {
                        Text("Antigravity (agy)").tag("agy")
                        Text("Claude Code (claude)").tag("claude")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                RowDivider()
                FormRow(title: "CLI 模型（可选）") {
                    TextField("留空使用 CLI 默认模型", text: Binding(
                        get: { s.chat_cli_model ?? "" },
                        set: { draft?.chat_cli_model = $0; message = nil }
                    ))
                    .textFieldStyle(.plain)
                    .frame(width: 220)
                    .multilineTextAlignment(.trailing)
                }
                RowDivider()
                FormRow(title: "失败自动降级 API") {
                    Toggle("", isOn: Binding(
                        get: { s.chat_cli_fallback_api ?? false },
                        set: { draft?.chat_cli_fallback_api = $0; message = nil }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .disabled(s.channels.isEmpty)
                }
                RowDivider()
                FormRow(title: "大脑会话") {
                    Button("重置会话并刷新记忆快照") { resetBrainSession() }
                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        .disabled(busy)
                }
            } else if !s.channels.isEmpty {
                RowDivider()
                FormRow(title: "聊天模型") { RoutePicker(settings: s, chat: true, draft: $draft) }
            }
            if !s.channels.isEmpty {
                RowDivider()
                FormRow(title: "任务模型（Agent API）") { RoutePicker(settings: s, chat: false, draft: $draft) }
            }
        }
        Caption(text: s.isCLIBrain
            ? "CLI 大脑模式在独立 brain/ 目录运行，物理禁用 CLI 本地写文件与跑命令，仅通过内置 frog-mcp 管记忆、更新 FOCUS.md 并派发多 Agent 并行工作。"
            : "聊天模型负责回话和派活；任务模型给后台 Agent 用。接口由服务器访问，localhost 指的是「\(session.deviceName)」本身。")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Theme.fg4)
            Text(message?.0 ?? (dirty ? "有未保存的修改" : "配置已保存 · 密钥加密存储"))
                .font(.system(size: 12))
                .foregroundStyle(message.map { $0.1 ? Theme.danger : Theme.ok } ?? Theme.fg3)
                .lineLimit(2)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            if dirty {
                Button("还原") { draft = saved; editing = nil; message = nil }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
            }
            Button("保存设置") { save() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(busy || !dirty || !valid)
        }
        .padding(.top, 18)
    }

    private var valid: Bool {
        guard let d = draft else { return false }
        if d.isCLIBrain {
            guard d.brainCLIID == "agy" || d.brainCLIID == "claude" else { return false }
            if d.channels.isEmpty { return true }
            return d.channels.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && !$0.base_url.trimmingCharacters(in: .whitespaces).isEmpty })
        }
        if d.channels.isEmpty { return true }
        guard d.channels.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && !$0.base_url.trimmingCharacters(in: .whitespaces).isEmpty }) else { return false }
        guard let chat = d.channel(d.chatChannelID), chat.enabled, chat.visibleModels.contains(d.chatModel) else { return false }
        guard let agent = d.channel(d.agentChannelID), agent.enabled, agent.visibleModels.contains(d.agentModelID) else { return false }
        return true
    }

    private func resetBrainSession() {
        busy = true
        message = nil
        Task {
            do {
                try await session.resetBrain()
                message = ("已重置大脑会话并刷新静态记忆快照。", false)
            } catch {
                message = (error.localizedDescription, true)
            }
            busy = false
        }
    }

    private func load() async {
        do {
            var s = try await session.loadSettings()
            if s.agent_provider_id == nil { s.agent_provider_id = s.chatChannelID }
            if s.agent_model == nil { s.agent_model = s.chatModel }
            if s.default_provider_id == nil { s.default_provider_id = s.chatChannelID }
            draft = s
            saved = s
        } catch {
            message = ("读不到渠道设置：\(error.localizedDescription)", true)
        }
    }

    private func add() {
        guard var d = draft else { return }
        var n = d.channels.count + 1
        var id = "channel-\(n)"
        while d.channel(id) != nil { n += 1; id = "channel-\(n)" }
        var list = d.channels
        list.append(APIChannel(id: id, name: "新渠道", base_url: "", enabled: true, auth_required: true,
                               api_key: nil, has_api_key: false, models: [], hidden_models: []))
        d.providers = list
        if d.channels.count == 1 { d.default_provider_id = id; d.agent_provider_id = id }
        draft = d
        editing = id
        message = nil
    }

    private func setEnabled(_ id: String, _ on: Bool) {
        guard var d = draft, var list = d.providers, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].enabled = on
        d.providers = list
        draft = d
        message = nil
    }

    private func remove(_ id: String) {
        guard var d = draft else { return }
        let rest = d.channels.filter { $0.id != id }
        d.providers = rest
        let next = rest.first { $0.enabled }
        if d.default_provider_id == id { d.default_provider_id = next?.id; d.model = next?.visibleModels.first }
        if d.agent_provider_id == id { d.agent_provider_id = next?.id; d.agent_model = next?.visibleModels.first }
        draft = d
        editing = nil
        message = nil
    }

    private func save() {
        guard let d = draft else { return }
        busy = true
        message = nil
        Task {
            do {
                var s = try await session.saveSettings(d)
                if s.agent_provider_id == nil { s.agent_provider_id = s.chatChannelID }
                if s.agent_model == nil { s.agent_model = s.chatModel }
                draft = s
                saved = s
                editing = nil
                message = ("已加密保存，下一轮对话和任务使用新配置。", false)
            } catch {
                message = (error.localizedDescription, true)
            }
            busy = false
        }
    }
}

@MainActor
private struct ChannelCard: View {
    let channel: APIChannel
    let isDefault: Bool
    let toggle: (Bool) -> Void
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "powerplug").font(.system(size: 13)).foregroundStyle(Theme.fg3)
                Text(channel.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                if isDefault {
                    OutlinePill(text: "默认", tint: Theme.accent)
                } else if !channel.enabled {
                    OutlinePill(text: "已停用")
                }
            }
            Text((channel.base_url.isEmpty ? "还没填接口地址" : channel.base_url) + "\n\(channel.visibleModels.count) 个可选模型 · " + (channel.auth_required ? "API Key" : "无需密钥"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.fg3)
                .lineSpacing(2)
                .lineLimit(3)
                .padding(.top, 6)
            Spacer(minLength: 10)
            HStack {
                Toggle("", isOn: Binding(get: { channel.enabled }, set: toggle))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                Spacer()
                Button("设置", action: edit).buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .opacity(channel.enabled ? 1 : 0.6)
        .card(fill: Theme.groupFill, border: Theme.line)
    }
}

/// 「渠道 + 模型」二合一选择：按渠道分组列出可选模型
@MainActor
private struct RoutePicker: View {
    let settings: APISettings
    let chat: Bool
    @Binding var draft: APISettings?

    var body: some View {
        let channels = settings.channels.filter(\.enabled)
        Picker("", selection: Binding(
            get: { chat ? settings.chatChannelID + "\u{1F}" + settings.chatModel : settings.agentChannelID + "\u{1F}" + settings.agentModelID },
            set: { tag in
                let p = tag.components(separatedBy: "\u{1F}")
                guard p.count == 2 else { return }
                if chat { draft?.default_provider_id = p[0]; draft?.model = p[1] } else { draft?.agent_provider_id = p[0]; draft?.agent_model = p[1] }
            })) {
            if channels.allSatisfy({ $0.visibleModels.isEmpty }) {
                Text("没有可选模型").tag(chat ? settings.chatChannelID + "\u{1F}" + settings.chatModel : settings.agentChannelID + "\u{1F}" + settings.agentModelID)
            }
            ForEach(channels) { ch in
                Section(ch.name) {
                    ForEach(ch.visibleModels, id: \.self) { m in Text(m).tag(ch.id + "\u{1F}" + m) }
                }
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

// MARK: - 编辑一个渠道

@MainActor
private struct ChannelEditor: View {
    let session: BotSession
    @Binding var settings: APISettings
    let channelID: String
    let onDone: () -> Void
    let onRemove: () -> Void

    @State private var newModel = ""
    @State private var fetching = false
    @State private var testModel = ""
    @State private var testing = false
    @State private var note: (String, Bool)?
    @State private var showKey = false
    @State private var confirmRemove = false

    private var index: Int? { settings.providers?.firstIndex { $0.id == channelID } }

    private func field<T>(_ kp: WritableKeyPath<APIChannel, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { index.map { settings.providers![$0][keyPath: kp] } ?? fallback },
            set: { v in if let i = index { settings.providers![i][keyPath: kp] = v } })
    }

    private var channel: APIChannel? { index.map { settings.providers![$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneTitle(title: channel?.name ?? "渠道", desc: "OpenAI 兼容的接口（/v1）。API Key 加密保存在服务器上，这里不会显示。")
            FormGroup {
                FormRow(title: "启用") {
                    Toggle("", isOn: field(\.enabled, false)).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                RowDivider()
                FormRow(title: "名称") { TextField("", text: field(\.name, "")).textFieldStyle(.roundedBorder).frame(width: 300) }
                RowDivider()
                FormRow(title: "接口地址") {
                    TextField("", text: field(\.base_url, ""), prompt: Text("https://api.example.com/v1")).textFieldStyle(.roundedBorder).frame(width: 300)
                }
                RowDivider()
                FormRow(title: "需要 API Key") {
                    Toggle("", isOn: field(\.auth_required, true)).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                if channel?.auth_required == true {
                    RowDivider()
                    FormRow(title: "API Key") {
                        Group {
                            if showKey {
                                TextField("", text: keyBinding, prompt: Text(keyPrompt))
                            } else {
                                SecureField("", text: keyBinding, prompt: Text(keyPrompt))
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 270)
                        Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                            .buttonStyle(IconButtonStyle(size: 22))
                    }
                }
            }
            .padding(.top, 14)

            HStack {
                Text("可选模型 · 共 \(channel?.models?.count ?? 0) 个，显示 \(channel?.visibleModels.count ?? 0) 个")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.fg3)
                Spacer()
                if fetching { ProgressView().controlSize(.small) }
                Button("拉取模型") { fetch() }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    .disabled(fetching || (channel?.base_url ?? "").isEmpty)
            }
            .padding(.top, 18)
            .padding(.bottom, 6)
            FormGroup {
                ForEach(Array((channel?.models ?? []).enumerated()), id: \.element) { i, m in
                    if i > 0 { RowDivider() }
                    HStack(spacing: 8) {
                        Text(m).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Toggle("", isOn: Binding(get: { !(channel?.hidden_models ?? []).contains(m) }, set: { setVisible(m, $0) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                            .help("在模型列表里显示")
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                }
                if !(channel?.models ?? []).isEmpty { RowDivider() }
                HStack(spacing: 8) {
                    TextField("", text: $newModel, prompt: Text("手动添加模型 ID"))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit(addModel)
                    Button("添加", action: addModel)
                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        .disabled(newModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
            }

            HStack(spacing: 8) {
                Picker("", selection: $testModel) {
                    ForEach(channel?.visibleModels ?? [], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled((channel?.visibleModels ?? []).isEmpty)
                Button("测试连接") { test() }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    .disabled(testing || testModel.isEmpty)
                if testing { ProgressView().controlSize(.small) }
                if let note {
                    Text(note.0).font(.system(size: 12)).foregroundStyle(note.1 ? Theme.danger : Theme.ok).lineLimit(2)
                }
                Spacer()
                Button("移除渠道…") { confirmRemove = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.danger)
                    .font(.system(size: 12.5))
                Button("完成", action: onDone)
                    .buttonStyle(PillButtonStyle(kind: .secondary))
            }
            .padding(.top, 14)
        }
        .onAppear { testModel = channel?.visibleModels.first ?? "" }
        .confirmationDialog("移除渠道「\(channel?.name ?? "")」？", isPresented: $confirmRemove) {
            Button("移除", role: .destructive, action: onRemove)
        } message: {
            Text("保存设置后生效，密钥会一起删除。")
        }
    }

    private var keyPrompt: String { channel?.has_api_key == true ? "已加密保存，留空保留" : "粘贴 API Key" }

    private var keyBinding: Binding<String> {
        Binding(
            get: { channel?.api_key ?? "" },
            set: { v in if let i = index { settings.providers![i].api_key = v.isEmpty ? nil : v } })
    }

    private var probe: ChannelProbe {
        ChannelProbe(provider_id: channelID, base_url: channel?.base_url ?? "", api_key: channel?.auth_required == false ? "" : channel?.api_key, model: nil)
    }

    private func setVisible(_ m: String, _ on: Bool) {
        guard let i = index else { return }
        var hidden = settings.providers![i].hidden_models ?? []
        hidden.removeAll { $0 == m }
        if !on { hidden.append(m) }
        settings.providers![i].hidden_models = hidden
    }

    private func addModel() {
        let m = newModel.trimmingCharacters(in: .whitespaces)
        guard !m.isEmpty, let i = index else { return }
        var list = settings.providers![i].models ?? []
        if !list.contains(m) { list.append(m) }
        settings.providers![i].models = list
        newModel = ""
        if testModel.isEmpty { testModel = m }
    }

    private func fetch() {
        fetching = true
        note = nil
        let p = probe
        Task {
            do {
                let models = try await session.fetchModels(p)
                if let i = index {
                    let old = Set(settings.providers![i].models ?? [])
                    var merged = settings.providers![i].models ?? []
                    for m in models where !old.contains(m) { merged.append(m) }
                    settings.providers![i].models = merged
                    // 新拉到的模型默认不显示，避免列表太长；已有的保持原样
                    if !old.isEmpty {
                        var hidden = settings.providers![i].hidden_models ?? []
                        for m in models where !old.contains(m) { hidden.append(m) }
                        settings.providers![i].hidden_models = hidden
                    }
                }
                note = ("拉到 \(models.count) 个模型", false)
                if testModel.isEmpty { testModel = channel?.visibleModels.first ?? "" }
            } catch {
                note = (error.localizedDescription, true)
            }
            fetching = false
        }
    }

    private func test() {
        testing = true
        note = nil
        var p = probe
        p.model = testModel
        Task {
            do {
                let ms = try await session.testChannel(p)
                note = ("正常 · \(ms) ms", false)
            } catch {
                note = (error.localizedDescription, true)
            }
            testing = false
        }
    }
}

// MARK: - Agent

@MainActor
struct AgentsPane: View {
    @Environment(AppModel.self) private var model
    let session: BotSession

    @State private var wsConfig: BotWorkspaceConfig = .default
    @State private var error: String?

    private var workspace: MacHostWorkspaceStore {
        model.workspace(for: session.server)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneTitle(title: "Agent 与权限", desc: "管理「\(session.profile.name)」的内置任务 Agent 与可控制的 Coding CLI Agent，修改后实时同步。")
            FormGroup {
                HStack(spacing: 12) {
                    FrogAgentAvatar(size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Frog（内置 Agent）")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("使用「API 渠道」中选择的任务模型执行读写与命令任务")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                    }
                    Spacer()
                    OutlinePill(text: "内置", systemImage: "checkmark", tint: Theme.accent)
                }
                .padding(12)
            }
            .padding(.top, 18)

            BotControlAgentSection(
                server: session.server,
                workspace: workspace,
                wsConfig: $wsConfig,
                onSave: saveConfig
            )
            .padding(.top, 18)

            if let error {
                Caption(text: error, tone: Theme.danger)
            }

            if session.isLocalDevice { PrivilegeSection(session: session).padding(.top, 18) }
        }
        .onAppear {
            if session.isLocalDevice, let cached = workspace.workspaceConfigs[session.ref.bot] {
                wsConfig = cached
            } else {
                wsConfig = session.workspaceConfig
            }
        }
        .task(id: session.ref) {
            if workspace.agy.status == nil && session.server.isOnline {
                await workspace.agy.loadAll()
            }
            await session.loadWorkspaceConfig()
            if session.isLocalDevice {
                await workspace.refreshWorkspaceConfigs()
                wsConfig = workspace.workspaceConfigs[session.ref.bot] ?? session.workspaceConfig
                session.workspaceConfig = wsConfig
            } else {
                wsConfig = session.workspaceConfig
            }
        }
    }

    private func saveConfig(_ updated: BotWorkspaceConfig) {
        let prev = wsConfig
        wsConfig = updated
        error = nil
        Task {
            do {
                let saved: BotWorkspaceConfig
                if session.isLocalDevice {
                    saved = try await workspace.saveWorkspaceConfig(botID: session.ref.bot, config: updated)
                    session.workspaceConfig = saved
                } else {
                    saved = try await session.saveWorkspaceConfig(updated)
                }
                wsConfig = saved
            } catch {
                wsConfig = prev
                self.error = error.localizedDescription
            }
        }
    }
}

/// 提权到 root：Agent 需要 root 时弹卡片，输入登录密码授权。这里看状态、开关提权、结束免密窗口。
@MainActor
private struct PrivilegeSection: View {
    let session: BotSession

    @State private var st: PrivilegeStatus?
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "key.fill").foregroundStyle(Theme.danger)
                Text("提权到 root").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.fg3)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            if let st {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(st.sandbox.available ? "Agent 沙箱已启用" : "Agent 沙箱不可用").font(.system(size: 13, weight: .semibold))
                        Text(st.summary).font(.system(size: 11.5))
                            .foregroundStyle(st.available ? Theme.fg3 : Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if st.available, (st.status?.grant_left_sec ?? 0) > 0 {
                        Button("结束免密窗口") { act("revoke") }.buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                    if st.available {
                        Button("关闭提权") { act("disable") }.buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                }
                if !st.available, st.status?.configured == true, st.status?.enabled == false {
                    HStack(spacing: 8) {
                        SecureField("登录密码", text: $password).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                            .onSubmit { act("enable") }
                        Button("开启提权") { act("enable") }.buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                            .disabled(password.isEmpty)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
            if let error { Caption(text: error, tone: Theme.danger) }
            Caption(text: "Agent 需要 root 时（例如装系统软件）会弹出卡片，你输入登录密码后由「\(session.deviceName)」上的提权助手执行，并记入审计日志。")
        }
        .disabled(busy)
        .padding(12)
        .card(fill: Theme.groupFill, border: Theme.line)
        .task { st = try? await session.loadPrivilege() }
    }

    private func act(_ action: String) {
        busy = true
        error = nil
        Task {
            do {
                st = try await session.privilegeAction(action, password: action == "enable" ? password : nil)
                password = ""
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
