import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - macOS 原生 Coding 工作台（对齐 Windows CodingWorkspace.tsx：用户气泡 + 无边框富文本 CLI Markdown + 附件上传/拖拽/粘贴）

private struct PendingCodingUpload: Identifiable {
    let id = UUID()
    var name: String
    var size: Int
    var previewImage: NSImage?
    var uploading: Bool = true
    var error: String?
    var attachment: Attachment?
}

private enum CodingAttachmentHelper {
    static func isImageFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic"].contains(ext)
    }

    static func cleanUploadedDisplayName(_ relPath: String) -> String {
        let base = relPath.split(separator: "/").last.map(String.init) ?? relPath
        if let range = base.range(of: #"^att_[a-zA-Z0-9]+_"#, options: .regularExpression) {
            return String(base[range.upperBound...])
        }
        return base
    }

    static func splitPromptAttachments(_ raw: String) -> (paths: [String], body: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("@") else { return ([], raw) }
        let lines = trimmed.components(separatedBy: "\n")
        let firstTokens = lines[0].split(whereSeparator: \.isWhitespace).map(String.init)
        guard !firstTokens.isEmpty, firstTokens.allSatisfy({ $0.hasPrefix("@.frog-uploads/") }) else {
            return ([], raw)
        }
        let paths = firstTokens.map { String($0.dropFirst()) }
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (paths, body)
    }

    static func normFsPath(_ p: String?) -> String {
        var s = (p ?? "").replacingOccurrences(of: "\\", with: "/")
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s.lowercased()
    }
}

@MainActor
struct CodingWorkspaceView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    let selection: CodingSelection

    var body: some View {
        if let chat = model.agySession(for: selection) {
            CodingChatCanvas(server: server, chat: chat)
                .id(selection.key)
        } else {
            CodingEmptyView(server: server)
        }
    }
}

@MainActor
struct CodingEmptyView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let store = server.map { model.agyStore(for: $0) }
        VStack(spacing: 0) {
            ZStack {
                WindowDragArea()
                HStack(spacing: 8) {
                    CollapsedSidebarLeadingChrome()
                    Text("Coding 工作台")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                    if let s = server {
                        Text("· \(s.name)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                    }
                    Spacer()
                    RightSidebarToggleButton()
                }
                .padding(.horizontal, 12)
            }
            .frame(height: Theme.topBarHeight)
            .background(Theme.s1)
            Rectangle().fill(Theme.line).frame(height: 0.5)

            VStack(spacing: 14) {
                let activeAgentID = store?.activeAgentID ?? "agy"
                AgentIcon(id: activeAgentID, size: 64)
                    .opacity(0.45)

                Text(store?.activeProject?.name ?? CodingAgentMeta.displayName(activeAgentID))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.fg2)

                if let path = store?.activeProject?.path, !path.isEmpty {
                    Text(path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let error {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.danger)
                }

                HStack(spacing: 10) {
                    if let server, let store {
                        if store.defaultTargetProject != nil {
                            Button {
                                startQuickSession(server: server, store: store)
                            } label: {
                                HStack(spacing: 6) {
                                    if busy { ProgressView().controlSize(.small) }
                                    Image(systemName: "plus")
                                    Text("新建 Coding 会话")
                                }
                            }
                            .buttonStyle(PillButtonStyle(kind: .primary))
                            .disabled(busy || !server.isOnline)
                        } else {
                            Button("新建或关联项目目录…") {
                                model.sheet = .newProject(server.id)
                            }
                            .buttonStyle(PillButtonStyle(kind: .primary))
                            .disabled(!server.isOnline)
                        }
                        Button("官方 CLI 登录…") {
                            model.sheet = .cliAuth(server.id)
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary))
                        .disabled(!server.isOnline)
                    } else {
                        Button("扫描本机 Frog Bot") {
                            Task { await model.discoverLocalHost(manual: true) }
                        }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                    }
                }
                .padding(.top, 4)
            }
            .padding(36)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.canvas)
    }

    private func startQuickSession(server: ServerEntry, store: AgyStore) {
        busy = true
        error = nil
        Task {
            do {
                let s = try await store.createSession()
                model.selectCodingSession(server: server, summary: s)
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - 无气泡 Coding 实时画布

@MainActor
private struct CodingChatCanvas: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    @Bindable var chat: AgyChatSession

    @State private var sending = false
    @State private var error: String?
    @State private var showCommands = false
    @State private var pinned = true
    @State private var uploads: [PendingCodingUpload] = []
    @State private var pickingFiles = false
    @State private var dropping = false
    @State private var composerHeight: CGFloat = 22
    @State private var composerFocus = 0

    private var store: AgyStore { model.agyStore(for: server) }

    /// 解析用于 `/api/agy/projects/{id}/uploads` 的已登记项目 ID（兼容 `cwd:` 会话）。
    private var uploadProjectID: String? {
        if !chat.projectID.isEmpty && !chat.projectID.hasPrefix("cwd:") {
            return chat.projectID
        }
        let targetCwd = CodingAttachmentHelper.normFsPath(chat.cwd.isEmpty ? chat.gitRepoRoot : chat.cwd)
        guard !targetCwd.isEmpty else { return nil }
        return store.projects.first(where: { p in
            let pp = CodingAttachmentHelper.normFsPath(p.path)
            return !pp.isEmpty && (pp == targetCwd || targetCwd.hasPrefix(pp + "/"))
        })?.id
    }

    private var activeAgentID: String {
        chat.agent.isEmpty ? store.activeAgentID : chat.agent
    }

    private var activeAgentLabel: String {
        CodingAgentMeta.displayName(activeAgentID, fallback: chat.agentName.isEmpty ? nil : chat.agentName)
    }

    private var readyAttachments: [Attachment] {
        uploads.compactMap(\.attachment)
    }

    private var uploadingAny: Bool {
        uploads.contains(where: \.uploading)
    }

    private var canSend: Bool {
        (!chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !readyAttachments.isEmpty)
            && !uploadingAny
            && !sending
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Theme.line).frame(height: 0.5)

            ScrollViewReader { proxy in
                let showEmptyLogo = chat.ready && chat.messages.isEmpty && !chat.busy && chat.streaming.isEmpty && chat.liveTools.isEmpty
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if !chat.ready {
                            HStack(spacing: 8) {
                                TypingDots(size: 5)
                                Text("正在同步会话…")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.fg3)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 90)
                        }

                        ForEach(Array(chat.messages.enumerated()), id: \.element.id) { _, msg in
                            CodingTurnBlock(
                                message: msg,
                                agentID: activeAgentID,
                                agentLabel: activeAgentLabel,
                                chat: chat,
                                uploadProjectID: uploadProjectID,
                                onDownload: { relPath in downloadCodingFile(relPath) }
                            )
                        }

                        ForEach(chat.pendingPermissions) { perm in
                            MacPermCallout(perm: perm) { optID in
                                Task {
                                    do { try await chat.decide(permID: perm.id, optionID: optID) }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                        }

                        if chat.busy || !chat.streaming.isEmpty || !chat.thinking.isEmpty || !chat.liveTools.isEmpty {
                            liveStreamBlock
                        }

                        Color.clear.frame(height: 12).id("coding-bottom")
                    }
                    .frame(maxWidth: 800, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.top, 22)
                    .padding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                }
                .background {
                    let agentID = activeAgentID
                    VStack(spacing: 14) {
                        AgentIcon(id: agentID, size: 68)
                            .opacity(0.36)
                        Text(activeAgentLabel)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                        if !chat.cwd.isEmpty {
                            Text(chat.cwd)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.fg4)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .offset(y: -16)
                    .opacity(showEmptyLogo ? 1 : 0)
                    .scaleEffect(showEmptyLogo ? 1 : 0.96)
                    .animation(.easeOut(duration: 0.22), value: showEmptyLogo)
                    .allowsHitTesting(false)
                }
                .onChange(of: chat.messages.count) { scrollToBottom(proxy, animated: true) }
                .onChange(of: chat.streaming.count) { if pinned { scrollToBottom(proxy, animated: false) } }
                .onChange(of: chat.liveTools.count) { if pinned { scrollToBottom(proxy, animated: true) } }
                .onChange(of: chat.pendingPermissions.count) { scrollToBottom(proxy, animated: true) }
                .onChange(of: chat.ready) { if chat.ready { scrollToBottom(proxy, animated: false) } }
            }

            Rectangle().fill(Theme.line).frame(height: 0.5)
            composerDock
        }
        .background(Theme.canvas)
        .overlay {
            if dropping {
                ZStack {
                    Color.black.opacity(0.28)
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.down.doc")
                            .font(.system(size: 28, weight: .light))
                        Text("松开即可添加附件到项目")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(Theme.fg)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1))
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            acceptDrop(providers)
            return true
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                attachFiles(urls)
            }
        }
        .navigationTitle(chat.title.isEmpty ? "新对话" : chat.title)
        .navigationSubtitle(store.activeProject?.name ?? server.name)
        .onAppear {
            chat.start()
            composerFocus += 1
        }
        .onChange(of: chat.sessionID) { _, _ in
            uploads = []
            error = nil
            composerFocus += 1
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo("coding-bottom", anchor: .bottom) }
        } else {
            proxy.scrollTo("coding-bottom", anchor: .bottom)
        }
    }

    // MARK: 顶部工作台工具栏

    private var activeGitBranch: String {
        let direct = chat.gitBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        if let fromList = store.sessions.first(where: { $0.id == chat.sessionID })?.git_branch?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromList.isEmpty {
            return fromList
        }
        if let fromProj = store.projects.first(where: { $0.id == chat.projectID })?.branch?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fromProj.isEmpty {
            return fromProj
        }
        return ""
    }

    private var activeProjectTitle: String {
        if let p = store.projects.first(where: { $0.id == chat.projectID }) {
            return p.name
        }
        if !chat.gitRepoRoot.isEmpty {
            return Fmt.base(chat.gitRepoRoot)
        }
        if let fromList = store.sessions.first(where: { $0.id == chat.sessionID }),
           let root = fromList.git_repo_root, !root.isEmpty {
            return Fmt.base(root)
        }
        return store.activeProject?.name ?? (chat.cwd.isEmpty ? "Coding" : Fmt.base(chat.cwd))
    }

    private var topBar: some View {
        let branch = activeGitBranch
        return ZStack {
            WindowDragArea()

            HStack(spacing: 8) {
                CollapsedSidebarLeadingChrome()

                // 同步 iOS 端半透明毛玻璃胶囊标题（Agent Logo + 项目 / 会话标题 + Git 分支）
                HStack(spacing: 7) {
                    AgentIcon(id: chat.agent.isEmpty ? store.activeAgentID : chat.agent, size: 17)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(activeProjectTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.fg)
                                .lineLimit(1)
                            Text("/")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.fg4)
                            Text(chat.title.isEmpty ? "新对话" : chat.title)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg2)
                                .lineLimit(1)
                        }
                        if !branch.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text(branch)
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Theme.fg3)
                        }
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 12)
                .frame(height: branch.isEmpty ? 30 : 34)
                .background(.ultraThinMaterial.opacity(0.75), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Theme.segmentActiveBorder.opacity(0.65), Theme.line.opacity(0.5)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.65
                        )
                )

                Spacer(minLength: 8)

                // 权限模式切换
                if !chat.modes.isEmpty {
                    Menu {
                        ForEach(chat.modes) { m in
                            Button {
                                Task { try? await chat.setConfig(mode: m.id) }
                            } label: {
                                if chat.mode == m.id { Label(m.name, systemImage: "checkmark") }
                                else { Text(m.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.fg3)
                            Text(chat.modes.first(where: { $0.id == chat.mode })?.name ?? chat.mode)
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .foregroundStyle(Theme.fg2)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Theme.segmentTrack, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.6))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("执行权限模式")
                }

                // 模型切换
                if !chat.models.isEmpty {
                    Menu {
                        ForEach(chat.models) { m in
                            Button {
                                Task { try? await chat.setConfig(model: m.id) }
                            } label: {
                                if chat.model == m.id { Label(m.name, systemImage: "checkmark") }
                                else { Text(m.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(chat.models.first(where: { $0.id == chat.model })?.name ?? (chat.model.isEmpty ? "默认模型" : chat.model))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.fg4)
                        }
                        .foregroundStyle(Theme.fg2)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Theme.segmentTrack, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.6))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("切换 Coding 模型")
                }

                if chat.usedTokens > 0 {
                    Text("\(max(1, chat.usedTokens / 1000))k" + (chat.maxTokens > 0 ? " / \(chat.maxTokens / 1000)k" : ""))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Theme.s2, in: Capsule())
                        .help("当前会话上下文 Token 用量")
                }

                Button {
                    createSiblingSession()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(IconButtonStyle(size: 26))
                .help("在此项目新建会话")

                RightSidebarToggleButton()
            }
            .padding(.horizontal, 12)
        }
        .frame(height: Theme.topBarHeight)
        .background(Theme.s1)
    }

    private var quickPromptsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "terminal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.activeProject?.name ?? "Coding 工作台")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                    if !chat.cwd.isEmpty {
                        Text(chat.cwd)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.fg4)
                    }
                }
            }
            HStack(spacing: 8) {
                ForEach(["梳理当前项目结构", "运行测试并排查问题", "规划新功能改动方案"], id: \.self) { prompt in
                    Button(prompt) {
                        send(text: prompt)
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                }
            }
        }
        .padding(.top, 44)
    }

    private var liveStreamBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                AgentIcon(id: activeAgentID, size: 20)
                Text(activeAgentLabel)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                if chat.busy {
                    HStack(spacing: 5) {
                        Spinner(size: 11, tint: Theme.accent)
                        Text("正在执行…")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if !chat.thinking.isEmpty {
                    ThinkingBlock(text: chat.thinking, live: chat.thinkEnd == 0, startedAt: chat.thinkStart, endedAt: chat.thinkEnd)
                }
                if !chat.liveTools.isEmpty {
                    MacToolTimeline(tools: chat.liveTools)
                }
                if !chat.streaming.isEmpty {
                    MarkdownView(text: chat.streaming, streaming: true, fontSize: 14.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, 27)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rise()
    }

    // MARK: 底部输入栏（支持附件选择 / 拖拽 / 剪贴板截图粘贴 / Queue & Steer）

    private var composerDock: some View {
        VStack(spacing: 8) {
            if let error {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error).lineLimit(2)
                    Spacer()
                    Button("关闭") { self.error = nil }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.fg3)
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.danger)
                .frame(maxWidth: 800)
            }

            if !chat.queue.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chat.queue) { q in
                            HStack(spacing: 5) {
                                Image(systemName: q.behavior == "steer" ? "bolt.fill" : "clock")
                                    .font(.system(size: 10))
                                    .foregroundStyle(q.behavior == "steer" ? Theme.warn : Theme.accent)
                                Text(q.behavior == "steer" ? "插话" : "排队")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Theme.fg4)
                                Text(q.text)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.fg2)
                                    .lineLimit(1)
                                    .frame(maxWidth: 220, alignment: .leading)
                                Button {
                                    Task { try? await chat.cancelQueued(q.id) }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(Theme.fg4)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Theme.s2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.6))
                        }
                    }
                }
                .frame(maxWidth: 800)
            }

            if showCommands && !chat.commands.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(chat.commands) { cmd in
                            Button {
                                chat.draft = "/\(cmd.name)" + (cmd.input_hint == nil ? "" : " ")
                                showCommands = false
                            } label: {
                                HStack(spacing: 5) {
                                    Text("/\(cmd.name)")
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Theme.accent)
                                    if let d = cmd.description, !d.isEmpty {
                                        Text(d)
                                            .font(.system(size: 11))
                                            .foregroundStyle(Theme.fg3)
                                            .lineLimit(1)
                                            .frame(maxWidth: 160, alignment: .leading)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: 800)
            }

            VStack(alignment: .leading, spacing: 8) {
                if !uploads.isEmpty {
                    codingUploadsStrip
                }

                HStack(alignment: .bottom, spacing: 8) {
                    Button {
                        if uploadProjectID == nil {
                            error = "当前会话目录尚未关联为项目，请先在右侧项目列表中关联该项目文件夹后再添加附件。"
                        } else {
                            pickingFiles = true
                        }
                    } label: {
                        Image(systemName: "paperclip")
                            .font(.system(size: 15))
                    }
                    .buttonStyle(IconButtonStyle(size: 28, tint: Theme.fg3))
                    .help("添加附件到项目（也可拖拽文件或粘贴截图）")

                    if !chat.commands.isEmpty {
                        Button {
                            showCommands.toggle()
                        } label: {
                            Image(systemName: "slash.circle")
                                .font(.system(size: 15.5))
                        }
                        .buttonStyle(IconButtonStyle(size: 28, tint: showCommands ? Theme.accent : Theme.fg3))
                        .help("斜杠命令")
                    }

                    ZStack(alignment: .topLeading) {
                        if chat.draft.isEmpty {
                            Text(chat.busy ? "执行中：Enter 排队追问，点闪电立即插话…" : "输入 Coding 指令…（Enter 发送，Shift+Enter 换行，支持粘贴截图）")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.fg4)
                                .padding(.leading, 5)
                                .padding(.top, 4)
                                .allowsHitTesting(false)
                        }
                        ComposerTextView(
                            text: $chat.draft,
                            height: $composerHeight,
                            focusTrigger: composerFocus,
                            onSubmit: { send(text: nil, behavior: chat.busy ? "follow_up" : nil) },
                            onPasteImage: { name, data in attachData(name: name, data: data) }
                        )
                        .frame(height: composerHeight)
                    }
                    .padding(.vertical, 3)

                    let hasContent = !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !readyAttachments.isEmpty
                    if chat.busy && !hasContent {
                        Button {
                            Task { try? await chat.stopPrompt() }
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.canvas)
                                .frame(width: 28, height: 28)
                                .background(Theme.fg, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("停止当前执行")
                    } else {
                        if chat.busy && hasContent {
                            Button {
                                send(text: nil, behavior: "steer")
                            } label: {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Theme.warn)
                                    .frame(width: 28, height: 28)
                                    .background(Theme.warnSoft, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSend)
                            .help("打断当前步骤并立刻执行（Steer）")
                        }
                        Button {
                            send(text: nil, behavior: chat.busy ? "follow_up" : nil)
                        } label: {
                            Group {
                                if sending {
                                    ProgressView().controlSize(.mini)
                                } else if chat.busy {
                                    Image(systemName: "clock")
                                        .font(.system(size: 12, weight: .bold))
                                } else {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 13, weight: .bold))
                                }
                            }
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 28, height: 28)
                            .background(canSend ? Theme.accent : Theme.fg4.opacity(0.4), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                        .help(chat.busy ? "排队追问" : "发送指令")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.composer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.7))
            .frame(maxWidth: 800)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.canvas)
    }

    private var codingUploadsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(uploads) { u in
                    HStack(spacing: 6) {
                        if let img = u.previewImage {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        } else if u.uploading {
                            ProgressView().controlSize(.mini)
                        } else if u.error != nil {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                        } else {
                            Image(systemName: CodingAttachmentHelper.isImageFileName(u.name) ? "photo" : "doc")
                                .foregroundStyle(Theme.accent)
                        }

                        VStack(alignment: .leading, spacing: 0) {
                            Text(u.name).lineLimit(1).foregroundStyle(Theme.fg)
                            Text(u.error ?? (u.uploading ? "上传中…" : Fmt.size(u.size)))
                                .lineLimit(1)
                                .foregroundStyle(u.error == nil ? Theme.fg4 : Theme.danger)
                        }
                        .frame(maxWidth: 160, alignment: .leading)

                        Button {
                            uploads.removeAll { $0.id == u.id }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(IconButtonStyle(size: 18))
                    }
                    .font(.system(size: 11))
                    .padding(.leading, 7)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                }
            }
        }
    }

    private func attachFiles(_ urls: [URL]) {
        guard let pid = uploadProjectID else {
            error = "当前会话目录尚未关联为项目，请先在右侧项目列表中关联该项目文件夹后再添加附件。"
            return
        }
        error = nil
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let preview = CodingAttachmentHelper.isImageFileName(url.lastPathComponent) ? NSImage(contentsOf: url) : nil
            let item = PendingCodingUpload(name: url.lastPathComponent, size: size, previewImage: preview)
            uploads.append(item)
            Task {
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let att = try await chat.uploadProjectFile(projectID: pid, file: url)
                    updateUpload(item.id) { $0.uploading = false; $0.attachment = att; $0.size = att.size }
                } catch {
                    updateUpload(item.id) { $0.uploading = false; $0.error = error.localizedDescription }
                }
            }
        }
    }

    private func attachData(name: String, data: Data) {
        guard let pid = uploadProjectID else {
            error = "当前会话目录尚未关联为项目，请先在右侧项目列表中关联该项目文件夹后再添加附件。"
            return
        }
        error = nil
        let preview = CodingAttachmentHelper.isImageFileName(name) ? NSImage(data: data) : nil
        let item = PendingCodingUpload(name: name, size: data.count, previewImage: preview)
        uploads.append(item)
        Task {
            do {
                let att = try await chat.uploadProjectData(projectID: pid, name: name, data: data)
                updateUpload(item.id) { $0.uploading = false; $0.attachment = att; $0.size = att.size }
            } catch {
                updateUpload(item.id) { $0.uploading = false; $0.error = error.localizedDescription }
            }
        }
    }

    private func updateUpload(_ id: UUID, _ mutate: (inout PendingCodingUpload) -> Void) {
        guard let idx = uploads.firstIndex(where: { $0.id == id }) else { return }
        mutate(&uploads[idx])
    }

    private func acceptDrop(_ providers: [NSItemProvider]) {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL? = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                if let url {
                    Task { @MainActor in attachFiles([url]) }
                }
            }
        }
    }

    private func downloadCodingFile(_ relPath: String) {
        let displayName = CodingAttachmentHelper.cleanUploadedDisplayName(relPath)
        Task {
            do {
                let data = try await chat.readProjectFile(
                    projectID: uploadProjectID ?? chat.projectID,
                    root: uploadProjectID == nil ? (chat.cwd.isEmpty ? nil : chat.cwd) : nil,
                    path: relPath
                )
                let panel = NSSavePanel()
                panel.nameFieldStringValue = displayName
                if panel.runModal() == .OK, let dest = panel.url {
                    try data.write(to: dest, options: .atomic)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func send(text overrideText: String?, behavior: String? = nil) {
        guard !sending, !uploadingAny else { return }
        let raw = (overrideText ?? chat.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let atts = overrideText == nil ? readyAttachments : []
        guard !raw.isEmpty || !atts.isEmpty else { return }

        let attPrefix = atts.isEmpty ? "" : atts.map { "@\($0.path)" }.joined(separator: " ") + (raw.isEmpty ? "" : "\n")
        let fullText = (attPrefix + raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty else { return }

        let keepDraft = chat.draft
        let keepUploads = uploads
        if overrideText == nil {
            chat.draft = ""
            uploads = []
        }
        showCommands = false
        sending = true
        error = nil
        Task {
            do {
                try await chat.send(fullText, behavior: behavior)
            } catch {
                if overrideText == nil {
                    chat.draft = keepDraft
                    uploads = keepUploads
                }
                self.error = error.localizedDescription
            }
            sending = false
        }
    }

    private func createSiblingSession() {
        Task {
            do {
                let s = try await store.createSession(mode: chat.mode, model: chat.model, agent: chat.agent)
                model.selectCodingSession(server: server, summary: s)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Coding 消息渲染（对齐 Windows：用户右对齐气泡 + CLI 无边框富文本 Markdown）

@MainActor
private struct CodingTurnBlock: View {
    let message: AgyMessage
    let agentID: String
    let agentLabel: String
    let chat: AgyChatSession
    let uploadProjectID: String?
    let onDownload: (String) -> Void

    @State private var copied = false

    private var timeText: String {
        message.created > 0 ? Fmt.chatListTime(message.created) : ""
    }

    var body: some View {
        if message.role == "user" {
            let split = CodingAttachmentHelper.splitPromptAttachments(message.text)
            HStack {
                Spacer(minLength: 80)
                VStack(alignment: .trailing, spacing: 6) {
                    if !split.paths.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(split.paths, id: \.self) { relPath in
                                if CodingAttachmentHelper.isImageFileName(relPath) {
                                    CodingImageThumb(
                                        chat: chat,
                                        projectID: uploadProjectID ?? chat.projectID,
                                        root: uploadProjectID == nil ? (chat.cwd.isEmpty ? nil : chat.cwd) : nil,
                                        relPath: relPath,
                                        onDownload: { onDownload(relPath) }
                                    )
                                } else {
                                    Button {
                                        onDownload(relPath)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "doc.text").font(.system(size: 11.5))
                                            Text(CodingAttachmentHelper.cleanUploadedDisplayName(relPath))
                                                .font(.system(size: 12))
                                                .lineLimit(1)
                                            Image(systemName: "arrow.down.circle")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Theme.fg4)
                                        }
                                        .foregroundStyle(Theme.fg2)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background(Theme.s2, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.6))
                                    }
                                    .buttonStyle(.plain)
                                    .help("点击保存 \(CodingAttachmentHelper.cleanUploadedDisplayName(relPath))")
                                }
                            }
                        }
                    }

                    if !split.body.isEmpty {
                        Text(split.body)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.fg)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9.5)
                            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    HStack(spacing: 6) {
                        Button {
                            copy(message.text)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5))
                        }
                        .buttonStyle(IconButtonStyle(size: 20))
                        .help("复制消息")

                        if !timeText.isEmpty {
                            Text(timeText)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.fg4)
                        }
                    }
                    .padding(.trailing, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .rise()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    AgentIcon(id: agentID, size: 20)
                    Text(agentLabel)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                    if !timeText.isEmpty {
                        Text(timeText)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    if let t = message.thinking, !t.isEmpty {
                        ThinkingBlock(text: t, ms: message.thinkingMs)
                    }
                    if !message.tools.isEmpty {
                        MacToolTimeline(tools: message.tools)
                    }
                    if !message.text.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            MarkdownView(text: message.text, fontSize: 14.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 4) {
                                Button {
                                    copy(message.text)
                                    copied = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                                } label: {
                                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(PillButtonStyle(kind: .quiet, compact: true))
                            }
                            .opacity(0.65)
                        }
                    }
                    if let err = message.error, !err.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Theme.danger)
                                .frame(width: 2.5)
                            Text(err)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.danger)
                                .textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.leading, 27)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .rise()
        }
    }
}

@MainActor
private struct CodingImageThumb: View {
    let chat: AgyChatSession
    let projectID: String?
    let root: String?
    let relPath: String
    let onDownload: () -> Void

    @State private var image: NSImage?

    var body: some View {
        Button(action: onDownload) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 140, height: 100)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "photo")
                        Text(CodingAttachmentHelper.cleanUploadedDisplayName(relPath)).lineLimit(1)
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg3)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help("点击保存 \(CodingAttachmentHelper.cleanUploadedDisplayName(relPath))")
        .task(id: relPath) {
            if let data = try? await chat.readProjectFile(projectID: projectID, root: root, path: relPath),
               let img = NSImage(data: data) {
                image = img
            }
        }
    }
}

// MARK: - 垂直连线工具调用时间线

@MainActor
private struct MacToolTimeline: View {
    let tools: [AgyToolCall]
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(tools) { tc in
                let running = tc.status == "in_progress" || tc.status == "pending"
                let failed = tc.status == "failed" || tc.status == "error"
                let hasExtra = !tc.detail.isEmpty || !tc.output.isEmpty
                let isOpen = expanded.contains(tc.id)

                VStack(alignment: .leading, spacing: 5) {
                    Button {
                        guard hasExtra else { return }
                        withAnimation(.easeInOut(duration: 0.14)) {
                            if isOpen { expanded.remove(tc.id) } else { expanded.insert(tc.id) }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            if running {
                                Spinner(size: 11, tint: Theme.accent)
                            } else {
                                Image(systemName: failed ? "xmark.circle.fill" : "checkmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(failed ? Theme.danger : Theme.ok)
                            }
                            Text(tc.title.isEmpty ? tc.name : tc.title)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(failed ? Theme.danger : Theme.fg2)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if hasExtra {
                                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isOpen && hasExtra {
                        VStack(alignment: .leading, spacing: 5) {
                            if !tc.detail.isEmpty {
                                Text(tc.detail)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.fg)
                                    .textSelection(.enabled)
                            }
                            if !tc.output.isEmpty {
                                ScrollView {
                                    Text(tc.output)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.fg3)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 160)
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.code, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                        .padding(.leading, 6)
                        .padding(.bottom, 4)
                    }
                }
            }
        }
        .padding(.leading, 10)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Theme.line2)
                .frame(width: 1.5)
                .padding(.vertical, 4)
        }
    }
}

// MARK: - 内联权限确认块

@MainActor
private struct MacPermCallout: View {
    let perm: AgyPermission
    let onDecide: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Theme.warn)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 10) {
                Label("请求操作确认：\(perm.title)", systemImage: "exclamationmark.shield.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.warn)
                if !perm.detail.isEmpty {
                    Text(perm.detail)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.fg2)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.code, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                HStack(spacing: 8) {
                    ForEach(perm.options) { opt in
                        let reject = opt.optionId.contains("reject") || opt.kind.contains("reject")
                        Button(opt.name) { onDecide(opt.optionId) }
                            .buttonStyle(PillButtonStyle(kind: reject ? .danger : .primary, compact: true))
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warnSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.warn.opacity(0.3), lineWidth: 0.7))
        .rise()
    }
}

// MARK: - 项目文件浏览器 Sheet

@MainActor
struct MacProjectFilesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let server: ServerEntry
    let project: AgyProject

    @State private var subDir = ""
    @State private var entries: [AgyFileEntry] = []
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                Text(subDir.isEmpty ? project.name : "\(project.name)/\(subDir)")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if !subDir.isEmpty {
                    Button("上一级") {
                        var parts = subDir.split(separator: "/").map(String.init)
                        _ = parts.popLast()
                        subDir = parts.joined(separator: "/")
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                }
                Button("关闭") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Rectangle().fill(Theme.line).frame(height: 0.5)

            List {
                if let error {
                    Text(error).foregroundStyle(Theme.danger)
                } else if entries.isEmpty {
                    Text("目录为空").foregroundStyle(Theme.fg4)
                }
                ForEach(entries) { e in
                    let rel = subDir.isEmpty ? e.name : "\(subDir)/\(e.name)"
                    if e.is_dir {
                        Button {
                            subDir = rel
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                                Text(e.name + "/")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.fg4)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text").foregroundStyle(Theme.fg3)
                            Text(e.name)
                            Spacer()
                            if let sz = e.size {
                                Text(Fmt.size(sz))
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.fg4)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(width: 520, height: 460)
        .task(id: subDir) { await load() }
    }

    private func load() async {
        error = nil
        var q: [URLQueryItem] = []
        if !subDir.isEmpty { q.append(URLQueryItem(name: "dir", value: subDir)) }
        do {
            entries = try await server.client.get("/api/agy/projects/\(project.id)/files", query: q)
        } catch where error.isCancellation {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}
