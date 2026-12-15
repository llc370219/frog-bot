import Observation
import SafariServices
import SwiftTerm
import SwiftUI
import UIKit

// MARK: - Models

struct CLIAuthStatusItem: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let installed: Bool
    let path: String?
    let logged_in: Bool
    let auth_method: String?
    let account_hint: String?
    let supports_device_auth: Bool
    let supports_oauth_bridge: Bool
    let supports_oauth_token: Bool
    let oauth_token_env: String?
    let api_key_env: String
    let login_hint: String
    let install_hint: String
    let install_cmd: String?
    let can_install: Bool?

    var canAutoInstall: Bool {
        if let can_install { return can_install }
        return !(install_cmd ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct HostTerminalLaunch: Identifiable, Hashable {
    let id = UUID()
    let cli: String?
    let action: String // install | login | login_device | login_oauth | shell
    let title: String
}

private struct HostTerminalStartBody: Encodable {
    let cli: String?
    let action: String
    let cols: Int
    let rows: Int
}

private struct HostTerminalInfoDTO: Codable {
    let id: String
    let cli: String?
    let action: String
    let title: String
    let command: String?
    let running: Bool
    let exit_code: Int?
    let auth_url: String?
    let user_code: String?
    let can_open_host_browser: Bool?
    let offset: Int64?
}

private struct HostTerminalEventDTO: Codable {
    let type: String // output | meta | exit
    let offset: Int64?
    let data: String?
    let auth_url: String?
    let user_code: String?
    let can_open_host_browser: Bool?
    let exit_code: Int?
}

private struct HostTerminalInputResponseDTO: Codable {
    let ok: Bool
    let replayed: Bool?
    let message: String?
}

// MARK: - 主列表：5 款官方 CLI 安装与登录（Claude Code / Codex / Antigravity / Grok CLI / Pi）

struct CLIAuthView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry

    @State private var items: [CLIAuthStatusItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedCLI: CLIAuthStatusItem?
    @State private var activeTerminal: HostTerminalLaunch?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text("通过主机交互终端（SSH 方式）完成安装与官方登录")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.fg2)
                    Text("目前统一支持 Claude Code、Codex、Antigravity (agy)、Grok CLI、Pi 五款官方 CLI；复用 Frog 加密通道直连宿主机终端，无需额外配置 SSH，Bot 大脑与子 Agent 均可直接使用。")
                        .font(.footnote)
                        .foregroundStyle(Theme.fg3)
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Theme.danger)
                }
            }

            Section("官方 CLI（5 款）") {
                if loading && items.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在检测主机 CLI 安装与登录状态…").foregroundStyle(Theme.fg3)
                    }
                } else {
                    ForEach(items) { item in
                        cliRow(item)
                    }
                }
            }

            Section {
                Button {
                    Haptics.tap()
                    activeTerminal = HostTerminalLaunch(cli: nil, action: "shell", title: "\(server.name) · 主机终端")
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 32, height: 32)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("打开主机临时终端")
                                .font(.system(size: 15.5, weight: .medium))
                                .foregroundStyle(Theme.fg)
                            Text("免配 SSH，直连宿主机 Shell 执行任意安装或登录命令")
                                .font(.caption)
                                .foregroundStyle(Theme.fg3)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.fg4)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("官方 CLI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await refresh(syncWorkspace: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading)
            }
        }
        .refreshable { await refresh(syncWorkspace: true) }
        .task { await refresh(syncWorkspace: false) }
        .sheet(item: $selectedCLI) { item in
            CLIAuthDetailSheet(server: server, initialItem: item) {
                Task { await refresh(syncWorkspace: true) }
            }
        }
        .fullScreenCover(item: $activeTerminal) { launch in
            HostCLITerminalSheet(server: server, launch: launch) {
                Task { await refresh(syncWorkspace: true) }
            }
        }
    }

    @ViewBuilder
    private func cliRow(_ item: CLIAuthStatusItem) -> some View {
        Button {
            Haptics.tap()
            selectedCLI = item
        } label: {
            HStack(spacing: 12) {
                AgentIcon(id: item.id, size: 32)
                    .opacity(item.installed ? 1 : 0.45)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                        if item.installed && item.logged_in {
                            Chip(text: "已就绪", tint: Theme.statusOnline, fill: Theme.statusOnline.opacity(0.14))
                        } else if item.installed {
                            Chip(text: "待登录", tint: Theme.warn, fill: Theme.warnSoft)
                        } else {
                            Chip(text: "未安装", tint: Theme.fg4, fill: Theme.s2)
                        }
                    }

                    if !item.installed {
                        Text(item.canAutoInstall ? "点击在主机终端一键安装" : "未安装 · 点击查看指引或打开终端安装")
                            .font(.caption)
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                    } else if let hint = item.account_hint, !hint.isEmpty {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                    } else {
                        Text("点击打开主机终端登录")
                            .font(.caption)
                            .foregroundStyle(Theme.fg3)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.fg4)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func refresh(syncWorkspace: Bool) async {
        loading = true
        error = nil
        do {
            items = try await server.client.get("/api/v2/cli/auth")
            if syncWorkspace {
                await model.workspace(for: server).agy.refreshStatus()
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

// MARK: - 单个 CLI 管理弹窗：一键终端安装 + SSH 风格终端登录 + 密钥备选

private struct CLIAuthDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let server: ServerEntry
    let initialItem: CLIAuthStatusItem
    let onChanged: () -> Void

    @State private var item: CLIAuthStatusItem
    @State private var activeTerminal: HostTerminalLaunch?
    @State private var busy = false
    @State private var credKind = "api_key"
    @State private var credValue = ""
    @State private var notice: (text: String, isError: Bool)?
    @State private var confirmLogout = false

    init(server: ServerEntry, initialItem: CLIAuthStatusItem, onChanged: @escaping () -> Void) {
        self.server = server
        self.initialItem = initialItem
        self.onChanged = onChanged
        self._item = State(initialValue: initialItem)
        self._credKind = State(initialValue: initialItem.supports_oauth_token ? "oauth_token" : "api_key")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("安装状态") {
                        Text(item.installed ? "已安装" : "未安装")
                            .foregroundStyle(item.installed ? Theme.ok : Theme.warn)
                    }
                    LabeledContent("登录状态") {
                        Text(item.logged_in ? "已登录 (\(item.auth_method ?? "oauth"))" : "未登录")
                            .foregroundStyle(item.logged_in ? Theme.statusOnline : Theme.fg3)
                    }
                    if let p = item.path, !p.isEmpty {
                        LabeledContent("程序路径") {
                            Text(p)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    if let hint = item.account_hint, !hint.isEmpty {
                        LabeledContent("凭证信息") {
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(Theme.fg3)
                        }
                    }
                } footer: {
                    Text(item.login_hint)
                }

                if let notice {
                    Section {
                        Label(notice.text, systemImage: notice.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(notice.isError ? Theme.danger : Theme.ok)
                    }
                }

                // 未安装：直接一键终端安装
                if !item.installed {
                    Section {
                        Button {
                            Haptics.tap()
                            activeTerminal = HostTerminalLaunch(
                                cli: item.id,
                                action: "install",
                                title: "安装 \(item.name)"
                            )
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Label(
                                    item.canAutoInstall ? "在主机终端一键安装 \(item.name)" : "打开主机终端安装 \(item.name)",
                                    systemImage: "arrow.down.circle.fill"
                                )
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                Text(item.install_cmd ?? item.install_hint)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.fg3)
                                    .lineLimit(2)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("安装")
                    } footer: {
                        Text("打开真实主机终端实时执行安装命令，安装完成后关闭终端将自动刷新状态。")
                    }
                }

                // 已安装：SSH 风格交互终端登录
                if item.installed {
                    Section {
                        if item.supports_device_auth {
                            Button {
                                Haptics.tap()
                                activeTerminal = HostTerminalLaunch(
                                    cli: item.id,
                                    action: "login_device",
                                    title: "登录 \(item.name)"
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("终端设备码登录（推荐）", systemImage: "terminal.fill")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                    Text("运行 `\(item.id) login --device-auth`，自动捕获链接一键打开")
                                        .font(.caption)
                                        .foregroundStyle(Theme.fg3)
                                }
                                .padding(.vertical, 2)
                            }

                            Button {
                                Haptics.tap()
                                activeTerminal = HostTerminalLaunch(
                                    cli: item.id,
                                    action: "login_oauth",
                                    title: "OAuth 登录 \(item.name)"
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("终端 OAuth 登录", systemImage: "safari")
                                        .foregroundStyle(Theme.fg)
                                    Text("运行 `\(item.id) login\(item.id == "grok" ? " --oauth" : "")`，支持主机打开或回放回调")
                                        .font(.caption)
                                        .foregroundStyle(Theme.fg3)
                                }
                                .padding(.vertical, 2)
                            }
                        } else {
                            Button {
                                Haptics.tap()
                                activeTerminal = HostTerminalLaunch(
                                    cli: item.id,
                                    action: "login",
                                    title: "登录 \(item.name)"
                                )
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label("在主机终端登录 \(item.name)", systemImage: "terminal.fill")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                    Text(defaultLoginSubtitle)
                                        .font(.caption)
                                        .foregroundStyle(Theme.fg3)
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        Button {
                            Haptics.tap()
                            activeTerminal = HostTerminalLaunch(
                                cli: nil,
                                action: "shell",
                                title: "\(server.name) · 主机终端"
                            )
                        } label: {
                            Label("打开主机自由终端（SSH 方式）", systemImage: "apple.terminal")
                                .foregroundStyle(Theme.fg)
                        }
                    } header: {
                        Text("主机终端登录（SSH 方式）")
                    } footer: {
                        Text("真实主机 PTY 终端，原汁原味运行官方 CLI 登录流程；识别到授权链接时顶部自动提供一键在主机/Safari 打开与回调粘贴。")
                    }
                }

                // 备选：直接导入官方 Token / API Key
                if !item.api_key_env.isEmpty || item.supports_oauth_token {
                    Section {
                        if item.supports_oauth_token {
                            Picker("凭证类型", selection: $credKind) {
                                Text("\(item.oauth_token_env ?? "OAuth Token")").tag("oauth_token")
                                Text(item.api_key_env).tag("api_key")
                            }
                            .pickerStyle(.segmented)
                        }
                        SecureField(
                            "粘贴 \(credKind == "oauth_token" ? (item.oauth_token_env ?? "OAuth Token") : item.api_key_env)",
                            text: $credValue
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                        Button {
                            saveCredential()
                        } label: {
                            HStack {
                                Label("加密保存到主机", systemImage: "lock.fill")
                                Spacer()
                                if busy { ProgressView() }
                            }
                        }
                        .disabled(credValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                    } header: {
                        Text("备选：官方 Token / API Key")
                    } footer: {
                        Text("由宿主密钥库加密托管，运行该官方 CLI 时自动注入环境变量。")
                    }
                }

                if item.logged_in {
                    Section {
                        Button("退出 \(item.name) 登录…", role: .destructive) {
                            confirmLogout = true
                        }
                        .disabled(busy)
                    }
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reloadItem() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .fullScreenCover(item: $activeTerminal) { launch in
                HostCLITerminalSheet(server: server, launch: launch) {
                    Task {
                        await reloadItem()
                        onChanged()
                    }
                }
            }
            .confirmationDialog("退出「\(item.name)」官方登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("清除本机官方凭证", role: .destructive) { logout() }
            } message: {
                Text("会清除宿主密钥库中保存的该 CLI 密钥以及本机原生登录文件。")
            }
        }
    }

    private var defaultLoginSubtitle: String {
        switch item.id {
        case "claude": return "运行 `claude auth login`，交互完成 Anthropic 官方授权"
        case "agy": return "运行 `agy login --no-browser`，支持粘贴授权码或回调 URL"
        case "pi": return "运行 `pi auth login <provider>`，交互选择模型服务商登录"
        default: return "在主机真实 PTY 终端运行官方登录命令"
        }
    }

    private func saveCredential() {
        let val = credValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !val.isEmpty else { return }
        busy = true
        notice = nil
        Task {
            do {
                let updated: CLIAuthStatusItem = try await server.client.send(
                    "POST",
                    "/api/v2/cli/auth/\(item.id)/credential",
                    body: ["kind": credKind, "value": val]
                )
                item = updated
                credValue = ""
                Haptics.success()
                notice = ("已加密保存，运行 \(item.name) 时自动生效。", false)
                onChanged()
            } catch {
                notice = (error.localizedDescription, true)
                Haptics.error()
            }
            busy = false
        }
    }

    private func logout() {
        busy = true
        notice = nil
        Task {
            do {
                let updated: CLIAuthStatusItem = try await server.client.send(
                    "POST",
                    "/api/v2/cli/auth/\(item.id)/logout",
                    body: ["clear_native": true]
                )
                item = updated
                Haptics.success()
                notice = ("已退出 \(item.name) 登录。", false)
                onChanged()
            } catch {
                notice = (error.localizedDescription, true)
                Haptics.error()
            }
            busy = false
        }
    }

    private func reloadItem() async {
        if let list: [CLIAuthStatusItem] = try? await server.client.get("/api/v2/cli/auth"),
           let fresh = list.first(where: { $0.id == item.id }) {
            item = fresh
        }
    }
}

// MARK: - 主机交互 PTY 终端会话控制器（穿透 Frog 加密通道，断点续传不丢屏）

@MainActor
@Observable
final class HostTerminalSession {
    enum Phase: Equatable {
        case connecting
        case connected
        case exited(Int)
        case failed(String)
    }

    let server: ServerEntry
    let launch: HostTerminalLaunch

    var sessionID: String?
    var phase: Phase = .connecting
    var authURL: String = ""
    var userCode: String = ""
    var canOpenHostBrowser = false
    var terminalTitle: String = ""

    @ObservationIgnored var onReceiveBytes: (([UInt8]) -> Void)? {
        didSet {
            guard let cb = onReceiveBytes, !pendingBytes.isEmpty else { return }
            let buf = pendingBytes
            pendingBytes.removeAll()
            cb(buf)
        }
    }

    @ObservationIgnored private var pendingBytes: [UInt8] = []
    @ObservationIgnored private var lastOffset: Int64 = 0
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var writeBuffer: [UInt8] = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var cols: Int = 80
    @ObservationIgnored private var rows: Int = 24
    @ObservationIgnored private var closedByUser = false

    init(server: ServerEntry, launch: HostTerminalLaunch) {
        self.server = server
        self.launch = launch
        self.terminalTitle = launch.title
    }

    func start() {
        closedByUser = false
        streamTask?.cancel()
        phase = .connecting
        authURL = ""
        userCode = ""
        lastOffset = 0

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let body = HostTerminalStartBody(
                    cli: (self.launch.cli?.isEmpty == false) ? self.launch.cli : nil,
                    action: self.launch.action,
                    cols: self.cols,
                    rows: self.rows
                )
                let info: HostTerminalInfoDTO = try await self.server.client.send("POST", "/api/v2/cli/terminal", body: body)
                if Task.isCancelled || self.closedByUser { return }
                self.sessionID = info.id
                self.canOpenHostBrowser = info.can_open_host_browser ?? false
                if let u = info.auth_url, !u.isEmpty { self.authURL = u }
                if let c = info.user_code, !c.isEmpty { self.userCode = c }
                self.phase = .connected
                await self.pumpStreamLoop(sid: info.id)
            } catch where error.isCancellation {
                return
            } catch {
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    func reconnectIfNeeded() {
        guard !closedByUser, let sid = sessionID else { return }
        if case .exited = phase { return }
        if streamTask == nil || streamTask?.isCancelled == true {
            streamTask = Task { [weak self] in
                await self?.pumpStreamLoop(sid: sid)
            }
        }
    }

    private func pumpStreamLoop(sid: String) async {
        let decoder = JSONDecoder()
        while !Task.isCancelled && !closedByUser {
            let req = server.client.makeRequest(
                "GET",
                "/api/v2/cli/terminal/\(sid)/stream",
                query: [URLQueryItem(name: "after", value: String(lastOffset))]
            )
            do {
                let (status, lines) = try await server.client.streamLines(for: req)
                if status == 404 {
                    if case .exited = phase { return }
                    phase = .exited(0)
                    return
                }
                guard status == 200 else {
                    phase = .failed("终端流连接失败（HTTP \(status)）")
                    return
                }
                phase = .connected
                for try await line in lines {
                    guard line.hasPrefix("data:") else { continue }
                    var payload = line.dropFirst(5)
                    if payload.first == " " { payload = payload.dropFirst() }
                    guard let data = payload.data(using: .utf8),
                          let ev = try? decoder.decode(HostTerminalEventDTO.self, from: data) else { continue }
                    switch ev.type {
                    case "output":
                        if let off = ev.offset, off > lastOffset { lastOffset = off }
                        if let b64 = ev.data, let raw = Data(base64Encoded: b64), !raw.isEmpty {
                            deliverBytes(Array(raw))
                        }
                    case "meta":
                        if let u = ev.auth_url, !u.isEmpty { authURL = u }
                        if let c = ev.user_code, !c.isEmpty { userCode = c }
                        if let h = ev.can_open_host_browser { canOpenHostBrowser = h }
                    case "exit":
                        phase = .exited(ev.exit_code ?? 0)
                        return
                    default:
                        break
                    }
                }
            } catch where error.isCancellation {
                return
            } catch {
                // 手机切去 Safari 回来可能触发短暂断流，自动带 offset 无缝续接
                if closedByUser { return }
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
        }
    }

    private func deliverBytes(_ bytes: [UInt8]) {
        if let cb = onReceiveBytes {
            cb(bytes)
        } else {
            pendingBytes.append(contentsOf: bytes)
        }
    }

    func sendBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, sessionID != nil else { return }
        writeBuffer.append(contentsOf: bytes)
        if flushTask == nil {
            flushTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000)
                await self?.flushWrites()
            }
        }
    }

    func sendText(_ text: String) {
        sendBytes(Array(text.utf8))
    }

    private func flushWrites() async {
        flushTask = nil
        guard let sid = sessionID, !writeBuffer.isEmpty else { return }
        let chunk = writeBuffer
        writeBuffer.removeAll()
        let b64 = Data(chunk).base64EncodedString()
        _ = try? await server.client.post("/api/v2/cli/terminal/\(sid)/input", body: ["data_b64": b64])
    }

    func smartPaste(_ text: String) async throws -> String {
        guard let sid = sessionID else { throw APIError.invalid("终端尚未连接") }
        let res: HostTerminalInputResponseDTO = try await server.client.send(
            "POST",
            "/api/v2/cli/terminal/\(sid)/input",
            body: ["smart_paste": text]
        )
        return res.message ?? (res.replayed == true ? "已在本机回放回调" : "已粘贴到终端")
    }

    func openOnHostBrowser() async throws {
        guard let sid = sessionID else { throw APIError.invalid("终端尚未连接") }
        _ = try await server.client.post("/api/v2/cli/terminal/\(sid)/open-host")
    }

    func updateSize(cols: Int, rows: Int) {
        let c = max(20, cols)
        let r = max(8, rows)
        guard c != self.cols || r != self.rows else { return }
        self.cols = c
        self.rows = r
        guard let sid = sessionID else { return }
        Task {
            _ = try? await server.client.post("/api/v2/cli/terminal/\(sid)/resize", body: ["cols": c, "rows": r])
        }
    }

    func close() {
        closedByUser = true
        streamTask?.cancel()
        streamTask = nil
        flushTask?.cancel()
        flushTask = nil
        if let sid = sessionID {
            let client = server.client
            Task {
                _ = try? await client.post("/api/v2/cli/terminal/\(sid)/close")
            }
        }
    }
}

// MARK: - 全屏主机交互终端界面（SwiftTerm + 智能链接直开条 + 手机终端快捷键栏）

struct HostCLITerminalSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    let server: ServerEntry
    let launch: HostTerminalLaunch
    let onClose: () -> Void

    @State private var session: HostTerminalSession
    @State private var controller = HostSwiftTermController()
    @AppStorage(Prefs.sshFontSize) private var fontSize: Double = 13.0
    @State private var ctrlArmed = false
    @State private var toastText: String?
    @State private var openingHost = false

    init(server: ServerEntry, launch: HostTerminalLaunch, onClose: @escaping () -> Void) {
        self.server = server
        self.launch = launch
        self.onClose = onClose
        self._session = State(initialValue: HostTerminalSession(server: server, launch: launch))
    }

    var body: some View {
        ZStack {
            Color(uiColor: UIColor(hex: 0x0D0D0F)).ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if !session.authURL.isEmpty || !session.userCode.isEmpty {
                    detectedAuthBanner
                }

                if case .failed(let msg) = session.phase {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.danger)
                        Text(msg)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                        Spacer()
                        Button("重试") { session.start() }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.white, in: Capsule())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.danger.opacity(0.24))
                }

                HostSwiftTermRepresentable(
                    session: session,
                    controller: controller,
                    fontSize: $fontSize,
                    ctrlArmed: $ctrlArmed
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                shortcutAccessoryBar
            }

            if let toastText {
                VStack {
                    Text(toastText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: UIColor(hex: 0x26262B)), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
                        .padding(.top, 56)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            session.start()
        }
        .onChange(of: scenePhase) { _, next in
            if next == .active {
                session.reconnectIfNeeded()
            }
        }
        .onDisappear {
            session.close()
            onClose()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Color(uiColor: UIColor(hex: 0x26262B)), in: Capsule())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(launch.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                Button {
                    Haptics.tap()
                    session.close()
                    session.start()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 32, height: 32)
                        .background(Color(uiColor: UIColor(hex: 0x26262B)), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新启动终端")

                Button {
                    Haptics.tap()
                    controller.toggleKeyboard()
                } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 32, height: 32)
                        .background(Color(uiColor: UIColor(hex: 0x26262B)), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("显示或隐藏键盘")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: UIColor(hex: 0x151518)))
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
        }
    }

    /// 终端中检测到官方授权链接或设备码时，在顶部自动提供一键直开/复制，免去在手机终端里划选长 URL
    private var detectedAuthBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 1) {
                    if !session.userCode.isEmpty {
                        HStack(spacing: 6) {
                            Text("验证码")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.6))
                            Text(session.userCode)
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                    if !session.authURL.isEmpty {
                        Text(URL(string: session.authURL)?.host ?? session.authURL)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if !session.userCode.isEmpty {
                    Button {
                        UIPasteboard.general.string = session.userCode
                        Haptics.tap()
                        showToast("已复制验证码 \(session.userCode)")
                    } label: {
                        Text("复制码")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let url = URL(string: session.authURL), !session.authURL.isEmpty {
                HStack(spacing: 8) {
                    if session.canOpenHostBrowser {
                        Button {
                            openingHost = true
                            Haptics.tap()
                            Task {
                                do {
                                    try await session.openOnHostBrowser()
                                    Haptics.success()
                                    showToast("已在主机浏览器打开，确认即可")
                                } catch {
                                    Haptics.error()
                                    showToast(error.localizedDescription)
                                }
                                openingHost = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if openingHost {
                                    ProgressView().controlSize(.mini).tint(.black)
                                } else {
                                    Image(systemName: "laptopcomputer")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                Text("主机浏览器打开")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(.black)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(openingHost)
                    }

                    Button {
                        Haptics.tap()
                        if !session.userCode.isEmpty {
                            UIPasteboard.general.string = session.userCode
                        }
                        openURL(url) { accepted in
                            if !accepted {
                                showToast("未能打开 Safari，请点复制链接")
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "safari")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Safari 打开")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(session.canOpenHostBrowser ? .white : .black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(session.canOpenHostBrowser ? Color.white.opacity(0.16) : Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        UIPasteboard.general.string = session.authURL
                        Haptics.tap()
                        showToast("已复制登录链接")
                    } label: {
                        Text("复制链接")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(uiColor: UIColor(hex: 0x1C1C22)))
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.10)).frame(height: 0.5)
        }
    }

    private var shortcutAccessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyCap("Esc") { sendRaw([0x1B]) }
                keyCap("Tab") { sendRaw([0x09]) }
                keyCap("Ctrl", active: ctrlArmed) {
                    Haptics.tap()
                    ctrlArmed.toggle()
                    controller.setControlModifier(ctrlArmed)
                }
                keyCap("C-c") { sendRaw([0x03]) }
                keyDivider
                keyIcon("arrow.up") { sendRaw([0x1B, 0x5B, 0x41]) }
                keyIcon("arrow.down") { sendRaw([0x1B, 0x5B, 0x42]) }
                keyIcon("arrow.left") { sendRaw([0x1B, 0x5B, 0x44]) }
                keyIcon("arrow.right") { sendRaw([0x1B, 0x5B, 0x43]) }
                keyDivider
                keyCap("粘贴/回调") {
                    guard let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty else {
                        showToast("剪贴板为空")
                        return
                    }
                    Haptics.tap()
                    Task {
                        do {
                            let msg = try await session.smartPaste(clip)
                            showToast(msg)
                        } catch {
                            showToast(error.localizedDescription)
                        }
                    }
                }
                keyCap("↵") { sendRaw([0x0D]) }
                keyCap("复制屏") {
                    if let txt = controller.copySelectionOrVisible() {
                        UIPasteboard.general.string = txt
                        Haptics.tap()
                        showToast("已复制终端内容")
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .background(Color(uiColor: UIColor(hex: 0x18181C)))
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.09)).frame(height: 0.5)
        }
    }

    private var statusColor: SwiftUI.Color {
        switch session.phase {
        case .connecting: return Theme.warnDot
        case .connected: return Theme.statusOnline
        case .exited(let code): return code == 0 ? Theme.fg3 : Theme.danger
        case .failed: return Theme.danger
        }
    }

    private var keyDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.12))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }

    private func keyCap(_ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(active ? Color.black : Color.white)
                .padding(.horizontal, 10)
                .frame(minWidth: 34, minHeight: 32, maxHeight: 32)
                .background(
                    active ? Color.white : Color(uiColor: UIColor(hex: 0x2A2A30)),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private func keyIcon(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 32)
                .background(Color(uiColor: UIColor(hex: 0x2A2A30)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sendRaw(_ bytes: [UInt8]) {
        Haptics.tap()
        if ctrlArmed {
            ctrlArmed = false
            controller.setControlModifier(false)
        }
        session.sendBytes(bytes)
    }

    private func showToast(_ msg: String) {
        withAnimation(.snappy(duration: 0.18)) { toastText = msg }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeOut(duration: 0.2)) { toastText = nil }
        }
    }
}

// MARK: - SwiftTerm UIKit 桥接（与原生 SSH 终端一致的手感与字号缩放）

@MainActor
final class HostSwiftTermController {
    weak var terminalView: TerminalView?

    func setControlModifier(_ armed: Bool) {
        terminalView?.controlModifier = armed
    }

    func toggleKeyboard() {
        guard let tv = terminalView else { return }
        if tv.isFirstResponder {
            _ = tv.resignFirstResponder()
        } else {
            _ = tv.becomeFirstResponder()
        }
    }

    func copySelectionOrVisible() -> String? {
        guard let tv = terminalView else { return nil }
        if let sel = tv.getSelection(), !sel.isEmpty {
            return sel
        }
        let data = tv.getTerminal().getBufferAsData(kind: .active, encoding: .utf8)
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }
}

private struct HostSwiftTermRepresentable: UIViewRepresentable {
    let session: HostTerminalSession
    let controller: HostSwiftTermController
    @Binding var fontSize: Double
    @Binding var ctrlArmed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, fontSize: $fontSize, ctrlArmed: $ctrlArmed)
    }

    func makeUIView(context: Context) -> TerminalView {
        let tv = TerminalView(frame: .zero)
        tv.terminalDelegate = context.coordinator
        tv.inputAccessoryView = nil
        tv.backgroundColor = UIColor(hex: 0x0D0D0F)
        tv.nativeBackgroundColor = UIColor(hex: 0x0D0D0F)
        tv.nativeForegroundColor = UIColor(hex: 0xECECF0)
        tv.caretColor = UIColor(hex: 0xE5E5EA)
        tv.font = UIFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.spellCheckingType = .no

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        tv.addGestureRecognizer(pinch)

        controller.terminalView = tv
        context.coordinator.bind(to: tv)

        DispatchQueue.main.async {
            _ = tv.becomeFirstResponder()
        }
        return tv
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {
        let desired = CGFloat(fontSize)
        if abs(uiView.font.pointSize - desired) > 0.25 {
            uiView.font = UIFont.monospacedSystemFont(ofSize: desired, weight: .regular)
        }
        if uiView.controlModifier != ctrlArmed {
            uiView.controlModifier = ctrlArmed
        }
    }

    final class Coordinator: NSObject, TerminalViewDelegate {
        let session: HostTerminalSession
        var fontSize: Binding<Double>
        var ctrlArmed: Binding<Bool>
        private var pinchStartSize: CGFloat = 13

        init(session: HostTerminalSession, fontSize: Binding<Double>, ctrlArmed: Binding<Bool>) {
            self.session = session
            self.fontSize = fontSize
            self.ctrlArmed = ctrlArmed
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @MainActor
        func bind(to tv: TerminalView) {
            session.onReceiveBytes = { [weak tv] bytes in
                tv?.feed(byteArray: bytes[...])
            }
            let t = tv.getTerminal()
            session.updateSize(cols: t.cols, rows: t.rows)

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(onControlModifierReset),
                name: .terminalViewControlModifierReset,
                object: tv
            )
        }

        @objc private func onControlModifierReset() {
            DispatchQueue.main.async { [weak self] in
                self?.ctrlArmed.wrappedValue = false
            }
        }

        @objc func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                pinchStartSize = CGFloat(fontSize.wrappedValue)
            case .changed:
                let next = min(22, max(9, Double(pinchStartSize * gesture.scale).rounded()))
                if next != fontSize.wrappedValue {
                    fontSize.wrappedValue = next
                }
            default:
                break
            }
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            Task { @MainActor in
                session.updateSize(cols: newCols, rows: newRows)
            }
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            Task { @MainActor in
                session.terminalTitle = title
            }
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            let bytes = Array(data)
            Task { @MainActor in
                session.sendBytes(bytes)
            }
        }

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            if let url = URL(string: link) {
                DispatchQueue.main.async { UIApplication.shared.open(url) }
            }
        }

        func bell(source: TerminalView) {
            DispatchQueue.main.async { Haptics.tap() }
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            if let str = String(data: content, encoding: .utf8) {
                DispatchQueue.main.async { UIPasteboard.general.string = str }
            }
        }

        func clipboardRead(source: TerminalView) -> Data? { nil }
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
