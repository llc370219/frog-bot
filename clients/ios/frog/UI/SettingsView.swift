import SwiftUI
import UIKit
import UserNotifications

/// 设置首页：主机、服务端版本、Bot 互联、通知、外观、关于
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [Nav]
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.developerMode) private var developerMode = false
    @AppStorage(Prefs.codingModeEnabled) private var codingModeEnabled = true
    @AppStorage(Prefs.sshEnabled) private var sshEnabled = false
    @State private var selectedServerID: UUID?
    @State private var versionTapCount = 0
    @State private var sshStore = SSHStore.shared

    private var activeServer: ServerEntry? {
        if let id = selectedServerID, let s = model.server(id) { return s }
        if let id = model.selection?.server, let s = model.server(id) { return s }
        return model.servers.first
    }

    var body: some View {
        List {
            Section("主机") {
                ForEach(model.servers) { s in
                    NavigationLink(value: Nav.server(s.id)) {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 30, height: 30)
                                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).foregroundStyle(Theme.fg)
                                Text(statusText(s)).font(.footnote).foregroundStyle(statusColor(s)).lineLimit(1)
                            }
                        }
                    }
                }
                .onMove { model.move(from: $0, to: $1) }
                Button { model.sheet = .addServer } label: { Label("连接新主机", systemImage: "plus") }
            }

            if let srv = activeServer {
                Section("服务端版本") {
                    if model.servers.count > 1 {
                        Picker("主机", selection: Binding(
                            get: { srv.id },
                            set: { selectedServerID = $0 }
                        )) {
                            ForEach(model.servers) { s in
                                Text(s.name).tag(s.id)
                            }
                        }
                    }
                    ServerUpdateControl(server: srv)
                        .id(srv.id)
                }
            }

            Section {
                NavigationLink(value: Nav.relay) {
                    LabeledContent {
                        Text(model.relay.enabled ? "已开启" : "已关闭")
                    } label: {
                        Label("Bot 互联", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }
                NavigationLink(value: Nav.notifications) {
                    Label("通知", systemImage: "bell.badge")
                }
                Picker(selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                } label: {
                    Label("外观", systemImage: "circle.lefthalf.filled")
                }
            }

            if developerMode {
                Section {
                    Toggle(isOn: $codingModeEnabled) {
                        Label("Coding 模式", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .onChange(of: codingModeEnabled) { _, enabled in
                        if !enabled && UserDefaults.standard.string(forKey: "home.tab") == HomeTab.coding.rawValue {
                            UserDefaults.standard.set(HomeTab.bot.rawValue, forKey: "home.tab")
                        }
                    }

                    Toggle(isOn: $sshEnabled) {
                        Label("SSH 终端", systemImage: "terminal")
                    }

                    if sshEnabled {
                        NavigationLink(value: Nav.sshHosts) {
                            LabeledContent {
                                Text(sshStore.hosts.isEmpty ? "未添加" : "\(sshStore.hosts.count) 台")
                                    .foregroundStyle(Theme.fg3)
                            } label: {
                                Label("SSH 服务器", systemImage: "server.rack")
                            }
                        }

                        NavigationLink(value: Nav.sshKeys) {
                            LabeledContent {
                                Text("\(sshStore.keys.count) 把")
                                    .foregroundStyle(Theme.fg3)
                            } label: {
                                Label("本地 SSH 密钥", systemImage: "key.fill")
                            }
                        }

                        NavigationLink(value: Nav.sshKnownHosts) {
                            LabeledContent {
                                Text("\(sshStore.knownHosts.count) 台")
                                    .foregroundStyle(Theme.fg3)
                            } label: {
                                Label("已信任指纹", systemImage: "checkmark.shield")
                            }
                        }
                    }

                    Button("关闭开发者模式", role: .destructive) {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.22)) {
                            sshEnabled = false
                            codingModeEnabled = true
                            developerMode = false
                            versionTapCount = 0
                            if UserDefaults.standard.string(forKey: "home.tab") == HomeTab.coding.rawValue {
                                UserDefaults.standard.set(HomeTab.bot.rawValue, forKey: "home.tab")
                            }
                        }
                    }
                } header: {
                    Text("开发者模式")
                } footer: {
                    Text(developerModeFooterText)
                }
            }

            Section("关于") {
                Button {
                    guard !developerMode else { return }
                    versionTapCount += 1
                    if versionTapCount >= 7 {
                        Haptics.success()
                        withAnimation(.snappy(duration: 0.24)) {
                            codingModeEnabled = true
                            developerMode = true
                            versionTapCount = 0
                        }
                    } else if versionTapCount >= 4 {
                        Haptics.tap()
                    }
                } label: {
                    HStack(spacing: 14) {
                        FrogMark(size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("frog").font(.headline).foregroundStyle(Theme.fg)
                            Text("客户端 v\(version)").font(.subheadline).monospacedDigit().foregroundStyle(Theme.fg3)
                            Text("适配服务端：\(VersionCompat.compatibleServerLabel)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Theme.fg3)
                            Text(VersionCompat.compatibleServerNote)
                                .font(.caption2)
                                .foregroundStyle(Theme.fg4)
                                .fixedSize(horizontal: false, vertical: true)
                            if !developerMode && versionTapCount >= 4 {
                                Text("再点 \(7 - versionTapCount) 次开启开发者模式")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.fg4)
                            }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Link(destination: URL(string: "https://github.com/llc370219/frog-bot")!) {
                    Label("GitHub", systemImage: "arrow.up.right.square")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设置")
        .toolbar { EditButton() }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private var developerModeFooterText: String {
        switch (codingModeEnabled, sshEnabled) {
        case (true, true):
            return "Coding 模式与 SSH 终端仅向已开启开发者模式的用户展示。本地私钥保存在系统钥匙串中，不上传云端；SSH 也可在首页左下角菜单快速进入。"
        case (true, false):
            return "首页顶部已显示「Coding」工作台入口；开启 SSH 终端后可直连服务器并管理本机密钥。"
        case (false, true):
            return "SSH 仅向已开启开发者模式的用户展示，本地私钥保存在系统钥匙串中，不上传云端。也可在首页左下角菜单快速进入。"
        case (false, false):
            return "可按需开启首页「Coding」工作台或原生 SSH 终端。"
        }
    }
}

/// 可复用的服务端版本选择与一键升级控件
struct ServerUpdateControl: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry

    @State private var channel = "stable"
    @State private var update: UpdateStatus?
    @State private var releases: [ReleaseItem] = []
    @State private var selectedTag = ""
    @State private var checking = false
    @State private var upgrading = false
    @State private var upgradeNote: String?
    @State private var updateError: String?
    @State private var showCopyCmd = false
    @State private var copied = false
    @State private var askUpgradePassword = false
    @State private var upgradePassword = ""

    private var actionTitle: String {
        guard !selectedTag.isEmpty else { return "升级" }
        if upgrading { return "正在安装 \(selectedTag)…" }
        if selectedTag == update?.current { return "重新安装 \(selectedTag)" }
        if selectedTag == update?.latest && update?.state == "available" { return "升级至 \(selectedTag)" }
        return "切换至 \(selectedTag)"
    }

    var body: some View {
        Group {
            HStack {
                Text("更新通道")
                Spacer()
                Picker("更新通道", selection: $channel) {
                    Text("正式版").tag("stable")
                    Text("Beta").tag("beta")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                .disabled(!server.isOnline || checking || upgrading)
                .onChange(of: channel) { _, next in
                    if update?.channel != next {
                        checkServerUpdate(targetChannel: next)
                    }
                }
            }

            LabeledContent("当前版本") {
                HStack(spacing: 6) {
                    Text(update?.current ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(Theme.fg3)
                    if let cur = update?.current, !cur.isEmpty {
                        let compat = VersionCompat.evaluateServerCompatibility(cur)
                        Text(compat.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(compatColor(compat.status))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(compatBg(compat.status), in: Capsule())
                    }
                }
            }

            if let cur = update?.current, !cur.isEmpty {
                let compat = VersionCompat.evaluateServerCompatibility(cur)
                if compat.status == .partial || compat.status == .outdated {
                    Text(compat.detail)
                        .font(.caption)
                        .foregroundStyle(compatColor(compat.status))
                }
            }

            if checking {
                LabeledContent("目标版本") {
                    ProgressView().controlSize(.small)
                }
            } else if !releases.isEmpty {
                Picker("目标版本", selection: $selectedTag) {
                    ForEach(releases) { r in
                        let suffix = r.tag == update?.latest ? "（最新）" : (r.tag == update?.current ? "（当前）" : "")
                        Text("\(r.tag)\(suffix)").tag(r.tag)
                    }
                }
                .disabled(upgrading || !server.isOnline)
            } else {
                LabeledContent("目标版本") {
                    Text(update?.latest ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(Theme.fg3)
                }
            }

            if !selectedTag.isEmpty {
                Button {
                    triggerUpgrade(password: "")
                } label: {
                    HStack {
                        Label(actionTitle, systemImage: "arrow.down.circle.fill")
                            .fontWeight(.medium)
                        Spacer()
                        if upgrading { ProgressView() }
                    }
                }
                .disabled(upgrading || checking || !server.isOnline)
            }

            Button {
                checkServerUpdate(targetChannel: channel)
            } label: {
                Label("刷新版本列表", systemImage: "arrow.clockwise")
            }
            .disabled(checking || upgrading || !server.isOnline)

            if showCopyCmd, !selectedTag.isEmpty {
                Button {
                    UIPasteboard.general.string = "curl -fsSL https://raw.githubusercontent.com/llc370219/frog-bot/main/scripts/install.sh | VERSION=\(selectedTag) sudo bash"
                    Haptics.tap()
                    copied = true
                } label: {
                    Label(copied ? "已复制终端升级命令" : "复制终端升级命令", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }

            if let upgradeNote {
                Text(upgradeNote).font(.footnote).foregroundStyle(Theme.ok)
            }
            if let updateError {
                Text(updateError).font(.footnote).foregroundStyle(Theme.danger)
            }
        }
        .task {
            if server.isOnline && update == nil {
                checkServerUpdate(targetChannel: nil)
            }
        }
        .onChange(of: server.status) { _, st in
            if st == .online && update == nil {
                checkServerUpdate(targetChannel: nil)
            }
        }
        .alert("输入管理员密码确认", isPresented: $askUpgradePassword) {
            SecureField("密码", text: $upgradePassword)
            Button("取消", role: .cancel) { upgradePassword = "" }
            Button("确认") {
                let pw = upgradePassword
                upgradePassword = ""
                triggerUpgrade(password: pw)
            }
        }
    }

    private func compatColor(_ status: ServerCompatStatus) -> Color {
        switch status {
        case .compatible, .dev: return Theme.statusOnline
        case .partial: return Theme.warn
        case .outdated: return Theme.danger
        case .unknown: return Theme.fg3
        }
    }

    private func compatBg(_ status: ServerCompatStatus) -> Color {
        switch status {
        case .compatible, .dev: return Theme.statusOnline.opacity(0.14)
        case .partial: return Theme.warnSoft
        case .outdated: return Theme.dangerSoft
        case .unknown: return Theme.s2
        }
    }

    private func checkServerUpdate(targetChannel: String?) {
        checking = true
        updateError = nil
        upgradeNote = nil
        showCopyCmd = false
        copied = false
        Task {
            defer { checking = false }
            do {
                let res = try await model.checkUpdate(server, channel: targetChannel)
                update = res
                let activeCh = (res.channel?.isEmpty == false ? res.channel! : (targetChannel ?? channel))
                if channel != activeCh { channel = activeCh }
                var list = res.releases ?? []
                if list.isEmpty {
                    list = await Self.fetchGitHubReleasesFallback(channel: activeCh)
                }
                if list.isEmpty, let lt = res.latest, !lt.isEmpty {
                    list = [ReleaseItem(tag: lt, prerelease: lt.contains("-"))]
                }
                releases = list
                if let lt = res.latest, list.contains(where: { $0.tag == lt }) {
                    selectedTag = lt
                } else {
                    selectedTag = list.first?.tag ?? res.latest ?? ""
                }
            } catch where error.isCancellation {
                return
            } catch {
                updateError = error.localizedDescription
            }
        }
    }

    private func triggerUpgrade(password: String) {
        let ver = selectedTag.isEmpty ? (update?.latest ?? "") : selectedTag
        guard !ver.isEmpty else { return }
        upgrading = true
        updateError = nil
        upgradeNote = nil
        showCopyCmd = false
        copied = false
        Task {
            do {
                let out = try await model.applyUpdate(server, channel: channel, version: ver, password: password)
                if out["need_password"].bool {
                    upgrading = false
                    askUpgradePassword = true
                    return
                }
                Haptics.success()
                upgradeNote = "正在更新并重启，几秒后自动重连…"
                try? await Task.sleep(nanoseconds: 4_500_000_000)
                await model.refresh(server)
                checkServerUpdate(targetChannel: channel)
            } catch where error.isCancellation {
                upgrading = false
                return
            } catch {
                updateError = error.localizedDescription
                showCopyCmd = true
                Haptics.error()
            }
            upgrading = false
        }
    }

    private static func fetchGitHubReleasesFallback(channel: String) async -> [ReleaseItem] {
        guard let url = URL(string: "https://api.github.com/repos/llc370219/frog-bot/releases?per_page=30") else { return [] }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let parsed = JSON.parse(data) else { return [] }
        var out: [ReleaseItem] = []
        for item in parsed.array {
            if item["draft"].bool { continue }
            let tag = item["tag_name"].str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard tag.hasPrefix("v") else { continue }
            let isPre = item["prerelease"].bool || tag.contains("-")
            if channel == "stable" && isPre { continue }
            if !out.contains(where: { $0.tag == tag }) {
                out.append(ReleaseItem(tag: tag, prerelease: isPre))
            }
        }
        return out
    }
}

@MainActor
func statusText(_ s: ServerEntry) -> String {
    switch s.status {
    case .online:
        if let badge = s.config.tunnelBadge {
            return "\(badge) · \(s.config.displayEndpoint)"
        }
        return s.config.displayEndpoint
    case .connecting: return "连接中…"
    case .needsLogin: return "需要验证"
    case .offline: return "离线"
    }
}

@MainActor
func statusColor(_ s: ServerEntry) -> Color {
    switch s.status {
    case .online: return Theme.fg3
    case .connecting: return Theme.fg4
    case .needsLogin: return Theme.warn
    case .offline: return Theme.danger
    }
}

// MARK: - 单台主机设置

struct ServerSettingsView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    @Binding var path: [Nav]

    @State private var name = ""
    @State private var changingPassword = false
    @State private var confirmLogout = false
    @State private var confirmRemove = false

    private var localBots: [BotProfile] { server.devices.first { $0.id == "local" }?.bots ?? [] }
    private var mainRef: BotRef? {
        localBots.first.map { BotRef(server: server.id, device: "local", bot: $0.id) }
    }

    var body: some View {
        List {
            Section("连接") {
                TextField("名称", text: $name)
                    .onSubmit { model.rename(server, to: name) }
                if let badge = server.config.tunnelBadge {
                    LabeledContent("协议") {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.shield.fill")
                                .font(.caption)
                            Text(badge)
                                .font(.subheadline)
                        }
                        .foregroundStyle(Theme.accent)
                    }
                }
                LabeledContent("节点") {
                    HStack(spacing: 5) {
                        if server.config.isInsecure {
                            Image(systemName: "lock.open.fill")
                                .font(.caption2)
                                .foregroundStyle(Theme.warn)
                        }
                        Text(server.config.displayEndpoint)
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                    }
                }
                LabeledContent("状态") {
                    Text(server.isOnline ? "在线" : statusText(server)).foregroundStyle(statusColor(server))
                }
                Button("更换连接…") { model.sheet = .editServer(server.id) }
            }

            Section("Bot") {
                ForEach(localBots) { b in
                    NavigationLink(value: Nav.bot(BotRef(server: server.id, device: "local", bot: b.id))) {
                        HStack(spacing: 12) {
                            BotAvatar(client: server.client, profile: b, size: 30)
                            Text(b.name)
                        }
                    }
                }
                if server.isOnline {
                    Button { model.sheet = .newBot(server: server.id, device: "local") } label: {
                        Label("新建 Bot", systemImage: "plus")
                    }
                }
                if let mainRef, server.isOnline {
                    NavigationLink(value: Nav.channels(mainRef)) { Label("API 渠道（自定义）", systemImage: "powerplug") }
                    NavigationLink(value: Nav.proxyGateway(server.id)) { Label("账号反代网关（可选）", systemImage: "exclamationmark.shield") }
                }
            }

            if server.isOnline {
                Section {
                    NavigationLink(value: Nav.cliAuth(server.id)) {
                        Label("官方 CLI 安装与登录", systemImage: "terminal")
                    }
                } header: {
                    Text("官方 CLI")
                } footer: {
                    Text("支持 Claude Code / Codex / Antigravity (agy) / Grok CLI / Pi 一键安装与主机终端（SSH 方式）登录，同时供 Bot 大脑与子 Agent 使用。")
                }
            }

            Section("版本") {
                ServerUpdateControl(server: server)
            }

            if server.authEnabled && !server.config.isTunneled {
                Section("账号") {
                    LabeledContent("用户", value: server.config.username)
                    Button("修改密码…") { changingPassword = true }
                        .disabled(!server.isOnline)
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                }
            }

            Section {
                Button("移除主机", role: .destructive) { confirmRemove = true }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = server.config.name }
        .onDisappear { if name != server.config.name { model.rename(server, to: name) } }
        .sheet(isPresented: $changingPassword) { PasswordSheet(server: server) }
        .confirmationDialog("退出「\(server.name)」？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { Task { await model.logout(server) } }
        }
        .confirmationDialog("移除「\(server.name)」？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                path.removeAll()
                model.remove(server)
            }
        }
    }
}

private struct PasswordSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let server: ServerEntry

    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("当前密码", text: $old).textContentType(.password)
                    SecureField("新密码（至少 8 位）", text: $new).textContentType(.newPassword)
                    SecureField("确认新密码", text: $again).textContentType(.newPassword)
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.danger) }
                }
            }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("保存", action: save).disabled(old.isEmpty || new.count < 8 || new != again)
                    }
                }
            }
        }
    }

    private func save() {
        busy = true; error = nil
        Task {
            do {
                try await model.changePassword(server, old: old, new: new)
                Haptics.success()
                dismiss()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - Bot 互联

struct RelaySettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let relay = model.relay
        List {
            Section {
                Toggle("开启跨主机 Bot 互联", isOn: Binding(get: { relay.enabled }, set: { relay.enabled = $0 }))
            }
            if model.servers.count < 2 {
                Section { Text("需连接两台及以上主机").foregroundStyle(Theme.fg3) }
            }
            ForEach(model.servers) { s in
                Section {
                    Toggle(isOn: Binding(get: { relay.isOn(s) }, set: { relay.set(s, on: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("接入此主机")
                            if let st = stateText(s) {
                                Text(st.0).font(.footnote).foregroundStyle(st.1)
                            }
                        }
                    }
                    ForEach(relay.localBots(s)) { b in
                        Toggle(isOn: Binding(get: { relay.isOn(s, bot: b.id) }, set: { relay.set(s, bot: b.id, on: $0) })) {
                            HStack(spacing: 10) {
                                BotAvatar(client: s.client, profile: b, size: 26)
                                Text(b.name)
                            }
                        }
                        .disabled(!relay.isOn(s))
                    }
                } header: {
                    Text(s.name)
                }
                .disabled(!relay.enabled)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Bot 互联")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stateText(_ s: ServerEntry) -> (String, Color)? {
        let relay = model.relay
        guard relay.enabled, relay.isOn(s) else { return nil }
        switch relay.states[s.id] ?? .off {
        case .off: return s.isOnline ? nil : ("离线", Theme.fg4)
        case .connecting: return ("连接中", Theme.fg4)
        case .waiting: return ("待机", Theme.fg4)
        case .active: return ("已接入", Theme.ok)
        case .unsupported: return ("需更新服务端", Theme.warn)
        case .failed(let e): return (e, Theme.danger)
        }
    }
}

// MARK: - 通知

struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.notifyApproval) private var approval = true
    @AppStorage(Prefs.notifyTask) private var task = true
    @AppStorage(Prefs.notifyReply) private var reply = true
    @AppStorage(Prefs.appBadge) private var badge = true
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        List {
            if status == .denied {
                Section {
                    Button("前往系统设置开启通知") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            Section {
                Toggle("操作确认", isOn: $approval)
                Toggle("任务完成", isOn: $task)
                Toggle("新消息", isOn: $reply)
            }
            Section {
                Toggle("图标未读角标", isOn: $badge)
                    .onChange(of: badge) { model.updateBadge() }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }
}
