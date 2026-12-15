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

struct BubbleGroupPos: Equatable {
    var isFirst: Bool = true
    var isLast: Bool = true
}

/// 助理这一侧：纯净无头像左侧布局（像短信一样清爽对称）。
struct AssistantRow<Bubbles: View, Extras: View>: View {
    let session: BotSession
    @ViewBuilder var bubbles: () -> Bubbles
    @ViewBuilder var extras: () -> Extras

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) { bubbles() }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) { extras() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MessageRow: View {
    let session: BotSession
    let msg: Msg
    var groupPos: BubbleGroupPos = BubbleGroupPos()
    var onLongPress: ((LongPressBubbleTarget) -> Void)? = nil
    var onError: (String) -> Void

    @State private var userBubbleFrame: CGRect = .zero

    var body: some View {
        if msg.role == "user" { userBody } else { assistantBody }
    }

    // MARK: 用户（右侧短信气泡）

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
        let fill = Color.dynamic(0x1d1d1f, 0x323236)
        let fg = Color.dynamic(0xffffff, 0xf5f5f7)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: 18,
            bottomTrailingRadius: groupPos.isLast ? 5 : 6,
            topTrailingRadius: groupPos.isFirst ? 18 : 6,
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
                                        .foregroundStyle(fg.opacity(0.82))
                                }
                                Text(qText)
                                    .font(.system(size: 12))
                                    .foregroundStyle(fg.opacity(0.64))
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(fg.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Text(parsed.body)
                        .font(.system(size: 16))
                        .foregroundStyle(fg)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9.5)
                .background(fill, in: shape)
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
                .padding(.leading, 60)
            }
            ReactionsRow(session: session, msg: msg)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: 助理（左侧纯净短信气泡，无头像，回复就是回复了）

    private var assistantBody: some View {
        let hasThinking = !(msg.thinking ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTools = !msg.tools.isEmpty

        return VStack(alignment: .leading, spacing: 5) {
            if !msg.text.isEmpty {
                AssistantBubbles(
                    text: msg.text,
                    isFirstInGroup: groupPos.isFirst,
                    isLastInGroup: groupPos.isLast
                ) { snippet, frame in
                    onLongPress?(LongPressBubbleTarget(msg: msg, snippet: snippet, frame: frame))
                }
            } else if msg.card == nil && msg.secret == nil && msg.files.isEmpty {
                AssistantBubbles(text: "…", isFirstInGroup: groupPos.isFirst, isLastInGroup: groupPos.isLast)
            }

            if !msg.files.isEmpty {
                AttachmentList(session: session, files: msg.files)
            }
            if let card = msg.card {
                OptionCardView(session: session, card: card)
            }
            if let secret = msg.secret {
                SecretCardView(session: session, request: secret)
            }
            if hasThinking || hasTools {
                BotMetaDisclosure(thinking: msg.thinking, thinkingMs: msg.thinkingMs, tools: msg.tools)
            }
            ReactionsRow(session: session, msg: msg)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 历史消息气泡下方极克制的元信息折叠行（类似短信“已读”的轻量感；点一下展开思考与查阅记录）。
private struct BotMetaDisclosure: View {
    let thinking: String?
    let thinkingMs: Double?
    let tools: [String]

    @State private var expanded = false

    private var trimmedThinking: String {
        (thinking ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var summaryText: String {
        var parts: [String] = []
        if !trimmedThinking.isEmpty {
            let sec = max(1, Int(((thinkingMs ?? 1000) / 1000).rounded()))
            parts.append("思考 \(sec) 秒")
        }
        if !tools.isEmpty {
            parts.append(tools.count == 1 ? tools[0] : "\(tools.count) 项查阅")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.tap()
                withAnimation(.snappy(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text(summaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.fg4)
                .padding(.leading, 4)
                .padding(.vertical, 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    if !tools.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(tools, id: \.self) { t in
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Theme.fg4)
                                    Text(t)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.fg3)
                                }
                            }
                        }
                    }
                    if !trimmedThinking.isEmpty {
                        Text(trimmedThinking)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg3)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Theme.line2)
                        .frame(width: 1.5)
                }
                .padding(.leading, 4)
                .padding(.trailing, 24)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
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
        let fill = isUser ? Color.dynamic(0x1d1d1f, 0x323236) : Color.dynamic(0xf0f0f3, 0x262629)
        let fg = isUser ? Color.dynamic(0xffffff, 0xf5f5f7) : Theme.fg
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: isUser ? 18 : 5,
            bottomTrailingRadius: isUser ? 5 : 18,
            topTrailingRadius: 18,
            style: .continuous
        )
        return Text(target.snippet)
            .font(.system(size: 16))
            .foregroundStyle(fg)
            .lineSpacing(3)
            .lineLimit(12)
            .padding(.horizontal, 14)
            .padding(.vertical, 9.5)
            .background(fill, in: shape)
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
                        Text(r.emoji)
                            .font(.system(size: 14))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(r.by == "user" ? Theme.s3 : Theme.s2, in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Grok 风格底部流式区（无气泡：思考流 / 工具流 / 流式正文 / 后台任务流）

/// 柔和的黑白灰呼吸脉冲圆点
struct GrokPulseDot: View {
    var color: Color = Theme.fg2
    var size: CGFloat = 6.5

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let wave = (sin(t * 3.4) + 1) * 0.5 // 0...1
            ZStack {
                Circle()
                    .fill(color.opacity(0.24 * (1 - wave * 0.6)))
                    .frame(width: size * (1.4 + wave * 0.9), height: size * (1.4 + wave * 0.9))
                Circle()
                    .fill(color.opacity(0.65 + 0.35 * wave))
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size * 2.3, height: size * 2.3)
    }
}

/// Grok 风格线性微光扫动文字（用于“正在思考…”“正在查阅…”等流式状态标题）
struct ShimmerText: View {
    let text: String
    var font: Font = .system(size: 13.5, weight: .medium)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let period: Double = 1.9
            let phase = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            let center = CGFloat(phase * 1.8 - 0.4)
            Text(text)
                .font(font)
                .foregroundStyle(Theme.fg3)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: Theme.fg3, location: max(0, center - 0.28)),
                            .init(color: Theme.fg, location: min(1, max(0, center))),
                            .init(color: Theme.fg3, location: min(1, center + 0.28)),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .mask(Text(text).font(font))
                }
        }
    }
}

/// 顶部柔和渐隐的流式滚动视窗（思考流 / 任务实时流尾行专用）
struct FadingStreamViewport: View {
    let text: String
    var maxHeight: CGFloat = 78
    var fontSize: CGFloat = 13

    private var estimatedHeight: CGFloat {
        let lines = text.components(separatedBy: "\n").reduce(0) { $0 + max(1, $1.count / 30 + 1) }
        return min(max(22, CGFloat(lines) * (fontSize + 5.5) + 4), maxHeight)
    }

    private var needsFade: Bool {
        estimatedHeight >= maxHeight - 8
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                Text(text)
                    .font(.system(size: fontSize))
                    .foregroundStyle(Theme.fg3)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, needsFade ? 10 : 0)
                    .id("streamEnd")
            }
            .frame(height: estimatedHeight)
            .mask {
                if needsFade {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.28),
                            .init(color: .black, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    Color.black
                }
            }
            .onAppear { proxy.scrollTo("streamEnd", anchor: .bottom) }
            .onChange(of: text) { proxy.scrollTo("streamEnd", anchor: .bottom) }
        }
    }
}

/// 下方实时流区：思考流、工具流、流式回复正文与后台任务流全部无气泡、在下方像 Grok 一样流动显示；
/// 回复完成后收起，上方落定为干净静止的左侧短信气泡。
struct LiveStreamArea: View {
    let session: BotSession
    var onOpenTray: () -> Void

    private var hasChatActivity: Bool {
        session.busy
    }

    private var activeTasks: [BotTask] {
        session.liveTasks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if hasChatActivity {
                chatLiveStream
            }
            if !activeTasks.isEmpty {
                LiveTasksStream(session: session, tasks: activeTasks, onOpenTray: onOpenTray)
            }
        }
        .padding(.top, 10)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var chatLiveStream: some View {
        let hasThinking = !session.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTools = !session.liveTools.isEmpty || !session.toolLabel.isEmpty
        let hasStreaming = !session.streaming.isEmpty

        VStack(alignment: .leading, spacing: 9) {
            if !hasThinking && !hasTools && !hasStreaming {
                HStack(spacing: 7) {
                    GrokPulseDot(color: Theme.fg2, size: 6)
                    ShimmerText(text: "正在思考…", font: .system(size: 13.5, weight: .medium))
                }
                .padding(.vertical, 2)
            }

            if hasThinking {
                LiveThinkingStream(
                    text: session.thinking,
                    startedAt: session.thinkStart,
                    endedAt: session.thinkEnd,
                    isAnswering: hasStreaming || hasTools
                )
            }

            if hasTools {
                LiveToolStream(
                    tools: session.liveTools,
                    currentLabel: session.toolLabel,
                    isStreamingAnswer: hasStreaming
                )
            }

            if hasStreaming {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        GrokPulseDot(color: Theme.fg2, size: 5)
                        ShimmerText(text: "正在回复", font: .system(size: 12.5, weight: .medium))
                    }
                    MarkdownView(
                        text: session.streaming,
                        streaming: true,
                        fontSize: 15.5,
                        fillWidth: true,
                        pulseCursor: true,
                        textColor: Theme.fg2
                    )
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Theme.line2)
                            .frame(width: 1.5)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 16)
                }
                .transition(.opacity)
            }
        }
    }
}

private struct LiveThinkingStream: View {
    let text: String
    let startedAt: Double
    let endedAt: Double
    let isAnswering: Bool

    @State private var userExpanded: Bool? = nil

    private var thinkingNow: Bool { endedAt == 0 && !isAnswering }

    private var mode: DisplayMode {
        if let userExpanded {
            return userExpanded ? .full : .collapsed
        }
        return thinkingNow ? .preview : .collapsed
    }

    private enum DisplayMode { case collapsed, preview, full }

    private func seconds(_ ms: Double) -> Int {
        max(1, Int((ms / 1000).rounded()))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.tap()
                withAnimation(.snappy(duration: 0.2)) {
                    switch mode {
                    case .collapsed: userExpanded = true
                    case .preview: userExpanded = true
                    case .full: userExpanded = false
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    if thinkingNow {
                        GrokPulseDot(color: Theme.fg2, size: 5.5)
                        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                            let elapsed = ctx.date.timeIntervalSince1970 * 1000 - startedAt
                            ShimmerText(text: "正在思考 · \(seconds(elapsed))s", font: .system(size: 13, weight: .medium))
                        }
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fg4)
                        Text("已思考 \(seconds(endedAt > startedAt ? endedAt - startedAt : 1000)) 秒")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.fg4)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                        .rotationEffect(.degrees(mode == .full ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            switch mode {
            case .collapsed:
                EmptyView()
            case .preview:
                FadingStreamViewport(text: text.trimmingCharacters(in: .whitespacesAndNewlines), maxHeight: 74, fontSize: 13)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(Theme.line2).frame(width: 1.5)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 18)
            case .full:
                Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg3)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(Theme.line2).frame(width: 1.5)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 18)
            }
        }
        .onChange(of: thinkingNow) { _, active in
            if !active { userExpanded = nil }
        }
    }
}

private struct LiveToolStream: View {
    let tools: [String]
    let currentLabel: String
    let isStreamingAnswer: Bool

    private var entries: [String] {
        var list = tools
        if !currentLabel.isEmpty && !list.contains(currentLabel) {
            list.append(currentLabel)
        }
        return list
    }

    var body: some View {
        let list = entries
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(list.enumerated()), id: \.offset) { idx, label in
                let isActive = !isStreamingAnswer && idx == list.count - 1
                HStack(spacing: 7) {
                    if isActive {
                        GrokPulseDot(color: Theme.fg2, size: 5.5)
                        ShimmerText(text: Fmt.liveToolLabel(label), font: .system(size: 13, weight: .medium))
                            .lineLimit(1)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Theme.fg4)
                            .frame(width: 13)
                        Text(label)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

/// 活跃后台任务流（无大卡片，以 Grok 式极简轨道在聊天流底部实时流动）
private struct LiveTasksStream: View {
    let session: BotSession
    let tasks: [BotTask]
    var onOpenTray: () -> Void

    @State private var expandedTaskIDs: Set<String> = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = ctx.date.timeIntervalSince1970 * 1000
            let pos = session.queuePositions
            VStack(alignment: .leading, spacing: 10) {
                if let lead = tasks.first {
                    liveTaskBlock(lead, now: now, pos: pos[lead.id])
                }
                if tasks.count > 1 {
                    Button {
                        Haptics.tap()
                        onOpenTray()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 11))
                            Text("还有 \(tasks.count - 1) 个后台任务 · 查看全部")
                                .font(.system(size: 12.5, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(Theme.fg3)
                        .padding(.leading, 4)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func liveTaskBlock(_ task: BotTask, now: Double, pos: Int?) -> some View {
        let isRunning = task.status == .running
        let expanded = expandedTaskIDs.contains(task.id)
        let quiet = isRunning && task.awaiting == 0 ? now - task.lastEvent : 0
        let stalled = quiet >= session.stallMs
        let recentSteps: [Step] = expanded ? task.steps : Array(task.steps.suffix(3))

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.2)) {
                        if expanded { expandedTaskIDs.remove(task.id) } else { expandedTaskIDs.insert(task.id) }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if task.awaiting > 0 {
                            Circle().fill(Theme.warnDot).frame(width: 7.5, height: 7.5)
                        } else if isRunning {
                            Spinner(size: 13.5, tint: Theme.fg2)
                        } else if task.status == .queued {
                            Image(systemName: "hourglass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg3)
                        } else {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.warn)
                        }

                        if isRunning && task.awaiting == 0 {
                            ShimmerText(text: task.title, font: .system(size: 13.5, weight: .medium))
                                .lineLimit(1)
                        } else {
                            Text(task.title)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(task.awaiting > 0 ? Theme.warn : Theme.fg2)
                                .lineLimit(1)
                        }

                        Text(statusMeta(task, now: now, pos: pos))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(task.awaiting > 0 ? Theme.warn : Theme.fg4)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !task.steps.isEmpty {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Theme.fg4)
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                TaskMenu(session: session, task: task, pos: pos)
                    .frame(height: 24)
            }

            // 左侧极细引导线的步骤流 + 实时思考/输出尾行
            if !recentSteps.isEmpty || (isRunning && (!task.thinking.isEmpty || !task.text.isEmpty || quiet >= quietMs)) || task.status != .running {
                VStack(alignment: .leading, spacing: 5) {
                    if !expanded && task.steps.count > recentSteps.count {
                        Text("前面已完成 \(task.steps.count - recentSteps.count) 步")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg4)
                    }

                    ForEach(Array(recentSteps.enumerated()), id: \.offset) { _, step in
                        if expanded {
                            StepRow(step: step, now: now)
                        } else {
                            compactStepLine(step, now: now)
                        }
                    }

                    if isRunning && !task.thinking.isEmpty && task.text.isEmpty {
                        FadingStreamViewport(
                            text: task.thinking.trimmingCharacters(in: .whitespacesAndNewlines),
                            maxHeight: 52,
                            fontSize: 12.5
                        )
                    }

                    if isRunning && !task.text.isEmpty {
                        FadingStreamViewport(
                            text: task.text.trimmingCharacters(in: .whitespacesAndNewlines),
                            maxHeight: 62,
                            fontSize: 13
                        )
                    }

                    if isRunning && recentSteps.isEmpty && task.thinking.isEmpty && task.text.isEmpty {
                        Text(Fmt.nowDoing(task) + "…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg3)
                    }

                    if !isRunning && recentSteps.isEmpty {
                        Text(task.status == .queued
                             ? (pos.map { "排队中 · 第 \($0) 位" } ?? "马上开始…")
                             : (task.stopReason == "held" ? "待办 · 等你说开始" : "已暂停 · 进度已保存"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg3)
                    }

                    if stalled {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("已 \(Fmt.ago(quiet).replacingOccurrences(of: "前", with: ""))没有新进展，可能在等较慢命令或已卡住")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.warn)
                            HStack(spacing: 8) {
                                Button("停止") { Task { try? await session.task(task.id, "cancel") } }
                                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                Button("停止并重试") {
                                    Task {
                                        try? await session.task(task.id, "cancel")
                                        try? await Task.sleep(nanoseconds: 400_000_000)
                                        try? await session.task(task.id, "retry")
                                    }
                                }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                            }
                        }
                        .padding(.top, 2)
                    } else if isRunning && quiet >= quietMs {
                        Text("仍在工作…（上次动作 \(Fmt.ago(quiet))）")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(task.awaiting > 0 ? Theme.warn.opacity(0.45) : Theme.line2)
                        .frame(width: 1.5)
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
            }
        }
    }

    private func compactStepLine(_ step: Step, now: Double) -> some View {
        let d = Fmt.describe(step.tool, step.args)
        let label = d.verb + (d.target.isEmpty ? "" : " " + d.target)
        return HStack(spacing: 6) {
            if !step.done {
                GrokPulseDot(color: Theme.fg2, size: 4.5)
                ShimmerText(text: label, font: .system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if now - step.at > 3000 {
                    Text("\(Int((now - step.at) / 1000))s")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                }
            } else {
                Image(systemName: step.denied || step.error ? "exclamationmark.triangle" : "checkmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(step.denied ? Theme.danger : step.error ? Theme.warn : Theme.fg4)
                    .frame(width: 12)
                Text(label)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.fg4)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func statusMeta(_ task: BotTask, now: Double, pos: Int?) -> String {
        if task.awaiting > 0 { return "等你确认" }
        switch task.status {
        case .running:
            return Fmt.clock(task.elapsed(now))
        case .queued:
            return pos.map { "第 \($0) 位" } ?? "排队中"
        case .paused:
            return "已暂停"
        default:
            return ""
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

    func openProjectFile(agy: AgyStore, projectID: String, rootPath: String = "", path: String, name: String) {
        guard loading == nil else { return }
        loading = path
        Task {
            defer { loading = nil }
            do {
                let data = try await agy.fileData(projectID: projectID, rootPath: rootPath, path: path)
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
