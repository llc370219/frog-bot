import SwiftUI

let reactionEmojis = ["👍", "👎", "❤️", "😂", "🎉", "😮"]

struct ReplyQuote: Hashable {
    var msgID: String
    var senderName: String
    var snippet: String
}

struct LongPressBubbleTarget: Equatable {
    var msg: Msg
    var snippet: String
    var frame: CGRect
}

/// 助理这一侧：圆形头像贴在最后一个气泡左下角（像真实聊天软件），每句话独立成气泡。
struct AssistantRow<Bubbles: View, Extras: View>: View {
    let session: BotSession
    @ViewBuilder var bubbles: () -> Bubbles
    @ViewBuilder var extras: () -> Extras

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 9) {
                BotAvatar(client: session.client, profile: session.profile, size: 30)
                VStack(alignment: .leading, spacing: 5) { bubbles() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 8) { extras() }
                .padding(.leading, 39)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MessageRow: View {
    let session: BotSession
    let msg: Msg
    var canRegenerate = false
    var onLongPress: ((LongPressBubbleTarget) -> Void)? = nil
    var onError: (String) -> Void

    @State private var userBubbleFrame: CGRect = .zero

    var body: some View {
        if msg.role == "user" { userBody } else { assistantBody }
    }

    // MARK: 用户

    private var parsedUserContent: (quoteSender: String?, quoteText: String?, body: String) {
        let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("> ") else { return (nil, nil, msg.text) }
        let parts = trimmed.components(separatedBy: "\n\n")
        guard parts.count >= 2 else { return (nil, nil, msg.text) }
        let firstLine = String(parts[0].dropFirst(2)).trimmingCharacters(in: .whitespaces)
        let rest = parts.dropFirst().joined(separator: "\n\n")
        if let colonRange = firstLine.range(of: ": ") {
            let sender = String(firstLine[..<colonRange.lowerBound])
            let snippet = String(firstLine[colonRange.upperBound...])
            return (sender, snippet, rest)
        }
        return ("引用", firstLine, rest)
    }

    private var userBody: some View {
        let fill = Color.dynamic(0x1d1d1f, 0x343438)
        let fg = Color.dynamic(0xffffff, 0xf4f4f6)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: 20,
            bottomTrailingRadius: 6,
            topTrailingRadius: 20,
            style: .continuous
        )
        let parsed = parsedUserContent

        return VStack(alignment: .trailing, spacing: 5) {
            if !msg.files.isEmpty { AttachmentList(session: session, files: msg.files, alignTrailing: true) }
            if !msg.text.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if let qText = parsed.quoteText {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(fg.opacity(0.45))
                                .frame(width: 2.5)
                            VStack(alignment: .leading, spacing: 1) {
                                if let sender = parsed.quoteSender {
                                    Text(sender)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(fg.opacity(0.8))
                                }
                                Text(qText)
                                    .font(.system(size: 12))
                                    .foregroundStyle(fg.opacity(0.62))
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(fg.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Text(parsed.body)
                        .font(.system(size: 16))
                        .foregroundStyle(fg)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(fill, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("chatRoot"))
                } action: { rect in
                    userBubbleFrame = rect
                }
                .contentShape(shape)
                .onLongPressGesture(minimumDuration: 0.34) {
                    guard let onLongPress else { return }
                    Haptics.tap()
                    onLongPress(LongPressBubbleTarget(msg: msg, snippet: parsed.body, frame: userBubbleFrame))
                }
                .frame(maxWidth: 520, alignment: .trailing)
                .padding(.leading, 48)
            }
            ReactionsRow(session: session, msg: msg)
            time
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: 助理

    private var assistantBody: some View {
        AssistantRow(session: session) {
            if let t = msg.thinking, !t.isEmpty {
                ThinkingBlock(text: t, ms: msg.thinkingMs)
            }
            if !msg.text.isEmpty {
                AssistantBubbles(text: msg.text) { snippet, frame in
                    onLongPress?(LongPressBubbleTarget(msg: msg, snippet: snippet, frame: frame))
                }
            } else if msg.card == nil && msg.secret == nil && msg.files.isEmpty {
                AssistantBubbles(text: "…")
            }
        } extras: {
            if !msg.files.isEmpty { AttachmentList(session: session, files: msg.files) }
            if !msg.tools.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(msg.tools, id: \.self) { t in Chip(text: t, systemImage: "eye") }
                }
            }
            if let card = msg.card { OptionCardView(session: session, card: card) }
            if let secret = msg.secret { SecretCardView(session: session, request: secret) }
            ReactionsRow(session: session, msg: msg)
            HStack(spacing: 14) {
                time
                if canRegenerate {
                    Button { act { try await session.regenerate() } } label: {
                        Label("重新生成", systemImage: "arrow.clockwise").font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.fg4)
                }
            }
        }
    }

    private var time: some View {
        Text(Fmt.localTime(msg.created))
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Theme.fg4)
    }

    private func act(_ f: @escaping () async throws -> Void) {
        Haptics.tap()
        Task { do { try await f() } catch { onError(error.localizedDescription) } }
    }
}

// MARK: - 原位长按气泡浮层（上方毛玻璃表情胶囊 + 原位浮起气泡 + 下方三项菜单：回复 / 复制 / 回复表情）

struct BubbleLongPressOverlay: View {
    let target: LongPressBubbleTarget
    var onReact: (String) -> Void
    var onReply: () -> Void
    var onCopy: () -> Void
    var onDismiss: () -> Void

    @State private var appeared = false
    @State private var showMoreEmojis = false

    private let primaryEmojis = ["👍", "👎", "❤️", "😂", "🎉", "😮"]
    private let extraEmojis = ["🔥", "👀", "🤔", "🙏", "💯", "✨"]

    private var alignTrailing: Bool { target.msg.role == "user" }

    var body: some View {
        GeometryReader { geo in
            let containerW = geo.size.width
            let containerH = geo.size.height

            let reactionBarH: CGFloat = showMoreEmojis ? 114 : 54
            let menuH: CGFloat = 152
            let gap: CGFloat = 12
            let anchor = target.frame
            let bubbleW = max(60, min(anchor.width, containerW - 28))
            let bubbleH = max(40, min(anchor.height, containerH * 0.45))

            let minBubbleY = 8 + reactionBarH + gap
            let maxBubbleY = max(minBubbleY, containerH - 12 - menuH - gap - bubbleH)
            let clampedBubbleY = min(max(anchor.minY, minBubbleY), maxBubbleY)
            let activeBubbleY = appeared ? clampedBubbleY : anchor.minY

            let bubbleX = max(14, min(anchor.minX, containerW - bubbleW - 14))
            let menuW: CGFloat = 224
            let menuX: CGFloat = alignTrailing
                ? max(16, min(anchor.maxX - menuW, containerW - menuW - 16))
                : max(16, min(bubbleX, containerW - menuW - 16))

            let reactionBarW: CGFloat = min(containerW - 28, 344)
            let reactionX: CGFloat = alignTrailing
                ? max(14, containerW - reactionBarW - 14)
                : max(14, min(bubbleX - 10, containerW - reactionBarW - 14))

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.black.opacity(0.50))
                    .opacity(appeared ? 1 : 0)
                    .ignoresSafeArea()
                    .onTapGesture { dismissWithAnimation() }

                // 1. 气泡正上方：毛玻璃表情胶囊
                VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(primaryEmojis, id: \.self) { emoji in
                            emojiButton(emoji)
                        }
                        Button {
                            Haptics.tap()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                showMoreEmojis.toggle()
                            }
                        } label: {
                            Image(systemName: showMoreEmojis ? "xmark" : "face.smiling")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                                .frame(width: 34, height: 34)
                                .background(Theme.s3, in: Circle())
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .glassControl(shape: .capsule, elevated: true)

                    if showMoreEmojis {
                        HStack(spacing: 10) {
                            ForEach(extraEmojis, id: \.self) { emoji in
                                emojiButton(emoji)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .glassControl(shape: .capsule, elevated: true)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                    }
                }
                .frame(width: reactionBarW, alignment: alignTrailing ? .trailing : .leading)
                .position(x: reactionX + reactionBarW / 2, y: activeBubbleY - gap - reactionBarH / 2)
                .scaleEffect(appeared ? 1 : 0.86, anchor: .bottom)
                .opacity(appeared ? 1 : 0)

                // 2. 原位浮起的消息气泡
                liftedBubble
                    .frame(width: bubbleW, alignment: alignTrailing ? .trailing : .leading)
                    .shadow(color: .black.opacity(appeared ? 0.34 : 0), radius: 20, x: 0, y: 10)
                    .scaleEffect(appeared ? 1.015 : 1.0)
                    .position(x: bubbleX + bubbleW / 2, y: activeBubbleY + bubbleH / 2)

                // 3. 气泡正下方：三项圆角毛玻璃菜单
                VStack(spacing: 0) {
                    actionMenuRow(icon: "arrowshape.turn.up.left", title: "回复") { onReply() }
                    Divider().overlay(Theme.line).padding(.horizontal, 14)
                    actionMenuRow(icon: "doc.on.doc", title: "复制") { onCopy() }
                    Divider().overlay(Theme.line).padding(.horizontal, 14)
                    actionMenuRow(icon: "face.smiling", title: "回复表情") {
                        Haptics.tap()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            showMoreEmojis = true
                        }
                    }
                }
                .frame(width: menuW)
                .glassControl(shape: .rounded(22), elevated: true)
                .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 10)
                .position(x: menuX + menuW / 2, y: activeBubbleY + bubbleH + gap + menuH / 2)
                .scaleEffect(appeared ? 1 : 0.88, anchor: alignTrailing ? .topTrailing : .topLeading)
                .opacity(appeared ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                appeared = true
            }
        }
    }

    private var liftedBubble: some View {
        let isUser = alignTrailing
        let fill = isUser ? Color.dynamic(0x1d1d1f, 0x343438) : Color.dynamic(0xf2f2f5, 0x242427)
        let fg = isUser ? Color.dynamic(0xffffff, 0xf4f4f6) : Theme.fg
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 20,
            bottomLeadingRadius: isUser ? 20 : 6,
            bottomTrailingRadius: isUser ? 6 : 20,
            topTrailingRadius: 20,
            style: .continuous
        )
        return Text(target.snippet)
            .font(.system(size: 16))
            .foregroundStyle(fg)
            .lineSpacing(3)
            .lineLimit(12)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(isUser ? Color.white.opacity(0.06) : Theme.line, lineWidth: 0.5))
    }

    private func emojiButton(_ emoji: String) -> some View {
        let selected = target.msg.reactions.contains { $0.by == "user" && $0.emoji == emoji }
        return Button {
            onReact(emoji)
        } label: {
            Text(emoji)
                .font(.system(size: 25))
                .frame(width: 34, height: 34)
                .background(selected ? Theme.s3 : Color.clear, in: Circle())
        }
        .buttonStyle(GlassPressStyle())
    }

    private func actionMenuRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Theme.fg)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dismissWithAnimation() {
        withAnimation(.easeOut(duration: 0.16)) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { onDismiss() }
    }
}

struct ReactionsRow: View {
    let session: BotSession
    let msg: Msg

    var body: some View {
        if !msg.reactions.isEmpty {
            HStack(spacing: 5) {
                ForEach(msg.reactions, id: \.by) { r in
                    Button {
                        if r.by == "user" { Task { try? await session.react(msg.id, r.emoji) } }
                    } label: {
                        HStack(spacing: 3) {
                            Text(r.emoji).font(.system(size: 14))
                            if r.by == "bot" {
                                BotAvatar(client: session.client, profile: session.profile, size: 15)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(r.by == "user" ? Theme.s3 : Theme.s2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 聊天层的思考过程：思考中展开并计时；回答后收起成“已思考 N 秒”，点一下再展开。
struct ThinkingBlock: View {
    let text: String
    var live = false
    var startedAt: Double = 0
    var endedAt: Double = 0
    var ms: Double? = nil

    @State private var userOpen: Bool?

    private var thinkingNow: Bool { live && endedAt == 0 }
    private var open: Bool { userOpen ?? thinkingNow }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { userOpen = !open }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain").font(.system(size: 13))
                    if thinkingNow {
                        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                            Text("思考中 · \(seconds(ctx.date.timeIntervalSince1970 * 1000 - startedAt)) 秒")
                        }
                    } else {
                        Text("已思考 \(seconds(ms ?? (endedAt - startedAt))) 秒")
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.fg3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(text)
                            .font(.system(size: 13.5))
                            .italic()
                            .foregroundStyle(Theme.fg3)
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id("end")
                    }
                    .frame(height: estimatedHeight)
                    .onChange(of: text) { if thinkingNow { proxy.scrollTo("end", anchor: .bottom) } }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.line2).frame(width: 2) }
            }
        }
        .onChange(of: thinkingNow) { if !thinkingNow { userOpen = nil } }
    }

    private func seconds(_ ms: Double) -> Int { max(1, Int((ms / 1000).rounded())) }

    private var estimatedHeight: CGFloat {
        let rows = text.components(separatedBy: "\n").reduce(0) { $0 + max(1, $1.count / 28 + 1) }
        return min(CGFloat(rows) * 19 + 4, thinkingNow ? 120 : 260)
    }
}

/// 附件：图片显示缩略图，其他文件显示成小卡片；点一下下载并预览。
struct AttachmentList: View {
    let session: BotSession
    let files: [Attachment]
    var alignTrailing = false

    var body: some View {
        let images = files.filter(\.isImage)
        let others = files.filter { !$0.isImage }
        VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 6) {
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(images) { f in ImageThumb(session: session, file: f) }
                    }
                }
                .frame(height: 140)
            }
            ForEach(others) { f in FileChip(session: session, path: f.path, name: f.name, size: f.size) }
        }
    }
}

struct ImageThumb: View {
    let session: BotSession
    let file: Attachment

    var body: some View {
        Button { FilePreview.shared.open(session: session, path: file.path, name: file.name) } label: {
            RemoteImage(client: session.client, path: session.basePath + "/files",
                        query: [URLQueryItem(name: "path", value: file.path)], contentMode: .fill) {
                ZStack { Theme.s2; ProgressView() }
            }
            .frame(width: 180, height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

struct FileChip: View {
    let session: BotSession
    let path: String
    var name: String? = nil
    var size: Int? = nil

    var body: some View {
        Button { FilePreview.shared.open(session: session, path: path, name: name ?? Fmt.base(path)) } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name ?? Fmt.base(path))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    Text(size.map(Fmt.size) ?? path)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if FilePreview.shared.loading == path { ProgressView().controlSize(.small) }
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: 300, alignment: .leading)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var icon: String {
        switch (path as NSString).pathExtension.lowercased() {
        case "md", "txt", "log": return "doc.text"
        case "go", "py", "js", "ts", "tsx", "swift", "rs", "sh", "json", "yaml", "yml", "html", "css": return "chevron.left.forwardslash.chevron.right"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo"
        case "zip", "tar", "gz": return "archivebox"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }
}

/// 下载工作区里的文件到临时目录，用系统的快速查看打开（可以分享、存到「文件」）。
@MainActor
@Observable
final class FilePreview {
    static let shared = FilePreview()

    var url: URL?
    var error: String?
    var loading: String?

    func open(session: BotSession, path: String, name: String) {
        guard loading == nil else { return }
        loading = path
        Task {
            defer { loading = nil }
            do {
                let data = try await session.fileData(path, download: true)
                let file = try Self.writeTemp(data: data, name: name)
                url = file
            } catch {
                self.error = "打不开「\(name)」：\(error.localizedDescription)"
            }
        }
    }

    func openProjectFile(agy: AgyStore, projectID: String, path: String, name: String) {
        guard loading == nil else { return }
        loading = path
        Task {
            defer { loading = nil }
            do {
                let data = try await agy.fileData(projectID: projectID, path: path)
                let file = try Self.writeTemp(data: data, name: name)
                url = file
            } catch {
                self.error = "打不开「\(name)」：\(error.localizedDescription)"
            }
        }
    }

    private static func writeTemp(data: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview", isDirectory: true)
            .appendingPathComponent(String(UUID().uuidString.prefix(8)), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name.isEmpty ? "file" : name)
        try data.write(to: file)
        return file
    }
}
