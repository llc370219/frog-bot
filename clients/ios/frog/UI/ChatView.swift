import SwiftUI

/// 和一个 Bot 的真实对话：每句话独立气泡 + 原位长按表情与菜单 + 右侧配置侧边栏 + 后台任务抽屉。
struct ChatView: View {
    @Environment(AppModel.self) private var model
    let session: BotSession
    @Binding var path: [Nav]

    @State private var error: String?
    @State private var trayOpen = false
    @State private var drawerOpen = false
    @State private var atBottom = true
    @State private var longPressedTarget: LongPressBubbleTarget? = nil
    @State private var replyTarget: ReplyQuote? = nil
    @State private var toastText: String? = nil

    private var workspace: HostWorkspaceStore {
        model.workspace(for: session.server)
    }

    var body: some View {
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                if !session.connected && (session.ready || !session.server.isOnline) {
                    reconnectBanner
                }
                timeline
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottom }

            if let target = longPressedTarget {
                BubbleLongPressOverlay(
                    target: target,
                    onReact: { emoji in
                        Haptics.tap()
                        let mid = target.msg.id
                        withAnimation(.easeOut(duration: 0.16)) { longPressedTarget = nil }
                        Task {
                            do { try await session.react(mid, emoji) }
                            catch { self.error = error.localizedDescription }
                        }
                    },
                    onReply: {
                        Haptics.tap()
                        let sender = target.msg.role == "user" ? "我" : session.profile.name
                        withAnimation(.snappy(duration: 0.2)) {
                            replyTarget = ReplyQuote(msgID: target.msg.id, senderName: sender, snippet: target.snippet)
                            longPressedTarget = nil
                        }
                    },
                    onCopy: {
                        Haptics.success()
                        copy(target.snippet)
                        withAnimation(.easeOut(duration: 0.16)) { longPressedTarget = nil }
                        showToast("已复制")
                    },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.16)) { longPressedTarget = nil }
                    }
                )
                .zIndex(50)
            }

            if let toastText {
                VStack {
                    Text(toastText)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .glassControl(shape: .capsule, elevated: true)
                        .padding(.top, 64)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .zIndex(60)
            }

            BotSettingsDrawer(
                session: session,
                workspace: workspace,
                isPresented: $drawerOpen,
                onOpenAdvancedSettings: { path.append(.bot(session.ref)) },
                onOpenTasks: { trayOpen = true }
            )
            .zIndex(40)
        }
        .coordinateSpace(name: "chatRoot")
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePop()
        .sheet(isPresented: $trayOpen) {
            TaskTray(session: session)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            if DebugFlags.openTray { DebugFlags.openTray = false; trayOpen = true }
            model.selection = session.ref
            model.route = .chat
            model.chatOnScreen = true
        }
        .onDisappear {
            model.chatOnScreen = false
            session.persistSnapshot()
        }
    }

    // MARK: 顶部悬浮毛玻璃栏（左返回 + 中间极简 Bot 名，无头像 + 右资料库与侧边栏设置）

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                if !path.isEmpty { path.removeLast() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("返回")

            Spacer(minLength: 4)

            HStack(spacing: 7) {
                if !session.server.isOnline {
                    Circle()
                        .fill(Theme.danger)
                        .frame(width: 6.5, height: 6.5)
                } else if !session.connected && session.ready {
                    Circle()
                        .fill(Theme.warnDot)
                        .frame(width: 6.5, height: 6.5)
                }
                Text(session.profile.name)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .glassControl(shape: .capsule, elevated: false)

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    path.append(.knowledge(session.ref))
                } label: {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 44, height: 44)
                        .glassControl(shape: .circle, elevated: false)
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("专属资料库")

                Button {
                    Haptics.tap()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        drawerOpen = true
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 16.5, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 44, height: 44)
                            .glassControl(shape: .circle, elevated: false)
                        if session.pendingApprovals > 0 {
                            Circle()
                                .fill(Theme.warnDot)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 1.5))
                                .offset(x: -2, y: 2)
                        }
                    }
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("Bot 设置侧边栏")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: 时间线（上方纯净双侧短信气泡 + 下方 Grok 风格无框实时流）

    /// 时间线主体展示项：活跃后台任务汇聚至底部流式区，历史气泡间仅保留已完成的消息、回执与审批。
    private var visibleTimelineItems: [TimelineItem] {
        session.items.filter { item in
            switch item.kind {
            case .msg:
                return session.msgs[item.id] != nil
            case .task:
                guard let t = session.tasks[item.id] else { return false }
                return t.status.terminal
            case .approval:
                return session.approvals[item.id] != nil
            }
        }
    }

    /// 供自动贴底感知的活跃任务内容签名
    private var liveTasksSignature: String {
        session.liveTasks.map { t in
            "\(t.id):\(t.status.rawValue):\(t.steps.count):\(t.thinking.count):\(t.text.count):\(t.awaiting)"
        }.joined(separator: "|")
    }

    private var timeline: some View {
        let items = visibleTimelineItems
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !session.ready {
                        if let loadErr = session.loadError {
                            VStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 26))
                                    .foregroundStyle(Theme.warn)
                                Text(loadErr)
                                    .font(.footnote)
                                    .foregroundStyle(Theme.fg3)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 100)
                        } else {
                            HStack { Spacer(); TypingDots(); Spacer() }.padding(.top, 120)
                        }
                    }

                    ForEach(Array(items.enumerated()), id: \.element) { idx, item in
                        let divider = dividerTimestamp(in: items, at: idx)
                        if let ts = divider {
                            timeDivider(ts)
                        }
                        row(item, groupPos: bubbleGroupPos(in: items, at: idx))
                            .padding(.top, topSpacing(in: items, at: idx, hasDivider: divider != nil))
                    }

                    if session.busy || !session.liveTasks.isEmpty {
                        LiveStreamArea(session: session, onOpenTray: { trayOpen = true })
                            .padding(.top, items.isEmpty ? 4 : 12)
                            .transition(.opacity)
                    }

                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: Theme.contentWidth)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: items.count) { scrollDown(proxy, animated: true) }
            .onChange(of: session.streaming) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: session.thinking) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: session.toolLabel) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: session.liveTools.count) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: liveTasksSignature) { if atBottom { scrollDown(proxy, animated: false) } }
            .onChange(of: session.busy) { if session.busy && atBottom { scrollDown(proxy, animated: true) } }
            .onChange(of: session.ready) { scrollDown(proxy, animated: false) }
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 80
            } action: { _, near in atBottom = near }
            .overlay(alignment: .bottomTrailing) {
                if !atBottom && session.ready {
                    Button { scrollDown(proxy, animated: true) } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.fg2)
                            .frame(width: 36, height: 36)
                            .glassControl(shape: .circle, elevated: false)
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, 8)
                    .transition(.opacity)
                }
            }
        }
    }

    private func scrollDown(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            } else {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func itemTimestamp(_ item: TimelineItem) -> Double? {
        switch item.kind {
        case .msg: return session.msgs[item.id]?.created
        case .task: return session.tasks[item.id]?.created
        case .approval: return session.approvals[item.id]?.created
        }
    }

    private func dividerTimestamp(in items: [TimelineItem], at index: Int) -> Double? {
        guard index >= 0 && index < items.count,
              let cur = itemTimestamp(items[index]), cur > 0 else { return nil }
        var prev: Double?
        if index > 0 {
            for i in stride(from: index - 1, through: 0, by: -1) {
                if let t = itemTimestamp(items[i]), t > 0 {
                    prev = t
                    break
                }
            }
        }
        guard let prev else { return cur }
        if cur - prev >= 5 * 60 * 1000 { return cur }
        let dCur = Date(timeIntervalSince1970: cur / 1000)
        let dPrev = Date(timeIntervalSince1970: prev / 1000)
        return Calendar.current.isDate(dCur, inSameDayAs: dPrev) ? nil : cur
    }

    private func msgRole(_ item: TimelineItem) -> String? {
        guard item.kind == .msg else { return nil }
        return session.msgs[item.id]?.role
    }

    private func sameMessageGroup(in items: [TimelineItem], _ a: Int, _ b: Int) -> Bool {
        guard a >= 0, b >= 0, a < items.count, b < items.count else { return false }
        let later = max(a, b)
        if dividerTimestamp(in: items, at: later) != nil { return false }
        guard let r1 = msgRole(items[a]), let r2 = msgRole(items[b]) else { return false }
        return r1 == r2
    }

    private func bubbleGroupPos(in items: [TimelineItem], at idx: Int) -> BubbleGroupPos {
        let isFirst = !sameMessageGroup(in: items, idx - 1, idx)
        let isLast = !sameMessageGroup(in: items, idx, idx + 1)
        return BubbleGroupPos(isFirst: isFirst, isLast: isLast)
    }

    private func topSpacing(in items: [TimelineItem], at idx: Int, hasDivider: Bool) -> CGFloat {
        if hasDivider || idx == 0 { return 0 }
        if sameMessageGroup(in: items, idx - 1, idx) { return 4 }
        return 14
    }

    private func timeDivider(_ ms: Double) -> some View {
        Text(Fmt.chatDividerTime(ms))
            .font(.system(size: 11.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Theme.fg4)
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 7)
    }

    @ViewBuilder
    private func row(_ item: TimelineItem, groupPos: BubbleGroupPos) -> some View {
        switch item.kind {
        case .msg:
            if let m = session.msgs[item.id] {
                MessageRow(
                    session: session,
                    msg: m,
                    groupPos: groupPos,
                    onLongPress: { target in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            longPressedTarget = target
                        }
                    },
                    onError: { error = $0 }
                )
            }
        case .task:
            if let t = session.tasks[item.id] {
                CompletedTaskRow(session: session, task: t)
            }
        case .approval:
            if let a = session.approvals[item.id] {
                ApprovalCardView(session: session, approval: a)
            }
        }
    }

    // MARK: 底部

    private var bottom: some View {
        VStack(spacing: 8) {
            if !atBottom {
                TaskDock(session: session, trayOpen: $trayOpen)
            }
            if let error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(error).lineLimit(3)
                    Spacer(minLength: 4)
                    Button("知道了") { self.error = nil }.buttonStyle(.plain).foregroundStyle(Theme.fg3)
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.danger)
            }
            Composer(session: session, replyTarget: $replyTarget) { error = $0 }
        }
        .frame(maxWidth: Theme.contentWidth)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Theme.homeCanvas.opacity(0), location: 0),
                    .init(color: Theme.homeCanvas.opacity(0.9), location: 0.4),
                    .init(color: Theme.homeCanvas, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private var reconnectBanner: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text(session.server.isOnline ? "正在重新连接，连上后自动补齐消息" : "「\(session.server.name)」暂时连不上，已开始的任务会继续运行")
                .lineLimit(1)
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Theme.fg3)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.s2.opacity(0.75))
    }

    private func showToast(_ text: String) {
        withAnimation(.snappy(duration: 0.2)) { toastText = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            withAnimation(.easeOut(duration: 0.2)) { toastText = nil }
        }
    }
}
