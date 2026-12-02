import SwiftTerm
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private typealias Color = SwiftUI.Color

// MARK: - 1. SSH 服务器列表页

struct SSHHostsView: View {
    @Binding var path: [Nav]
    @State private var store = SSHStore.shared
    @State private var editingHost: SSHHostProfile?
    @State private var showingNewHost = false

    var body: some View {
        List {
            if store.hosts.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "terminal")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.fg3)
                        Text("还没有保存的 SSH 服务器")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                        Text("支持本地 Keychain 保存 Ed25519 / RSA / ECDSA 私钥，独立直连任意 Linux / macOS 服务器。")
                            .font(.footnote)
                            .foregroundStyle(Theme.fg3)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                showingNewHost = true
                            } label: {
                                Label("添加服务器", systemImage: "plus")
                            }
                            .buttonStyle(PillButtonStyle(kind: .primary, compact: true))

                            Button {
                                Haptics.tap()
                                path.append(.sshKeys)
                            } label: {
                                Label("管理密钥", systemImage: "key")
                            }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section("服务器") {
                    ForEach(store.hosts) { host in
                        Button {
                            Haptics.tap()
                            path.append(.sshTerminal(host.id))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "terminal.fill")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.fg)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(host.displayTitle)
                                            .font(.system(size: 15.5, weight: .semibold))
                                            .foregroundStyle(Theme.fg)
                                            .lineLimit(1)
                                        Text(authBadgeText(host))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Theme.fg3)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.s2, in: Capsule())
                                    }
                                    Text(host.endpointLabel)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(Theme.fg3)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 6)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.deleteHost(host.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                editingHost = host
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .tint(.gray)
                        }
                        .contextMenu {
                            Button { path.append(.sshTerminal(host.id)) } label: {
                                Label("连接终端", systemImage: "terminal")
                            }
                            Button { editingHost = host } label: {
                                Label("编辑配置", systemImage: "pencil")
                            }
                            Divider()
                            Button(role: .destructive) { store.deleteHost(host.id) } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                Section("安全与凭证") {
                    NavigationLink(value: Nav.sshKeys) {
                        LabeledContent {
                            Text("\(store.keys.count) 把")
                                .foregroundStyle(Theme.fg3)
                        } label: {
                            Label("本地 SSH 密钥", systemImage: "key.fill")
                        }
                    }
                    NavigationLink(value: Nav.sshKnownHosts) {
                        LabeledContent {
                            Text("\(store.knownHosts.count) 台")
                                .foregroundStyle(Theme.fg3)
                        } label: {
                            Label("已信任指纹（known_hosts）", systemImage: "checkmark.shield")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("SSH 服务器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.tap()
                    path.append(.sshKeys)
                } label: {
                    Image(systemName: "key")
                }
                .accessibilityLabel("本地 SSH 密钥")

                Button {
                    Haptics.tap()
                    showingNewHost = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加 SSH 服务器")
            }
        }
        .sheet(isPresented: $showingNewHost) {
            SSHHostEditorSheet(existing: nil)
        }
        .sheet(item: $editingHost) { host in
            SSHHostEditorSheet(existing: host)
        }
    }

    private func authBadgeText(_ host: SSHHostProfile) -> String {
        switch host.authKind {
        case .password:
            return "密码"
        case .key:
            if let id = host.keyID, let k = store.key(id: id) {
                return k.name
            }
            return "未选密钥"
        }
    }
}

// MARK: - 2. 新建 / 编辑 SSH 服务器表单

struct SSHHostEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var appModel

    let existing: SSHHostProfile?
    @State private var store = SSHStore.shared

    @State private var name: String
    @State private var host: String
    @State private var portText: String
    @State private var username: String
    @State private var authKind: SSHAuthKind
    @State private var selectedKeyID: UUID?
    @State private var password: String
    @State private var clearSavedPassword = false
    @State private var startupCommand: String
    @State private var showingKeyGenerator = false
    @State private var showingKeyImporter = false
    @State private var error: String?

    init(existing: SSHHostProfile?) {
        self.existing = existing
        self._name = State(initialValue: existing?.name ?? "")
        self._host = State(initialValue: existing?.host ?? "")
        self._portText = State(initialValue: String(existing?.port ?? 22))
        self._username = State(initialValue: existing?.username ?? "root")
        let defaultAuth: SSHAuthKind = existing?.authKind ?? (SSHStore.shared.keys.isEmpty ? .key : .key)
        self._authKind = State(initialValue: defaultAuth)
        self._selectedKeyID = State(initialValue: existing?.keyID ?? SSHStore.shared.keys.first?.id)
        self._password = State(initialValue: "")
        self._startupCommand = State(initialValue: existing?.startupCommand ?? "")
    }

    private var hasExistingPassword: Bool {
        guard let id = existing?.id else { return false }
        return store.savedPassword(for: id) != nil && !clearSavedPassword
    }

    private var canSave: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (authKind == .password || selectedKeyID != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(Theme.danger)
                    }
                }

                Section {
                    TextField("备注名称（如 生产 VPS）", text: $name)
                    HStack {
                        TextField("主机 IP 或域名", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        if !knownFrogHosts.isEmpty {
                            Menu {
                                ForEach(knownFrogHosts, id: \.self) { item in
                                    Button("\(item.name)（\(item.host)）") {
                                        if name.isEmpty { name = item.name }
                                        host = item.host
                                    }
                                }
                            } label: {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.fg3)
                            }
                        }
                    }
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("22", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    TextField("用户名（如 root / ubuntu）", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("连接信息")
                }

                Section("认证方式") {
                    Picker("方式", selection: $authKind) {
                        ForEach(SSHAuthKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    if authKind == .key {
                        if store.keys.isEmpty {
                            Text("本机尚未保存 SSH 密钥")
                                .font(.footnote)
                                .foregroundStyle(Theme.fg3)
                        } else {
                            Picker("选择私钥", selection: $selectedKeyID) {
                                ForEach(store.keys) { key in
                                    Text("\(key.name)（\(key.algorithm.displayLabel)）").tag(Optional(key.id))
                                }
                            }
                        }

                        HStack(spacing: 12) {
                            Button {
                                Haptics.tap()
                                showingKeyGenerator = true
                            } label: {
                                Label("生成 Ed25519", systemImage: "sparkles")
                                    .font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.fg)

                            Spacer()

                            Button {
                                Haptics.tap()
                                showingKeyImporter = true
                            } label: {
                                Label("导入私钥", systemImage: "square.and.arrow.down")
                                    .font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.fg2)
                        }
                    } else {
                        SecureField(hasExistingPassword ? "已保存在钥匙串（留空保持不变）" : "登录密码（留空则连接时输入）", text: $password)
                        if hasExistingPassword {
                            Button("清除已保存密码", role: .destructive) {
                                clearSavedPassword = true
                                password = ""
                            }
                            .font(.footnote)
                        }
                    }
                }

                Section {
                    TextField("可选，例如：tmux attach || tmux", text: $startupCommand)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("登录后自动执行")
                } footer: {
                    Text("推荐搭配 tmux 使用，iOS 切后台断线后重连即可恢复原终端会话。")
                }
            }
            .navigationTitle(existing == nil ? "添加 SSH 服务器" : "编辑服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
        }
        .tint(Theme.accent)
        .sheet(isPresented: $showingKeyGenerator) {
            SSHGenerateKeySheet { created in
                selectedKeyID = created.id
            }
        }
        .sheet(isPresented: $showingKeyImporter) {
            SSHImportKeySheet { imported in
                selectedKeyID = imported.id
            }
        }
    }

    private struct FrogHostCandidate: Hashable {
        let name: String
        let host: String
    }

    private var knownFrogHosts: [FrogHostCandidate] {
        appModel.servers.compactMap { srv in
            guard let h = URL(string: srv.config.url)?.host, !h.isEmpty else { return nil }
            return FrogHostCandidate(name: srv.name, host: h)
        }
    }

    private func save() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        guard (1...65535).contains(port) else {
            error = "端口范围应为 1 – 65535"
            return
        }
        let profile = SSHHostProfile(
            id: existing?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: cleanHost,
            port: port,
            username: cleanUser,
            authKind: authKind,
            keyID: authKind == .key ? selectedKeyID : nil,
            startupCommand: startupCommand.trimmingCharacters(in: .whitespacesAndNewlines),
            lastConnectedAt: existing?.lastConnectedAt
        )
        let passwordToStore: String?
        if authKind == .key {
            passwordToStore = "" // 切到私钥时顺手清理旧密码
        } else if !password.isEmpty {
            passwordToStore = password
        } else if clearSavedPassword {
            passwordToStore = ""
        } else {
            passwordToStore = nil
        }
        store.upsertHost(profile, password: passwordToStore)
        Haptics.success()
        dismiss()
    }
}

// MARK: - 3. 本地 SSH 密钥管理页（Keychain 隔离存储）

struct SSHKeysView: View {
    @State private var store = SSHStore.shared
    @State private var showingGenerate = false
    @State private var showingImport = false
    @State private var selectedKey: SSHKeyRecord?

    var body: some View {
        List {
            if store.keys.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Theme.fg3)
                        Text("暂无本地 SSH 密钥")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                        Text("私钥保存在本机系统钥匙串（Keychain）中，仅限本设备解锁访问，绝不上传至任何服务器。")
                            .font(.footnote)
                            .foregroundStyle(Theme.fg3)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                showingGenerate = true
                            } label: {
                                Label("生成 Ed25519", systemImage: "plus")
                            }
                            .buttonStyle(PillButtonStyle(kind: .primary, compact: true))

                            Button {
                                Haptics.tap()
                                showingImport = true
                            } label: {
                                Label("导入私钥", systemImage: "square.and.arrow.down")
                            }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                }
            } else {
                Section {
                    ForEach(store.keys) { key in
                        Button {
                            Haptics.tap()
                            selectedKey = key
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: key.requireBiometrics ? "key.viewfinder" : "key.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.fg)
                                    .frame(width: 34, height: 34)
                                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(key.name)
                                            .font(.system(size: 15.5, weight: .semibold))
                                            .foregroundStyle(Theme.fg)
                                            .lineLimit(1)
                                        Text(key.algorithm.displayLabel)
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(Theme.fg3)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Theme.s2, in: Capsule())
                                    }
                                    Text(key.fingerprint)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(Theme.fg3)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer(minLength: 4)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteKey(key.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("所有私钥均存于 iOS 系统钥匙串（仅本机可用），不参与云备份。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("本地 SSH 密钥")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Haptics.tap()
                        showingGenerate = true
                    } label: {
                        Label("生成 Ed25519 密钥对", systemImage: "sparkles")
                    }
                    Button {
                        Haptics.tap()
                        showingImport = true
                    } label: {
                        Label("导入已有私钥", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showingGenerate) {
            SSHGenerateKeySheet { created in
                selectedKey = created
            }
        }
        .sheet(isPresented: $showingImport) {
            SSHImportKeySheet { imported in
                selectedKey = imported
            }
        }
        .sheet(item: $selectedKey) { key in
            SSHKeyDetailSheet(keyID: key.id)
        }
    }
}

// MARK: - 生成 Ed25519 密钥对弹窗

struct SSHGenerateKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var comment = "frog-ios"
    @State private var requireBiometrics = false

    var onGenerated: ((SSHKeyRecord) -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                Section("新建 Ed25519 密钥对") {
                    TextField("名称（如 个人主力密钥）", text: $name)
                    TextField("公钥备注（如 user@iphone）", text: $comment)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Toggle("连接前要求面容 ID / 锁屏验证", isOn: $requireBiometrics)
                } footer: {
                    Text("生成后请复制公钥内容并追加到服务器的 ~/.ssh/authorized_keys。")
                }
            }
            .navigationTitle("生成 Ed25519 密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("生成") {
                        let created = SSHStore.shared.generateEd25519Key(
                            name: name,
                            comment: comment,
                            requireBiometrics: requireBiometrics
                        )
                        Haptics.success()
                        dismiss()
                        onGenerated?(created)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
        .tint(Theme.accent)
    }
}

// MARK: - 导入已有私钥弹窗（剪贴板粘贴或系统文件选择 + 可选 Passphrase）

struct SSHImportKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var pemText = ""
    @State private var passphrase = ""
    @State private var savePassphrase = true
    @State private var requireBiometrics = false
    @State private var pickingFile = false
    @State private var error: String?

    var onImported: ((SSHKeyRecord) -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(Theme.danger)
                    }
                }

                Section("名称") {
                    TextField("备注名称（如 id_ed25519）", text: $name)
                }

                Section {
                    HStack {
                        Button {
                            Haptics.tap()
                            pickingFile = true
                        } label: {
                            Label("从文件选择", systemImage: "folder")
                                .font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.fg)

                        Spacer()

                        Button {
                            Haptics.tap()
                            if let clip = UIPasteboard.general.string {
                                pemText = clip
                            }
                        } label: {
                            Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                                .font(.footnote.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.fg2)
                    }

                    TextEditor(text: $pemText)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 140)
                } header: {
                    Text("私钥内容（OpenSSH / PEM）")
                } footer: {
                    Text("支持 OpenSSH 格式 Ed25519、RSA（含加密私钥）以及 PEM 格式 ECDSA 私钥。")
                }

                Section("加密私钥密码（如无留空）") {
                    SecureField("Passphrase（可选）", text: $passphrase)
                    if !passphrase.isEmpty {
                        Toggle("记住密码到系统钥匙串", isOn: $savePassphrase)
                    }
                    Toggle("连接前要求面容 ID / 锁屏验证", isOn: $requireBiometrics)
                }
            }
            .navigationTitle("导入 SSH 私钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { importNow() }
                        .fontWeight(.semibold)
                        .disabled(pemText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tint(Theme.accent)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.data, .text, .item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let str = String(data: data, encoding: .utf8) {
                    pemText = str
                    if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                    error = nil
                } else {
                    error = "无法读取该私钥文件内容"
                }
            case .failure(let err):
                error = err.localizedDescription
            }
        }
    }

    private func importNow() {
        error = nil
        do {
            let record = try SSHStore.shared.importPrivateKey(
                name: name,
                rawPEM: pemText,
                passphrase: passphrase.isEmpty ? nil : passphrase,
                savePassphrase: savePassphrase,
                requireBiometrics: requireBiometrics
            )
            Haptics.success()
            dismiss()
            onImported?(record)
        } catch {
            self.error = error.localizedDescription
            Haptics.error()
        }
    }
}

// MARK: - 密钥详情（复制公钥 / 一键复制 authorized_keys 追加命令 / 面容 ID 解锁查看私钥）

struct SSHKeyDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let keyID: UUID
    @State private var store = SSHStore.shared
    @State private var revealedPrivateKey: String?
    @State private var copiedHint: String?

    private var record: SSHKeyRecord? { store.key(id: keyID) }

    var body: some View {
        NavigationStack {
            if let record {
                Form {
                    Section("基本信息") {
                        LabeledContent("名称", value: record.name)
                        LabeledContent("算法", value: record.algorithm.displayLabel)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SHA256 指纹").font(.caption).foregroundStyle(Theme.fg3)
                            Text(record.fingerprint)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.fg)
                                .textSelection(.enabled)
                        }
                    }

                    Section {
                        Text(record.publicKey)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.fg2)
                            .textSelection(.enabled)

                        Button {
                            UIPasteboard.general.string = record.publicKey
                            Haptics.success()
                            showCopied("已复制公钥")
                        } label: {
                            Label("复制公钥", systemImage: "doc.on.doc")
                        }

                        Button {
                            let safe = record.publicKey.replacingOccurrences(of: "'", with: "'\\''")
                            UIPasteboard.general.string = "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(safe)' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
                            Haptics.success()
                            showCopied("已复制服务器授权命令")
                        } label: {
                            Label("复制追加到 authorized_keys 的命令", systemImage: "terminal")
                        }
                    } header: {
                        Text("公钥（添加到服务器）")
                    }

                    Section("安全保护") {
                        Toggle("连接前要求面容 ID / 锁屏验证", isOn: Binding(
                            get: { record.requireBiometrics },
                            set: { store.updateKeyBiometrics(id: record.id, required: $0) }
                        ))

                        if let priv = revealedPrivateKey {
                            Text(priv)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.fg2)
                                .textSelection(.enabled)
                            Button("复制私钥（请谨慎保管）") {
                                UIPasteboard.general.string = priv
                                Haptics.tap()
                                showCopied("已复制私钥")
                            }
                            Button("隐藏私钥") { revealedPrivateKey = nil }
                        } else {
                            Button {
                                Task {
                                    let ok = await SSHKeychain.authenticateOwner(reason: "验证身份以查看本机 SSH 私钥")
                                    if ok {
                                        revealedPrivateKey = store.privateKeyPEM(for: record.id)
                                    }
                                }
                            } label: {
                                Label("验证身份并查看私钥", systemImage: "faceid")
                            }
                        }
                    }

                    Section {
                        Button("删除此密钥", role: .destructive) {
                            store.deleteKey(record.id)
                            dismiss()
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if let copiedHint {
                        Text(copiedHint)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .glassControl(shape: .capsule, elevated: true)
                            .padding(.top, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .navigationTitle(record.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
        }
        .tint(Theme.accent)
    }

    private func showCopied(_ msg: String) {
        withAnimation(.snappy(duration: 0.2)) { copiedHint = msg }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            withAnimation(.easeOut(duration: 0.2)) { copiedHint = nil }
        }
    }
}

// MARK: - 4. 已信任服务器指纹（known_hosts）管理页

struct SSHKnownHostsView: View {
    @State private var store = SSHStore.shared

    var body: some View {
        List {
            if store.knownHosts.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(Theme.fg4)
                        Text("暂无已信任的服务器指纹")
                            .font(.subheadline)
                            .foregroundStyle(Theme.fg3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
            } else {
                Section {
                    ForEach(store.knownHosts) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.hostDisplay)
                                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.fg)
                                Spacer()
                                Text(item.algorithm)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.fg3)
                            }
                            Text(item.fingerprint)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.vertical, 3)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.deleteKnownHost(item.id)
                            } label: {
                                Label("移除信任", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("若目标服务器重装系统导致指纹变化，可左滑移除旧记录或在重新连接时确认更新。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("已信任指纹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.knownHosts.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        store.clearKnownHosts()
                    }
                }
            }
        }
    }
}

// MARK: - 5. 原生交互式 SSH 终端页（SwiftTerm + 粘滞 Ctrl 快捷栏 + 断线重连 + 防息屏 + 指纹确认）

struct SSHTerminalView: View {
    @Environment(\.scenePhase) private var scenePhase
    let hostID: UUID
    @Binding var path: [Nav]

    @AppStorage(Prefs.sshFontSize) private var fontSize: Double = 13.0
    @AppStorage(Prefs.sshKeepAwake) private var keepAwake: Bool = true

    @State private var session: SSHTerminalSession
    @State private var ctrlArmed = false
    @State private var controller = SwiftTermController()
    @State private var runtimeSecret = ""
    @State private var rememberSecret = true
    @State private var toastText: String?

    private let terminalBG = Color(uiColor: UIColor(hex: 0x0D0D0F))

    init(hostID: UUID, path: Binding<[Nav]>) {
        self.hostID = hostID
        self._path = path
        let profile = SSHStore.shared.host(id: hostID) ?? SSHHostProfile(
            id: hostID, name: "SSH", host: "", port: 22, username: "root", authKind: .key, keyID: nil, startupCommand: "", lastConnectedAt: nil
        )
        self._session = State(initialValue: SSHTerminalSession(host: profile))
    }

    var body: some View {
        ZStack {
            terminalBG.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                statusBanner
                SwiftTermRepresentable(
                    session: session,
                    controller: controller,
                    fontSize: $fontSize,
                    ctrlArmed: $ctrlArmed
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                quickKeyAccessoryBar
            }

            if let toastText {
                VStack {
                    Text(toastText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: UIColor(hex: 0x26262A)), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6))
                        .padding(.top, 60)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            if session.state == .idle {
                session.connect()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.disconnect()
        }
        .onChange(of: keepAwake) { _, val in
            UIApplication.shared.isIdleTimerDisabled = val
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                UIApplication.shared.isIdleTimerDisabled = keepAwake
                session.checkConnectionAfterResume()
            } else {
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        .sheet(item: $session.hostKeyChallenge) { challenge in
            SSHHostKeyChallengeSheet(
                challenge: challenge,
                onTrust: { session.acceptHostKeyChallenge() },
                onCancel: { session.rejectHostKeyChallenge() }
            )
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $session.needsPasswordPrompt) {
            SSHSecretPromptSheet(
                title: "输入登录密码",
                subtitle: session.host.endpointLabel,
                placeholder: "服务器登录密码",
                rememberLabel: "保存到系统钥匙串",
                secret: $runtimeSecret,
                remember: $rememberSecret,
                onSubmit: {
                    let s = runtimeSecret
                    runtimeSecret = ""
                    session.submitRuntimePassword(s, rememberInKeychain: rememberSecret)
                },
                onCancel: {
                    runtimeSecret = ""
                    session.state = .disconnected("已取消登录")
                }
            )
        }
        .sheet(isPresented: $session.needsPassphrasePrompt) {
            SSHSecretPromptSheet(
                title: "解锁加密私钥",
                subtitle: "请输入私钥 Passphrase",
                placeholder: "私钥密码",
                rememberLabel: "记住密码到系统钥匙串",
                secret: $runtimeSecret,
                remember: $rememberSecret,
                onSubmit: {
                    let s = runtimeSecret
                    runtimeSecret = ""
                    session.submitRuntimePassphrase(s, rememberInKeychain: rememberSecret)
                },
                onCancel: {
                    runtimeSecret = ""
                    session.state = .disconnected("已取消解锁私钥")
                }
            )
        }
    }

    // MARK: 极简终端顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.tap()
                session.disconnect()
                if !path.isEmpty { path.removeLast() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.host.displayTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(session.host.endpointLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                if let text = UIPasteboard.general.string, !text.isEmpty {
                    session.sendText(text)
                    showToast("已粘贴")
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("粘贴")

            Menu {
                Button {
                    if let copied = controller.copySelectionOrVisible() {
                        UIPasteboard.general.string = copied
                        Haptics.success()
                        showToast("已复制终端文本")
                    } else {
                        showToast("终端暂无可复制内容")
                    }
                } label: {
                    Label("复制选中 / 当前屏幕", systemImage: "doc.on.doc")
                }

                Divider()

                Button {
                    fontSize = min(22, fontSize + 1)
                } label: {
                    Label("放大字号（\(Int(fontSize))pt）", systemImage: "textformat.size.larger")
                }
                Button {
                    fontSize = max(9, fontSize - 1)
                } label: {
                    Label("缩小字号（\(Int(fontSize))pt）", systemImage: "textformat.size.smaller")
                }

                Divider()

                Button {
                    keepAwake.toggle()
                    showToast(keepAwake ? "已开启终端防息屏" : "已关闭防息屏")
                } label: {
                    Label(keepAwake ? "屏幕常亮（已开启）" : "开启屏幕常亮", systemImage: keepAwake ? "sun.max.fill" : "sun.max")
                }

                Button {
                    session.sendBytes([0x0C]) // Ctrl+L
                } label: {
                    Label("清屏（Ctrl+L）", systemImage: "sparkles")
                }

                Divider()

                Button {
                    session.connect()
                } label: {
                    Label("重新连接", systemImage: "arrow.clockwise")
                }

                if session.state.isConnected {
                    Button(role: .destructive) {
                        session.disconnect()
                    } label: {
                        Label("断开连接", systemImage: "xmark.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("终端菜单")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(uiColor: UIColor(hex: 0x141417)))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }

    private var statusDotColor: Color {
        switch session.state {
        case .connected: return Theme.statusOnline
        case .connecting: return Theme.warnDot
        case .failed: return Theme.danger
        case .idle, .disconnected: return Color.white.opacity(0.35)
        }
    }

    // MARK: 断线 / 连接状态横幅（一键重连）

    @ViewBuilder
    private var statusBanner: some View {
        switch session.state {
        case .connecting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).tint(.white)
                Text("正在建立加密 SSH 连接…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.75))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(uiColor: UIColor(hex: 0x1D1D22)))

        case .disconnected(let reason):
            HStack(spacing: 10) {
                Image(systemName: "bolt.slash")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.65))
                Text(reason ?? "连接已断开")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                Button("重新连接") {
                    Haptics.tap()
                    session.connect()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Color.white, in: Capsule())
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(uiColor: UIColor(hex: 0x1E1E22)))

        case .failed(let msg):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.danger)
                Text(msg)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(2)
                Spacer()
                Button("重试") {
                    Haptics.tap()
                    session.connect()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Color.white, in: Capsule())
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(uiColor: UIColor(hex: 0x2B191B)))

        case .idle, .connected:
            EmptyView()
        }
    }

    // MARK: 移动端快捷按键栏（Esc / Tab / 粘滞 Ctrl / Ctrl+C / 方向键 / 常用符号 / 收起键盘）

    private var quickKeyAccessoryBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    keyCap("ESC") { sendRaw([0x1B]) }
                    keyCap("TAB") { sendRaw([0x09]) }
                    keyCap("CTRL", active: ctrlArmed) {
                        Haptics.tap()
                        ctrlArmed.toggle()
                        controller.setControlModifier(ctrlArmed)
                    }
                    keyCap("^C") { sendRaw([0x03]) }
                    keyCap("^D") { sendRaw([0x04]) }

                    keyDivider

                    keyIcon("arrow.up") { sendRaw([0x1B, 0x5B, 0x41]) }
                    keyIcon("arrow.down") { sendRaw([0x1B, 0x5B, 0x42]) }
                    keyIcon("arrow.left") { sendRaw([0x1B, 0x5B, 0x44]) }
                    keyIcon("arrow.right") { sendRaw([0x1B, 0x5B, 0x43]) }

                    keyDivider

                    keyCap("|") { sendChar("|") }
                    keyCap("/") { sendChar("/") }
                    keyCap("~") { sendChar("~") }
                    keyCap("-") { sendChar("-") }
                    keyCap("_") { sendChar("_") }
                    keyCap("HOME") { sendRaw([0x1B, 0x5B, 0x48]) }
                    keyCap("END") { sendRaw([0x1B, 0x5B, 0x46]) }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }

            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 0.5, height: 24)

            Button {
                Haptics.tap()
                controller.toggleKeyboard()
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(width: 42, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换键盘")
        }
        .background(Color(uiColor: UIColor(hex: 0x18181C)))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 0.5)
        }
    }

    private var keyDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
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

    private func sendChar(_ ch: String) {
        Haptics.tap()
        if ctrlArmed, let ascii = ch.utf8.first {
            ctrlArmed = false
            controller.setControlModifier(false)
            session.sendBytes([ascii & 0x1F])
        } else {
            session.sendText(ch)
        }
    }

    private func showToast(_ msg: String) {
        withAnimation(.snappy(duration: 0.18)) { toastText = msg }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeOut(duration: 0.2)) { toastText = nil }
        }
    }
}

// MARK: - SwiftTerm UIKit 桥接（含防双工具栏、双指捏合缩放字号、粘滞 Ctrl 联动）

@MainActor
final class SwiftTermController {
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

private struct SwiftTermRepresentable: UIViewRepresentable {
    let session: SSHTerminalSession
    let controller: SwiftTermController
    @Binding var fontSize: Double
    @Binding var ctrlArmed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, fontSize: $fontSize, ctrlArmed: $ctrlArmed)
    }

    func makeUIView(context: Context) -> TerminalView {
        let tv = TerminalView(frame: .zero)
        tv.terminalDelegate = context.coordinator
        // 关闭 SwiftTerm 自带的 inputAccessoryView，统一由外层黑白灰快捷栏接管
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
        let session: SSHTerminalSession
        var fontSize: Binding<Double>
        var ctrlArmed: Binding<Bool>
        private var pinchStartSize: CGFloat = 13

        init(session: SSHTerminalSession, fontSize: Binding<Double>, ctrlArmed: Binding<Bool>) {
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
            session.updateTerminalSize(cols: t.cols, rows: t.rows)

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

        // MARK: TerminalViewDelegate

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            Task { @MainActor in
                session.updateTerminalSize(cols: newCols, rows: newRows)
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

// MARK: - 首次连接 / 指纹变更校验弹窗（TOFU）

private struct SSHHostKeyChallengeSheet: View {
    let challenge: SSHHostKeyChallenge
    var onTrust: () -> Void
    var onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: challenge.isKeyChanged ? "exclamationmark.shield.fill" : "checkmark.shield")
                            .font(.system(size: 28))
                            .foregroundStyle(challenge.isKeyChanged ? Theme.danger : Theme.fg)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(challenge.isKeyChanged ? "服务器指纹已变更" : "验证服务器指纹")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(Theme.fg)
                            Text(challenge.hostDisplay)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Theme.fg3)
                        }
                    }

                    Text(
                        challenge.isKeyChanged
                        ? "此服务器返回的公钥指纹与上次记录不一致。如果你刚重装了系统或更换了主机密钥，可点击下方更新信任；否则可能存在中间人劫持风险。"
                        : "首次连接此服务器，请核对服务端 SSH 公钥指纹。信任后将保存在本机 known_hosts 中。"
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(challenge.isKeyChanged ? Theme.danger : Theme.fg2)

                    VStack(alignment: .leading, spacing: 10) {
                        LabeledContent("算法") {
                            Text(challenge.algorithm).font(.system(size: 13, design: .monospaced))
                        }
                        Divider().overlay(Theme.line)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("当前指纹").font(.caption).foregroundStyle(Theme.fg3)
                            Text(challenge.fingerprint)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(Theme.fg)
                                .textSelection(.enabled)
                        }
                        if let prev = challenge.previousFingerprint {
                            Divider().overlay(Theme.line)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("上次已信任指纹").font(.caption).foregroundStyle(Theme.fg3)
                                Text(prev)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Theme.fg4)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(14)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(spacing: 10) {
                        Button {
                            Haptics.tap()
                            onTrust()
                        } label: {
                            Text(challenge.isKeyChanged ? "更新指纹并连接" : "信任并连接")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(kind: challenge.isKeyChanged ? .danger : .primary))

                        Button {
                            Haptics.tap()
                            onCancel()
                        } label: {
                            Text("取消")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary))
                    }
                }
                .padding(20)
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 连接时临时密码 / 私钥 Passphrase 输入弹窗

private struct SSHSecretPromptSheet: View {
    let title: String
    let subtitle: String
    let placeholder: String
    let rememberLabel: String
    @Binding var secret: String
    @Binding var remember: Bool
    var onSubmit: () -> Void
    var onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(placeholder, text: $secret)
                        .submitLabel(.go)
                        .onSubmit {
                            if !secret.isEmpty { onSubmit() }
                        }
                    Toggle(rememberLabel, isOn: $remember)
                } header: {
                    Text(subtitle)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("连接") { onSubmit() }
                        .fontWeight(.semibold)
                        .disabled(secret.isEmpty)
                }
            }
        }
        .presentationDetents([.height(260)])
        .tint(Theme.accent)
    }
}
