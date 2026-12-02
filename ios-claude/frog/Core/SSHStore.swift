import Citadel
import CryptoKit
import Foundation
import LocalAuthentication
import NIO
import NIOSSH
import Observation
import Security

// MARK: - SSH 数据模型

enum SSHKeyAlgorithm: String, Codable, Hashable {
    case ed25519 = "ssh-ed25519"
    case rsa = "ssh-rsa"
    case ecdsaP256 = "ecdsa-sha2-nistp256"
    case ecdsaP384 = "ecdsa-sha2-nistp384"
    case ecdsaP521 = "ecdsa-sha2-nistp521"

    var displayLabel: String {
        switch self {
        case .ed25519: return "ED25519"
        case .rsa: return "RSA"
        case .ecdsaP256: return "ECDSA P-256"
        case .ecdsaP384: return "ECDSA P-384"
        case .ecdsaP521: return "ECDSA P-521"
        }
    }
}

struct SSHKeyRecord: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var algorithm: SSHKeyAlgorithm
    var publicKey: String
    var fingerprint: String
    var hasPassphrase: Bool
    var requireBiometrics: Bool
    var createdAt: Date
}

enum SSHAuthKind: String, Codable, Hashable, CaseIterable {
    case key = "私钥"
    case password = "密码"
}

struct SSHHostProfile: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    var authKind: SSHAuthKind
    var keyID: UUID?
    var startupCommand: String
    var lastConnectedAt: Date?

    var displayTitle: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? host : trimmed
    }

    var endpointLabel: String {
        port == 22 ? "\(username)@\(host)" : "\(username)@\(host):\(port)"
    }
}

struct SSHKnownHost: Codable, Identifiable, Hashable {
    var host: String
    var port: Int
    var algorithm: String
    var openSSHPublicKey: String
    var fingerprint: String
    var trustedAt: Date

    var id: String { "\(host.lowercased()):\(port)" }

    var hostDisplay: String {
        port == 22 ? host : "[\(host)]:\(port)"
    }
}

// MARK: - 系统钥匙串封装（私钥、私钥密码、主机密码全部隔离存储，不落普通缓存文件）

enum SSHKeychain {
    private static let service = "io.github.llc370219.frogbot.ssh"

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func privateKeyAccount(_ id: UUID) -> String { "ssh.privkey.\(id.uuidString)" }
    static func passphraseAccount(_ id: UUID) -> String { "ssh.passphrase.\(id.uuidString)" }
    static func hostPasswordAccount(_ id: UUID) -> String { "ssh.hostpw.\(id.uuidString)" }

    /// 使用面容 ID / 触控 ID 或设备锁屏密码确认操作（如未设置锁屏则优雅降级）
    static func authenticateOwner(reason: String) async -> Bool {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return true
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
                continuation.resume(returning: ok)
            }
        }
    }
}

// MARK: - SSH 密钥生成、解析与 OpenSSH 指纹计算

enum SSHKeyCodecError: LocalizedError {
    case emptyInput
    case invalidFormat(String)
    case passphraseRequired
    case wrongPassphrase
    case unsupportedAlgorithm(String)

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "请输入或选择私钥内容"
        case .invalidFormat(let detail):
            return "私钥格式无效：\(detail)"
        case .passphraseRequired:
            return "该私钥已加密，请输入私钥密码（Passphrase）"
        case .wrongPassphrase:
            return "私钥密码不正确或私钥内容已损坏"
        case .unsupportedAlgorithm(let name):
            return "暂不支持的密钥算法（\(name)），建议使用 OpenSSH Ed25519、RSA 或 PEM ECDSA 密钥"
        }
    }
}

enum SSHKeyCodec {
    struct ParsedKey {
        let algorithm: SSHKeyAlgorithm
        let normalizedPrivateKey: String
        let publicKey: String
        let fingerprint: String
        let isEncrypted: Bool
    }

    /// 计算任意 SSH wire-format 公钥二进制块的 SHA256 指纹（与 `ssh-keygen -lf` 完全一致）
    static func sha256Fingerprint(ofBlob blob: Data) -> String {
        let digest = SHA256.hash(data: blob)
        let b64 = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(b64)"
    }

    /// 从 `NIOSSHPublicKey` 提取标准 OpenSSH 公钥字符串、算法名和 SHA256 指纹
    static func hostKeyInfo(_ hostKey: NIOSSHPublicKey) -> (algorithm: String, openSSH: String, fingerprint: String) {
        let openSSH = String(openSSHPublicKey: hostKey)
        let parts = openSSH.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        let alg = parts.first.map(String.init) ?? "unknown"
        if parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) {
            return (alg, openSSH, sha256Fingerprint(ofBlob: blob))
        }
        return (alg, openSSH, sha256Fingerprint(ofBlob: Data(openSSH.utf8)))
    }

    /// 一键在手机本地生成 Ed25519 密钥对（私钥输出标准 OpenSSH 格式，公钥可直接粘贴至 authorized_keys）
    static func generateEd25519(comment: String) -> (privateKeyPEM: String, publicKey: String, fingerprint: String) {
        let cleanComment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveComment = cleanComment.isEmpty ? "frog-ios" : cleanComment
        let priv = Curve25519.Signing.PrivateKey()
        let pem = priv.makeSSHRepresentation(comment: effectiveComment)
        let blob = ed25519PublicKeyBlob(priv.publicKey.rawRepresentation)
        let pub = "ssh-ed25519 \(blob.base64EncodedString()) \(effectiveComment)"
        let fp = sha256Fingerprint(ofBlob: blob)
        return (pem, pub, fp)
    }

    /// 验证并解析导入的私钥（支持 OpenSSH Ed25519/RSA 含加密私钥，以及标准 PEM ECDSA P-256/P-384/P-521）
    static func parsePrivateKey(_ raw: String, passphrase: String?, comment: String = "") throws -> ParsedKey {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { throw SSHKeyCodecError.emptyInput }

        let passData: Data? = {
            guard let p = passphrase, !p.isEmpty else { return nil }
            return Data(p.utf8)
        }()

        // 1. 标准 OpenSSH 私钥（-----BEGIN OPENSSH PRIVATE KEY-----）
        if normalized.contains("-----BEGIN OPENSSH PRIVATE KEY-----") {
            let cleanBlock = extractPEMBlock(from: normalized, header: "-----BEGIN OPENSSH PRIVATE KEY-----", footer: "-----END OPENSSH PRIVATE KEY-----")
            let headerInfo = try inspectOpenSSHContainer(cleanBlock)
            let isEncrypted = headerInfo.cipher != "none"
            if isEncrypted && passData == nil {
                throw SSHKeyCodecError.passphraseRequired
            }

            switch headerInfo.keyType {
            case "ssh-ed25519":
                let priv: Curve25519.Signing.PrivateKey
                do {
                    priv = try Curve25519.Signing.PrivateKey(sshEd25519: cleanBlock, decryptionKey: passData)
                } catch {
                    throw isEncrypted ? SSHKeyCodecError.wrongPassphrase : SSHKeyCodecError.invalidFormat("无法解析 Ed25519 私钥")
                }
                let blob = ed25519PublicKeyBlob(priv.publicKey.rawRepresentation)
                let suffix = comment.isEmpty ? "" : " \(comment)"
                return ParsedKey(
                    algorithm: .ed25519,
                    normalizedPrivateKey: cleanBlock,
                    publicKey: "ssh-ed25519 \(blob.base64EncodedString())\(suffix)",
                    fingerprint: sha256Fingerprint(ofBlob: blob),
                    isEncrypted: isEncrypted
                )

            case "ssh-rsa":
                do {
                    _ = try Insecure.RSA.PrivateKey(sshRsa: cleanBlock, decryptionKey: passData)
                } catch {
                    throw isEncrypted ? SSHKeyCodecError.wrongPassphrase : SSHKeyCodecError.invalidFormat("无法解析 RSA 私钥")
                }
                let suffix = comment.isEmpty ? "" : " \(comment)"
                return ParsedKey(
                    algorithm: .rsa,
                    normalizedPrivateKey: cleanBlock,
                    publicKey: "ssh-rsa \(headerInfo.publicKeyBlob.base64EncodedString())\(suffix)",
                    fingerprint: sha256Fingerprint(ofBlob: headerInfo.publicKeyBlob),
                    isEncrypted: isEncrypted
                )

            default:
                throw SSHKeyCodecError.unsupportedAlgorithm(headerInfo.keyType)
            }
        }

        // 2. PKCS#8 / SEC1 ECDSA PEM（-----BEGIN PRIVATE KEY----- / -----BEGIN EC PRIVATE KEY-----）
        if normalized.contains("-----BEGIN PRIVATE KEY-----") || normalized.contains("-----BEGIN EC PRIVATE KEY-----") {
            if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: normalized) {
                let blob = ecdsaPublicKeyBlob(alg: "ecdsa-sha2-nistp256", curve: "nistp256", x963: p256.publicKey.x963Representation)
                let suffix = comment.isEmpty ? "" : " \(comment)"
                return ParsedKey(
                    algorithm: .ecdsaP256,
                    normalizedPrivateKey: normalized,
                    publicKey: "ecdsa-sha2-nistp256 \(blob.base64EncodedString())\(suffix)",
                    fingerprint: sha256Fingerprint(ofBlob: blob),
                    isEncrypted: false
                )
            }
            if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: normalized) {
                let blob = ecdsaPublicKeyBlob(alg: "ecdsa-sha2-nistp384", curve: "nistp384", x963: p384.publicKey.x963Representation)
                let suffix = comment.isEmpty ? "" : " \(comment)"
                return ParsedKey(
                    algorithm: .ecdsaP384,
                    normalizedPrivateKey: normalized,
                    publicKey: "ecdsa-sha2-nistp384 \(blob.base64EncodedString())\(suffix)",
                    fingerprint: sha256Fingerprint(ofBlob: blob),
                    isEncrypted: false
                )
            }
            if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: normalized) {
                let blob = ecdsaPublicKeyBlob(alg: "ecdsa-sha2-nistp521", curve: "nistp521", x963: p521.publicKey.x963Representation)
                let suffix = comment.isEmpty ? "" : " \(comment)"
                return ParsedKey(
                    algorithm: .ecdsaP521,
                    normalizedPrivateKey: normalized,
                    publicKey: "ecdsa-sha2-nistp521 \(blob.base64EncodedString())\(suffix)",
                    fingerprint: sha256Fingerprint(ofBlob: blob),
                    isEncrypted: false
                )
            }
        }

        if normalized.contains("-----BEGIN RSA PRIVATE KEY-----") {
            throw SSHKeyCodecError.invalidFormat("检测到旧版 PEM RSA 格式，请在电脑执行 ssh-keygen -p -o -f <密钥> 转为 OpenSSH 格式后再导入")
        }

        throw SSHKeyCodecError.invalidFormat("仅支持 OpenSSH 私钥（Ed25519 / RSA）或 PEM ECDSA 私钥")
    }

    /// 构造 Citadel 认证对象（运行时临时解密，不落盘）
    static func makeAuthMethod(
        username: String,
        record: SSHKeyRecord,
        privateKeyPEM: String,
        passphrase: String?
    ) throws -> SSHAuthenticationMethod {
        let passData: Data? = {
            guard let p = passphrase, !p.isEmpty else { return nil }
            return Data(p.utf8)
        }()
        switch record.algorithm {
        case .ed25519:
            let key = try Curve25519.Signing.PrivateKey(sshEd25519: privateKeyPEM, decryptionKey: passData)
            return .ed25519(username: username, privateKey: key)
        case .rsa:
            let key = try Insecure.RSA.PrivateKey(sshRsa: privateKeyPEM, decryptionKey: passData)
            return .rsa(username: username, privateKey: key)
        case .ecdsaP256:
            let key = try P256.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
            return .p256(username: username, privateKey: key)
        case .ecdsaP384:
            let key = try P384.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
            return .p384(username: username, privateKey: key)
        case .ecdsaP521:
            let key = try P521.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
            return .p521(username: username, privateKey: key)
        }
    }

    // MARK: 内部 SSH 二进制编解码辅助

    private static func appendSSHString(_ bytes: Data, to out: inout Data) {
        var len = UInt32(bytes.count).bigEndian
        out.append(Data(bytes: &len, count: 4))
        out.append(bytes)
    }

    private static func ed25519PublicKeyBlob(_ rawPublicKey: Data) -> Data {
        var blob = Data()
        appendSSHString(Data("ssh-ed25519".utf8), to: &blob)
        appendSSHString(rawPublicKey, to: &blob)
        return blob
    }

    private static func ecdsaPublicKeyBlob(alg: String, curve: String, x963: Data) -> Data {
        var blob = Data()
        appendSSHString(Data(alg.utf8), to: &blob)
        appendSSHString(Data(curve.utf8), to: &blob)
        appendSSHString(x963, to: &blob)
        return blob
    }

    private static func extractPEMBlock(from text: String, header: String, footer: String) -> String {
        guard let start = text.range(of: header), let end = text.range(of: footer), start.lowerBound < end.upperBound else {
            return text
        }
        return String(text[start.lowerBound..<end.upperBound])
    }

    private struct OpenSSHHeaderInfo {
        let cipher: String
        let keyType: String
        let publicKeyBlob: Data
    }

    private static func inspectOpenSSHContainer(_ pem: String) throws -> OpenSSHHeaderInfo {
        let body = pem
            .replacingOccurrences(of: "-----BEGIN OPENSSH PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END OPENSSH PRIVATE KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let data = Data(base64Encoded: body) else {
            throw SSHKeyCodecError.invalidFormat("Base64 内容无效")
        }
        let magic = Data("openssh-key-v1\0".utf8)
        guard data.starts(with: magic) else {
            throw SSHKeyCodecError.invalidFormat("缺少 openssh-key-v1 文件头")
        }
        var offset = magic.count

        func readBytes() -> Data? {
            guard offset + 4 <= data.count else { return nil }
            let n = Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
            offset += 4
            guard n >= 0, offset + n <= data.count else { return nil }
            let slice = data.subdata(in: offset..<(offset + n))
            offset += n
            return slice
        }

        guard let cipherData = readBytes(),
              let cipher = String(data: cipherData, encoding: .utf8),
              readBytes() != nil, // kdf
              readBytes() != nil, // kdf options
              offset + 4 <= data.count else {
            throw SSHKeyCodecError.invalidFormat("密钥头结构不完整")
        }
        let numKeys = Int(data[offset]) << 24 | Int(data[offset + 1]) << 16 | Int(data[offset + 2]) << 8 | Int(data[offset + 3])
        offset += 4
        guard numKeys == 1, let pubBlob = readBytes() else {
            throw SSHKeyCodecError.invalidFormat("仅支持单密钥 OpenSSH 文件")
        }
        var pubOffset = 0
        guard pubBlob.count >= 4 else { throw SSHKeyCodecError.invalidFormat("公钥段异常") }
        let algLen = Int(pubBlob[0]) << 24 | Int(pubBlob[1]) << 16 | Int(pubBlob[2]) << 8 | Int(pubBlob[3])
        pubOffset += 4
        guard pubOffset + algLen <= pubBlob.count,
              let keyType = String(data: pubBlob.subdata(in: pubOffset..<(pubOffset + algLen)), encoding: .utf8) else {
            throw SSHKeyCodecError.invalidFormat("无法识别公钥算法类型")
        }
        return OpenSSHHeaderInfo(cipher: cipher, keyType: keyType, publicKeyBlob: pubBlob)
    }
}

// MARK: - SSH 本地存储管理器（主机列表 / 密钥元数据 / known_hosts）

@MainActor
@Observable
final class SSHStore {
    static let shared = SSHStore()

    var hosts: [SSHHostProfile] = []
    var keys: [SSHKeyRecord] = []
    var knownHosts: [SSHKnownHost] = []

    private struct DiskState: Codable {
        var hosts: [SSHHostProfile]
        var keys: [SSHKeyRecord]
        var knownHosts: [SSHKnownHost]
    }

    private var stateURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FrogBotClaude", isDirectory: true)
            .appendingPathComponent("ssh", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? decoder.decode(DiskState.self, from: data) else { return }
        self.hosts = state.hosts
        self.keys = state.keys
        self.knownHosts = state.knownHosts
    }

    private func save() {
        let state = DiskState(hosts: hosts, keys: keys, knownHosts: knownHosts)
        guard let data = try? encoder.encode(state) else { return }
        let fm = FileManager.default
        let dir = stateURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: stateURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }

    // MARK: 主机 CRUD

    func host(id: UUID) -> SSHHostProfile? {
        hosts.first { $0.id == id }
    }

    func upsertHost(_ profile: SSHHostProfile, password: String?) {
        if let idx = hosts.firstIndex(where: { $0.id == profile.id }) {
            hosts[idx] = profile
        } else {
            hosts.insert(profile, at: 0)
        }
        if let password {
            if password.isEmpty {
                SSHKeychain.delete(account: SSHKeychain.hostPasswordAccount(profile.id))
            } else {
                SSHKeychain.set(password, account: SSHKeychain.hostPasswordAccount(profile.id))
            }
        }
        save()
    }

    func savedPassword(for hostID: UUID) -> String? {
        SSHKeychain.get(account: SSHKeychain.hostPasswordAccount(hostID))
    }

    func markConnected(_ hostID: UUID) {
        guard let idx = hosts.firstIndex(where: { $0.id == hostID }) else { return }
        hosts[idx].lastConnectedAt = Date()
        save()
    }

    func deleteHost(_ id: UUID) {
        hosts.removeAll { $0.id == id }
        SSHKeychain.delete(account: SSHKeychain.hostPasswordAccount(id))
        save()
    }

    // MARK: 密钥 CRUD

    func key(id: UUID) -> SSHKeyRecord? {
        keys.first { $0.id == id }
    }

    @discardableResult
    func generateEd25519Key(name: String, comment: String, requireBiometrics: Bool) -> SSHKeyRecord {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let generated = SSHKeyCodec.generateEd25519(comment: comment.isEmpty ? (cleanName.isEmpty ? "frog-ios" : cleanName) : comment)
        let record = SSHKeyRecord(
            id: UUID(),
            name: cleanName.isEmpty ? "Ed25519 密钥" : cleanName,
            algorithm: .ed25519,
            publicKey: generated.publicKey,
            fingerprint: generated.fingerprint,
            hasPassphrase: false,
            requireBiometrics: requireBiometrics,
            createdAt: Date()
        )
        SSHKeychain.set(generated.privateKeyPEM, account: SSHKeychain.privateKeyAccount(record.id))
        keys.insert(record, at: 0)
        save()
        return record
    }

    @discardableResult
    func importPrivateKey(
        name: String,
        rawPEM: String,
        passphrase: String?,
        savePassphrase: Bool,
        requireBiometrics: Bool
    ) throws -> SSHKeyRecord {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = try SSHKeyCodec.parsePrivateKey(rawPEM, passphrase: passphrase, comment: cleanName)
        let record = SSHKeyRecord(
            id: UUID(),
            name: cleanName.isEmpty ? "\(parsed.algorithm.displayLabel) 密钥" : cleanName,
            algorithm: parsed.algorithm,
            publicKey: parsed.publicKey,
            fingerprint: parsed.fingerprint,
            hasPassphrase: parsed.isEncrypted,
            requireBiometrics: requireBiometrics,
            createdAt: Date()
        )
        SSHKeychain.set(parsed.normalizedPrivateKey, account: SSHKeychain.privateKeyAccount(record.id))
        if parsed.isEncrypted, savePassphrase, let p = passphrase, !p.isEmpty {
            SSHKeychain.set(p, account: SSHKeychain.passphraseAccount(record.id))
        }
        keys.insert(record, at: 0)
        save()
        return record
    }

    func updateKeyBiometrics(id: UUID, required: Bool) {
        guard let idx = keys.firstIndex(where: { $0.id == id }) else { return }
        keys[idx].requireBiometrics = required
        save()
    }

    func privateKeyPEM(for id: UUID) -> String? {
        SSHKeychain.get(account: SSHKeychain.privateKeyAccount(id))
    }

    func savedPassphrase(for id: UUID) -> String? {
        SSHKeychain.get(account: SSHKeychain.passphraseAccount(id))
    }

    func deleteKey(_ id: UUID) {
        keys.removeAll { $0.id == id }
        SSHKeychain.delete(account: SSHKeychain.privateKeyAccount(id))
        SSHKeychain.delete(account: SSHKeychain.passphraseAccount(id))
        for i in hosts.indices where hosts[i].keyID == id {
            hosts[i].keyID = nil
        }
        save()
    }

    // MARK: known_hosts 管理

    func knownHost(host: String, port: Int) -> SSHKnownHost? {
        let key = "\(host.lowercased()):\(port)"
        return knownHosts.first { $0.id == key }
    }

    func trustHostKey(host: String, port: Int, algorithm: String, openSSHPublicKey: String, fingerprint: String) {
        let entry = SSHKnownHost(
            host: host.lowercased(),
            port: port,
            algorithm: algorithm,
            openSSHPublicKey: openSSHPublicKey,
            fingerprint: fingerprint,
            trustedAt: Date()
        )
        knownHosts.removeAll { $0.id == entry.id }
        knownHosts.insert(entry, at: 0)
        save()
    }

    func deleteKnownHost(_ id: String) {
        knownHosts.removeAll { $0.id == id }
        save()
    }

    func clearKnownHosts() {
        knownHosts.removeAll()
        save()
    }
}
