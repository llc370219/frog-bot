import AppKit
import SwiftUI
import UserNotifications
#if canImport(Sparkle)
import Sparkle
#endif

@main
@MainActor
struct FrogApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    @State private var model = AppModel.shared
#if canImport(Sparkle)
    private let updaterController: SPUStandardUpdaterController? =
        Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") is String
        ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        : nil
#endif

    private var appDisplayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "frog"
    }

    var body: some Scene {
        Window(appDisplayName, id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear {
                    AppDelegate.openMainWindow = { [openWindow] in
                        openWindow(id: "main")
                    }
                }
        }
        .defaultSize(width: 1360, height: 840)
        .windowStyle(.hiddenTitleBar)
        .commands {
#if canImport(Sparkle)
            CommandGroup(after: .appInfo) {
                if let updater = updaterController?.updater {
                    ClientUpdateMenuItem(updater: updater)
                } else {
                    Button("检查客户端更新…") {
                        Task { await ClientReleaseChecker.shared.checkGitHubRelease() }
                    }
                }
            }
#else
            CommandGroup(after: .appInfo) {
                Button("检查客户端更新…") {
                    Task { await ClientReleaseChecker.shared.checkGitHubRelease() }
                }
            }
#endif
            CommandGroup(replacing: .newItem) {
                Button("打开主窗口") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("0", modifiers: [.command])
                Divider()
                Button("新建 Bot…") {
                    openWindow(id: "main")
                    if let s = model.activeServer, s.isOnline {
                        model.sheet = .newBot(server: s.id, device: "local")
                    } else if let s = model.servers.first(where: \.isOnline) {
                        model.sheet = .newBot(server: s.id, device: "local")
                    }
                }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(!model.servers.contains(where: \.isOnline))
                Button("添加服务器…") {
                    openWindow(id: "main")
                    model.sheet = .addServer
                }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("工作区") {
                Button("切换到 Bot 对话模式") { model.workspaceMode = .bot }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("切换到 Coding 工作台") { model.workspaceMode = .coding }
                    .keyboardShortcut("2", modifiers: [.command])
                Divider()
                Button("后退") { model.goBack() }
                    .keyboardShortcut("[", modifiers: [.command])
                    .disabled(!model.canGoBack)
                Button("前进") { model.goForward() }
                    .keyboardShortcut("]", modifiers: [.command])
                    .disabled(!model.canGoForward)
                Divider()
                Button(model.leftSidebarVisible ? "隐藏左侧栏" : "显示左侧栏") {
                    withAnimation(.easeInOut(duration: 0.18)) { model.leftSidebarVisible.toggle() }
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                Button(model.rightSidebarVisible ? "隐藏右侧栏" : "显示右侧栏") {
                    withAnimation(.easeInOut(duration: 0.18)) { model.rightSidebarVisible.toggle() }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                Divider()
                Button("停止当前回复") {
                    if let ref = model.selection { Task { try? await model.session(ref)?.stopReply() } }
                }
                .disabled(model.selection == nil)
                Button("自动调度器") {
                    model.workspaceMode = .bot
                    model.route = .scheduler
                }
                .keyboardShortcut("j", modifiers: [.command])
                .disabled(model.selection == nil)
                Button("专属资料库") {
                    model.workspaceMode = .bot
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.rightSidebarVisible = true
                        model.rightBotTab = .knowledge
                    }
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(model.selection == nil)
                Divider()
                Button("扫描本机 Frog Bot") {
                    Task { await model.discoverLocalHost(manual: true) }
                }
                Button("刷新全部主机") {
                    for s in model.servers {
                        Task {
                            await model.refresh(s)
                            await model.workspace(for: s).refreshAll()
                        }
                    }
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
        }

        Settings {
            SettingsView()
                .environment(model)
#if canImport(Sparkle)
                .environment(\.clientUpdater, updaterController?.updater)
#endif
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var openMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` 直接跑可执行文件时，也要像正常 App 一样出现在 Dock 并到前台
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Notifier.setup(delegate: self)
        MainActor.assumeIsolated { Prefs.applyAppearance() }
    }

    // 后台保活时点击 Dock 图标或重新双击 frog.app，必须自动重新唤起主窗口
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if !flag {
                let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "frog"
                if let win = sender.windows.first(where: { $0.canBecomeMain && ($0.identifier?.rawValue.contains("main") == true || $0.title == "frog" || $0.title == displayName) }) {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                } else {
                    Self.openMainWindow?()
                }
            }
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }

    // 退出前告诉各服务器：这个客户端不再转交互联消息（对方的通讯录马上清掉，而不是等 45 秒过期）
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let relay = AppModel.shared.relay
            guard relay.isRunning else { return .terminateNow }
            Task { @MainActor in
                await relay.shutdown()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    // 默认关掉窗口后继续在后台运行：后台任务完成、需要审批时照样通知
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: Prefs.keepRunning)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let key = response.notification.request.content.userInfo["ref"] as? String
        Task { @MainActor in
            if let key, let ref = BotRef(key: key) { AppModel.shared.open(ref) }
            Self.openMainWindow?()
            NSApp.activate(ignoringOtherApps: true)
            completionHandler()
        }
    }
}

// MARK: - 右侧栏折叠按钮（供中间栏顶栏复用）

@MainActor
struct RightSidebarToggleButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                model.rightSidebarVisible.toggle()
            }
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 13.5, weight: .regular))
        }
        .buttonStyle(TitlebarIconButtonStyle(active: model.rightSidebarVisible))
        .help(model.rightSidebarVisible ? "隐藏右侧栏（⌘⌥I）" : "显示右侧栏（⌘⌥I）")
    }
}

/// 当左侧栏收起时，在中间栏顶栏左侧无缝承接红绿灯间距、侧栏按钮、前进后退与模式切换器。
@MainActor
struct CollapsedSidebarLeadingChrome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.leftSidebarVisible {
            HStack(spacing: 6) {
                Spacer().frame(width: 64)
                TitlebarNavControls()
                WorkspaceModeSwitcher()
                Rectangle()
                    .fill(Theme.line)
                    .frame(width: 0.5, height: 18)
                    .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - 首页三栏主视图（左：Bot/Coding 侧栏 | 中：主工作区 | 右：Bot 模式为「日程/连接器 + 目标与规划」，Coding 模式全高展示「文件树/项目列表」）

@MainActor
struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.dockBadge) private var dockBadge = true
    @AppStorage("mac.layout.leftWidth") private var leftWidth: Double = 282
    @AppStorage("mac.layout.rightWidth") private var rightWidth: Double = 324

    var body: some View {
        @Bindable var model = model
        Group {
            if model.servers.isEmpty {
                FirstRunView()
            } else {
                threeColumnShell
            }
        }
        .background(WindowChromeConfigurator())
        .ignoresSafeArea(.container, edges: .top)
        .sheet(item: $model.sheet) { sheet in
            sheetView(sheet)
        }
        .onChange(of: model.totalUnread) { updateBadge() }
        .onChange(of: dockBadge) { updateBadge() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.route == .chat { model.clearUnreadForSelection() }
        }
    }

    private var threeColumnShell: some View {
        HStack(spacing: 0) {
            if model.leftSidebarVisible {
                SidebarView()
                    .frame(width: CGFloat(leftWidth))
                    .frame(maxHeight: .infinity)

                VerticalSplitHandle(width: $leftWidth, minWidth: 236, maxWidth: 370, invert: false)
            }

            detail
                .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)

            if model.rightSidebarVisible {
                VerticalSplitHandle(width: $rightWidth, minWidth: 268, maxWidth: 460, invert: true)

                RightInspectorColumn()
                    .frame(width: CGFloat(rightWidth))
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Theme.canvas)
    }

    private func updateBadge() {
        NSApp.dockTile.badgeLabel = dockBadge && model.totalUnread > 0 ? "\(model.totalUnread)" : nil
    }

    @ViewBuilder
    private var detail: some View {
        if model.workspaceMode == .coding {
            if let sel = model.codingSelection, let s = model.server(sel.server) {
                CodingWorkspaceView(server: s, selection: sel)
            } else {
                CodingEmptyView(server: model.activeServer)
            }
        } else if let ref = model.selection, let session = model.session(ref) {
            if model.route == .scheduler {
                SchedulerView(session: session).id("sched-\(ref.key)")
            } else {
                ChatView(session: session).id(ref)
            }
        } else {
            VStack(spacing: 0) {
                // 顶部对齐占位标题栏
                ZStack {
                    WindowDragArea()
                    HStack(spacing: 8) {
                        CollapsedSidebarLeadingChrome()
                        Text(model.activeServer?.name ?? "frog")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                        Spacer()
                        RightSidebarToggleButton()
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: Theme.topBarHeight)
                Rectangle().fill(Theme.line).frame(height: 0.5)

                VStack(spacing: 10) {
                    if let s = model.activeServer {
                        switch s.status {
                        case .connecting:
                            ProgressView().controlSize(.small)
                            Text("正在连接「\(s.name)」…").foregroundStyle(Theme.fg3)
                        case .needsLogin:
                            Text("「\(s.name)」需要重新登录").foregroundStyle(Theme.fg3)
                            Button("重新登录") { model.sheet = .login(s.id) }
                                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                        case .offline(let e):
                            Text("「\(s.name)」暂时离线").foregroundStyle(Theme.fg2).fontWeight(.medium)
                            Text(e).font(.system(size: 12)).foregroundStyle(Theme.fg4)
                            Button("重试连接") { Task { await model.refresh(s) } }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        case .online:
                            Text("在左侧选择一个 Bot，或点击顶部切换到 Coding 模式").foregroundStyle(Theme.fg3)
                        }
                    } else {
                        Text("在左侧选择一个 Bot，或点击顶部切换到 Coding 模式").foregroundStyle(Theme.fg3)
                    }
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.canvas)
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .addServer:
            ServerSheet(mode: .add)
        case .login(let id):
            ServerSheet(mode: .login, server: model.server(id))
        case .editServer(let id):
            ServerSheet(mode: .edit, server: model.server(id))
        case .newBot(let id, let device):
            if let s = model.server(id) { BotEditorSheet(server: s, device: device) }
        case .editBot(let ref):
            if let s = model.server(ref.server) {
                BotEditorSheet(server: s, device: ref.device,
                               profile: s.devices.first(where: { $0.id == ref.device })?.bots.first(where: { $0.id == ref.bot }))
            }
        case .cliAuth(let id):
            if let s = model.server(id) { CLIAuthModalSheet(server: s) }
        case .proxyGateway(let id):
            if let s = model.server(id) { ProxyGatewayModalSheet(server: s) }
        case .newProject(let id):
            if let s = model.server(id) { MacNewProjectSheet(store: model.agyStore(for: s)) }
        case .projectFiles(let sid, let proj):
            if let s = model.server(sid) { MacProjectFilesSheet(server: s, project: proj) }
        }
    }
}

// MARK: - 右侧检查栏容器（Coding 模式全高展示文件树与项目；Bot 模式上半区为日程 / 定时 / 连接 / 资料，下半区常驻 AI 备忘录）

@MainActor
private struct RightInspectorColumn: View {
    @Environment(AppModel.self) private var model
    @AppStorage("mac.layout.goalsRatio") private var goalsRatio: Double = 0.36

    var body: some View {
        Group {
            if model.workspaceMode == .coding {
                RightCodingPanel(server: model.activeServer)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    let totalH = max(360, geo.size.height)
                    let bottomH = max(170, min(totalH - 200, totalH * CGFloat(goalsRatio)))
                    let topH = max(180, totalH - bottomH - 1)

                    VStack(spacing: 0) {
                        RightBotInspectorPanel(server: model.activeServer)
                            .frame(height: topH)
                            .clipped()

                        HorizontalSplitHandle(ratio: $goalsRatio, totalHeight: totalH)

                        RightMemoPanel(server: model.activeServer)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
                }
            }
        }
        .background(Theme.inspectorCanvas)
    }
}

// MARK: - 原生手势可拖拽分栏线（左右列宽 & 右栏上下比例）

@MainActor
private struct VerticalSplitHandle: View {
    @Binding var width: Double
    let minWidth: Double
    let maxWidth: Double
    let invert: Bool

    @State private var hovering = false
    @State private var cursorPushed = false
    @State private var startWidth: Double? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(hovering ? Theme.line2 : Theme.line)
                .frame(width: hovering ? 1.2 : 0.5)
        }
        .frame(width: 5)
        .padding(.horizontal, -2)
        .contentShape(Rectangle())
        .onHover { isHover in
            hovering = isHover
            if isHover && !cursorPushed {
                NSCursor.resizeLeftRight.push()
                cursorPushed = true
            } else if !isHover && cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .onDisappear {
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { val in
                    if startWidth == nil { startWidth = width }
                    let delta = invert ? -val.translation.width : val.translation.width
                    let next = (startWidth ?? width) + Double(delta)
                    width = min(maxWidth, max(minWidth, next))
                }
                .onEnded { _ in
                    startWidth = nil
                }
        )
        .zIndex(5)
    }
}

@MainActor
private struct HorizontalSplitHandle: View {
    @Binding var ratio: Double
    let totalHeight: CGFloat

    @State private var hovering = false
    @State private var cursorPushed = false
    @State private var startRatio: Double? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(hovering ? Theme.line2 : Theme.line)
                .frame(height: hovering ? 1.5 : 0.5)
            if hovering {
                Capsule()
                    .fill(Theme.fg4.opacity(0.65))
                    .frame(width: 28, height: 3)
            }
        }
        .frame(height: 7)
        .padding(.vertical, -3)
        .contentShape(Rectangle())
        .onHover { isHover in
            hovering = isHover
            if isHover && !cursorPushed {
                NSCursor.resizeUpDown.push()
                cursorPushed = true
            } else if !isHover && cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .onDisappear {
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { val in
                    if startRatio == nil { startRatio = ratio }
                    let deltaRatio = -Double(val.translation.height) / Double(max(300, totalHeight))
                    ratio = min(0.65, max(0.26, (startRatio ?? ratio) + deltaRatio))
                }
                .onEnded { _ in
                    startRatio = nil
                }
        )
        .zIndex(5)
    }
}

/// 还没有主机时的欢迎页：自动检测本机 Frog Bot，同时支持粘贴 froge2ee:// 连接码或远端 URL。
@MainActor
struct FirstRunView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                WindowDragArea()
            }
            .frame(height: Theme.topBarHeight)

            Spacer()

            VStack(spacing: 0) {
                FrogMark(size: 72)
                Text("欢迎使用 Frog Bot")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .padding(.top, 20)
                Text("连接你的本机或远程 Frog 宿主机，使用多 Bot 协同对话、Coding 工作台、个人日程与 AI 备忘录。")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg3)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.top, 8)
                Text("客户端 v\(ClientReleaseChecker.shared.currentVersion) · 适配服务端：\(VersionCompat.compatibleServerLabel)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.fg4)
                    .padding(.top, 6)

                if let local = model.detectedLocal {
                    let localCompat = VersionCompat.evaluateServerCompatibility(local.version.isEmpty ? nil : local.version)
                    HStack(spacing: 12) {
                        Circle().fill(Theme.statusOnline).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("发现本机 Frog Bot（\(local.url)）")
                                .font(.system(size: 13, weight: .semibold))
                            Text("\(local.version.isEmpty ? (local.authRequired ? "需要管理员密码登录" : "本机免密直连") : "\(local.version) · \(localCompat.label)")")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg3)
                        }
                        Spacer()
                        Button("立即接入") {
                            Task { await model.discoverLocalHost(manual: true) }
                        }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                    }
                    .padding(14)
                    .frame(maxWidth: 440)
                    .card(fill: Theme.s2, border: Theme.line2, radius: 12)
                    .padding(.top, 20)
                }

                HStack(spacing: 10) {
                    Button("添加主机 / 连接码…") { model.sheet = .addServer }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .controlSize(.large)
                    Button {
                        Task { await model.discoverLocalHost(manual: true) }
                    } label: {
                        HStack(spacing: 6) {
                            if model.scanningLocal { ProgressView().controlSize(.small) }
                            Text("扫描本机 Frog Bot")
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                    .controlSize(.large)
                    .disabled(model.scanningLocal)
                }
                .padding(.top, 22)

                if let msg = model.localScanMessage {
                    Text(msg)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                        .padding(.top, 10)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("还没在服务器安装？在 Linux / macOS 终端运行：")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                    HStack {
                        Text(installCommand)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Theme.fg2)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button { copy(installCommand) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(IconButtonStyle(size: 22))
                            .help("复制")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .frame(maxWidth: 520)
                .padding(.top, 36)
            }
            .padding(.horizontal, 40)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }

    private let installCommand = "curl -fsSL https://raw.githubusercontent.com/llc370219/frog-bot/main/scripts/install.sh | sudo bash"
}

/// 使用打包时嵌入的客户端图标。
@MainActor
struct FrogMark: View {
    var size: CGFloat

    var body: some View {
        Group {
            if Bundle.main.bundleURL.pathExtension == "app", let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: size, height: size)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            }
        }
        .frame(width: size, height: size)
    }
}
