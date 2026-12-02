import Citadel
import Foundation
import NIO
import NIOSSH
import Observation

// MARK: - 主机指纹确认请求（TOFU / 指纹变更告警）

struct SSHHostKeyChallenge: Identifiable, Equatable {
    let id = UUID()
    let host: String
    let port: Int
    let algorithm: String
    let fingerprint: String
    let openSSHPublicKey: String
    let previousFingerprint: String?

    var isKeyChanged: Bool { previousFingerprint != nil }
    var hostDisplay: String { port == 22 ? host : "[\(host)]:\(port)" }
}

private struct HostKeyVerificationRequiredError: Error {}

/// 在 NIO EventLoop 线程中校验服务端主机密钥：
/// 匹配已信任指纹则立即放行；首次连接或指纹变动则中止试探连接并带回指纹信息交由用户确认（无握手超时风险）。
private final class TOFUHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String
    let port: Int
    let expectedPublicKey: String?
    let expectedFingerprint: String?

    private let lock = NSLock()
    private var _capturedChallenge: SSHHostKeyChallenge?

    var capturedChallenge: SSHHostKeyChallenge? {
        lock.lock()
        defer { lock.unlock() }
        return _capturedChallenge
    }

    init(host: String, port: Int, known: SSHKnownHost?) {
        self.host = host
        self.port = port
        self.expectedPublicKey = known?.openSSHPublicKey
        self.expectedFingerprint = known?.fingerprint
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let info = SSHKeyCodec.hostKeyInfo(hostKey)
        if let expectedPublicKey, expectedPublicKey == info.openSSH {
            validationCompletePromise.succeed(())
            return
        }
        let challenge = SSHHostKeyChallenge(
            host: host,
            port: port,
            algorithm: info.algorithm,
            fingerprint: info.fingerprint,
            openSSHPublicKey: info.openSSH,
            previousFingerprint: expectedFingerprint
        )
        lock.lock()
        _capturedChallenge = challenge
        lock.unlock()
        validationCompletePromise.fail(HostKeyVerificationRequiredError())
    }
}

// MARK: - 交互式 SSH 终端会话管理器

@MainActor
@Observable
final class SSHTerminalSession {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case disconnected(String?)
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }

        var isConnecting: Bool {
            if case .connecting = self { return true }
            return false
        }
    }

    private enum OutboundAction: Sendable {
        case bytes([UInt8])
        case resize(cols: Int, rows: Int)
    }

    var host: SSHHostProfile
    var state: State = .idle
    var hostKeyChallenge: SSHHostKeyChallenge?
    var needsPasswordPrompt = false
    var needsPassphrasePrompt = false
    var terminalTitle: String = ""

    /// 供终端视图注册接收服务端原始字节流（VT100 / ANSI）
    @ObservationIgnored var onReceiveBytes: (([UInt8]) -> Void)?

    @ObservationIgnored private var currentCols: Int = 80
    @ObservationIgnored private var currentRows: Int = 24
    @ObservationIgnored private var runtimePassword: String?
    @ObservationIgnored private var runtimePassphrase: String?
    @ObservationIgnored private var runnerTask: Task<Void, Never>?
    @ObservationIgnored private var activeClient: SSHClient?
    @ObservationIgnored private var outboundContinuation: AsyncStream<OutboundAction>.Continuation?
    @ObservationIgnored private var userClosed = false

    init(host: SSHHostProfile) {
        self.host = host
    }

    // MARK: 连接与重连

    func connect() {
        // 同步最新主机配置
        if let latest = SSHStore.shared.host(id: host.id) {
            self.host = latest
        }
        disconnectInternal(userInitiated: true)
        userClosed = false
        hostKeyChallenge = nil
        needsPasswordPrompt = false
        needsPassphrasePrompt = false

        runnerTask = Task { [weak self] in
            await self?.runConnection()
        }
    }

    func submitRuntimePassword(_ password: String, rememberInKeychain: Bool) {
        runtimePassword = password
        needsPasswordPrompt = false
        if rememberInKeychain && !password.isEmpty {
            SSHStore.shared.upsertHost(host, password: password)
        }
        connect()
    }

    func submitRuntimePassphrase(_ passphrase: String, rememberInKeychain: Bool) {
        runtimePassphrase = passphrase
        needsPassphrasePrompt = false
        if rememberInKeychain, let keyID = host.keyID, !passphrase.isEmpty {
            SSHKeychain.set(passphrase, account: SSHKeychain.passphraseAccount(keyID))
        }
        connect()
    }

    func acceptHostKeyChallenge() {
        guard let challenge = hostKeyChallenge else { return }
        SSHStore.shared.trustHostKey(
            host: challenge.host,
            port: challenge.port,
            algorithm: challenge.algorithm,
            openSSHPublicKey: challenge.openSSHPublicKey,
            fingerprint: challenge.fingerprint
        )
        hostKeyChallenge = nil
        connect()
    }

    func rejectHostKeyChallenge() {
        hostKeyChallenge = nil
        state = .disconnected("已取消连接（未信任服务器指纹）")
    }

    func disconnect() {
        disconnectInternal(userInitiated: true)
        state = .disconnected("已主动断开")
    }

    /// 切回前台时检查底层 TCP/SSH 通道是否已被 iOS 后台挂起断开
    func checkConnectionAfterResume() {
        guard state.isConnected else { return }
        if activeClient?.isConnected != true {
            disconnectInternal(userInitiated: false)
            state = .disconnected("切到后台后连接已中断")
        }
    }

    // MARK: 终端输入与窗口尺寸

    func sendBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        outboundContinuation?.yield(.bytes(bytes))
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        sendBytes(Array(text.utf8))
    }

    func updateTerminalSize(cols: Int, rows: Int) {
        let safeCols = max(20, cols)
        let safeRows = max(8, rows)
        guard safeCols != currentCols || safeRows != currentRows else { return }
        currentCols = safeCols
        currentRows = safeRows
        outboundContinuation?.yield(.resize(cols: safeCols, rows: safeRows))
    }

    // MARK: 核心连接与 PTY 循环

    private func disconnectInternal(userInitiated: Bool) {
        userClosed = userInitiated
        outboundContinuation?.finish()
        outboundContinuation = nil
        runnerTask?.cancel()
        runnerTask = nil
        let clientToClose = activeClient
        activeClient = nil
        if let clientToClose {
            Task.detached { try? await clientToClose.close() }
        }
    }

    private func runConnection() async {
        let targetHost = host.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetUser = host.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetHost.isEmpty else {
            state = .failed("主机地址为空")
            return
        }
        guard !targetUser.isEmpty else {
            state = .failed("请填写登录用户名")
            return
        }

        // 1. 准备认证凭证（Keychain + 可选面容 ID 验证），确保每次握手构造全新且 Sendable 的认证对象
        let authFactory: @Sendable () -> SSHAuthenticationMethod
        switch host.authKind {
        case .password:
            let pw = runtimePassword ?? SSHStore.shared.savedPassword(for: host.id)
            guard let pw, !pw.isEmpty else {
                state = .idle
                needsPasswordPrompt = true
                return
            }
            authFactory = { .passwordBased(username: targetUser, password: pw) }

        case .key:
            guard let keyID = host.keyID, let keyRecord = SSHStore.shared.key(id: keyID) else {
                state = .failed("未选择有效的本地 SSH 密钥，请在主机设置中绑定一把密钥")
                return
            }
            if keyRecord.requireBiometrics {
                let verified = await SSHKeychain.authenticateOwner(reason: "验证身份以使用私钥「\(keyRecord.name)」连接 \(targetHost)")
                guard verified else {
                    state = .disconnected("已取消身份验证")
                    return
                }
            }
            guard let pem = SSHStore.shared.privateKeyPEM(for: keyID) else {
                state = .failed("在系统钥匙串中找不到私钥「\(keyRecord.name)」，请重新导入")
                return
            }
            let passphrase = runtimePassphrase ?? SSHStore.shared.savedPassphrase(for: keyID)
            if keyRecord.hasPassphrase && (passphrase == nil || passphrase!.isEmpty) {
                state = .idle
                needsPassphrasePrompt = true
                return
            }
            // 先预解析一次以提前发现密码错误或格式问题
            do {
                _ = try SSHKeyCodec.makeAuthMethod(
                    username: targetUser,
                    record: keyRecord,
                    privateKeyPEM: pem,
                    passphrase: passphrase
                )
            } catch {
                if keyRecord.hasPassphrase {
                    runtimePassphrase = nil
                    state = .idle
                    needsPassphrasePrompt = true
                } else {
                    state = .failed("解析私钥失败：\(error.localizedDescription)")
                }
                return
            }
            authFactory = {
                (try? SSHKeyCodec.makeAuthMethod(
                    username: targetUser,
                    record: keyRecord,
                    privateKeyPEM: pem,
                    passphrase: passphrase
                )) ?? .passwordBased(username: targetUser, password: "")
            }
        }

        // 2. 构造主机指纹校验器
        let port = host.port > 0 ? host.port : 22
        let known = SSHStore.shared.knownHost(host: targetHost, port: port)
        let validator = TOFUHostKeyValidator(host: targetHost, port: port, known: known)

        state = .connecting
        emitSystemLine("正在连接 \(targetUser)@\(targetHost):\(port)…")

        var settings = SSHClientSettings(
            host: targetHost,
            port: port,
            authenticationMethod: authFactory,
            hostKeyValidator: .custom(validator)
        )
        settings.algorithms = .all
        settings.connectTimeout = .seconds(15)

        do {
            let client = try await SSHClient.connect(to: settings)
            if Task.isCancelled {
                try? await client.close()
                return
            }
            activeClient = client
            client.onDisconnect { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, !self.userClosed else { return }
                    if self.state.isConnected {
                        self.state = .disconnected("服务器已断开连接")
                    }
                }
            }

            let ptyReq = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: currentCols,
                terminalRowHeight: currentRows,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: .init([:])
            )

            let (outboundStream, continuation) = AsyncStream<OutboundAction>.makeStream()
            self.outboundContinuation = continuation

            state = .connected
            SSHStore.shared.markConnected(host.id)

            let startup = host.startupCommand.trimmingCharacters(in: .whitespacesAndNewlines)

            try await client.withPTY(ptyReq) { inbound, outbound in
                // 串行顺序发送用户输入与终端尺寸变化（保证快打按键与转义序列严格 FIFO）
                let writerTask = Task {
                    if !startup.isEmpty {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        try? await outbound.write(ByteBuffer(string: startup + "\r"))
                    }
                    for await action in outboundStream {
                        if Task.isCancelled { break }
                        switch action {
                        case .bytes(let bytes):
                            var buf = ByteBufferAllocator().buffer(capacity: bytes.count)
                            buf.writeBytes(bytes)
                            try? await outbound.write(buf)
                        case .resize(let cols, let rows):
                            try? await outbound.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
                        }
                    }
                }
                defer { writerTask.cancel() }

                for try await chunk in inbound {
                    if Task.isCancelled { break }
                    let bytes: [UInt8]
                    switch chunk {
                    case .stdout(let buffer):
                        bytes = Array(buffer.readableBytesView)
                    case .stderr(let buffer):
                        bytes = Array(buffer.readableBytesView)
                    }
                    if !bytes.isEmpty {
                        await MainActor.run { [weak self] in
                            self?.onReceiveBytes?(bytes)
                        }
                    }
                }
            }

            // PTY 正常结束（例如用户在终端执行了 exit）
            outboundContinuation?.finish()
            outboundContinuation = nil
            try? await client.close()
            activeClient = nil
            if !userClosed {
                emitSystemLine("[会话已结束]")
                state = .disconnected("会话已结束")
            }
        } catch {
            if let challenge = validator.capturedChallenge {
                hostKeyChallenge = challenge
                state = .idle
                return
            }
            if Task.isCancelled || userClosed { return }
            let friendly = Self.friendlyError(error, authKind: host.authKind)
            emitSystemLine("[错误] \(friendly)")
            state = .failed(friendly)
        }
    }

    private func emitSystemLine(_ text: String) {
        let ansi = "\r\n\u{1B}[90m\(text)\u{1B}[0m\r\n"
        onReceiveBytes?(Array(ansi.utf8))
    }

    private static func friendlyError(_ error: Error, authKind: SSHAuthKind) -> String {
        if let sshErr = error as? SSHClientError {
            switch sshErr {
            case .allAuthenticationOptionsFailed:
                return authKind == .key
                    ? "公钥认证被拒绝：请确认对应公钥已添加到服务器的 ~/.ssh/authorized_keys"
                    : "密码认证失败：请检查用户名或密码"
            case .unsupportedPasswordAuthentication:
                return "服务器未开启密码登录，请改用 SSH 私钥认证"
            case .unsupportedPrivateKeyAuthentication:
                return "服务器不支持公钥认证"
            default:
                return "SSH 认证或会话失败（\(sshErr)）"
            }
        }
        let desc = error.localizedDescription
        let raw = String(describing: error)
        if raw.localizedCaseInsensitiveContains("timeout") || desc.localizedCaseInsensitiveContains("timeout") {
            return "连接超时：请检查服务器 IP、端口和防火墙"
        }
        if raw.localizedCaseInsensitiveContains("refused") || desc.localizedCaseInsensitiveContains("refused") {
            return "连接被拒绝：请确认目标服务器 SSH 服务已启动且端口正确"
        }
        if raw.localizedCaseInsensitiveContains("dns") || raw.localizedCaseInsensitiveContains("nodename") || raw.localizedCaseInsensitiveContains("unknownHost") {
            return "无法解析服务器域名，请检查地址和网络"
        }
        if raw.contains("NIOConnectionError") {
            return "无法连接到服务器：请检查地址、端口及 SSH 服务状态"
        }
        return desc
    }
}
