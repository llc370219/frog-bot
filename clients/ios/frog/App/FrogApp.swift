import QuickLook
import SwiftUI
import UIKit
import UserNotifications

@main
struct FrogApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .active: model.becameActive()
            case .background: model.enterBackground()
            default: break
            }
        }
    }
}

/// 通知：App 在前台时也显示横幅（除非正看着那个对话）；点通知直接打开对应的 Bot。
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-frogScreen") {
            UNUserNotificationCenter.current().delegate = self
            return true
        }
        #endif
        Notifier.setup(delegate: self)
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let key = response.notification.request.content.userInfo["ref"] as? String
        await MainActor.run {
            if let key, let ref = BotRef(key: key) { AppModel.shared.open(ref) }
        }
    }
}

/// App 里的页面（导航栈的路径）
enum Nav: Hashable {
    case chat(BotRef)
    case memoEditor(server: UUID, memoID: String?)
    case projectDetail(server: UUID, projectID: String)
    case scheduler(BotRef)
    case knowledge(BotRef)
    case bot(BotRef)
    case channels(BotRef)
    case agy(UUID)
    case agyChat(server: UUID, sessionID: String, projectID: String, title: String)
    case settings
    case server(UUID)
    case cliAuth(UUID)
    case proxyGateway(UUID)
    case relay
    case notifications
    case sshHosts
    case sshKeys
    case sshKnownHosts
    case sshTerminal(UUID)
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @State private var path: [Nav] = []
    @State private var preview = FilePreview.shared

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            Group {
                if model.servers.isEmpty {
                    FirstRunView()
                } else {
                    HomeView(path: $path)
                }
            }
            .navigationDestination(for: Nav.self) { nav in
                switch nav {
                case .chat, .agyChat, .projectDetail, .memoEditor, .sshTerminal:
                    destination(nav)
                        .toolbar(.hidden, for: .navigationBar)
                default:
                    destination(nav)
                        .toolbar(.visible, for: .navigationBar)
                }
            }
        }
        .tint(Theme.accent)
        .toggleStyle(MonochromeToggleStyle())
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .addServer: ServerSheet(mode: .add)
            case .login(let id): ServerSheet(mode: .login, server: model.server(id))
            case .editServer(let id): ServerSheet(mode: .edit, server: model.server(id))
            case .newBot(let s, let d):
                if let server = model.server(s) { NewBotSheet(server: server, device: d) { ref in path = [.chat(ref)] } }
            case .editBot(let ref): NavigationStack { BotSettingsView(ref: ref) }
            }
        }
        .quickLookPreview(Binding(get: { preview.url }, set: { preview.url = $0 }))
        .alert("打不开文件", isPresented: Binding(get: { preview.error != nil }, set: { if !$0 { preview.error = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(preview.error ?? "")
        }
        .task { await debugScreen() }
        .onChange(of: model.pendingOpen) {
            guard let ref = model.pendingOpen else { return }
            model.pendingOpen = nil
            model.sheet = nil
            path = [.chat(ref)]
        }
    }

    /// 调试用：`-frogHost http://127.0.0.1:PORT -frogScreen bot|coding|schedule|scheduleGrid|memos|chat|tasks|settings|...`
    private func debugScreen() async {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let hi = args.firstIndex(of: "-frogHost"), hi + 1 < args.count {
            let hostAddr = args[hi + 1]
            if model.servers.isEmpty || !model.servers.contains(where: { $0.config.url == hostAddr }) {
                try? await model.connect(existing: nil, name: "本地调试", address: hostAddr, username: "admin", password: "")
            }
        }
        guard let i = args.firstIndex(of: "-frogScreen"), i + 1 < args.count else { return }
        let screen = args[i + 1]
        switch screen {
        case "bot":
            UserDefaults.standard.set(HomeTab.bot.rawValue, forKey: "home.tab"); return
        case "coding":
            UserDefaults.standard.set(true, forKey: Prefs.developerMode)
            UserDefaults.standard.set(true, forKey: Prefs.codingModeEnabled)
            UserDefaults.standard.set(HomeTab.coding.rawValue, forKey: "home.tab"); return
        case "schedule":
            DebugFlags.scheduleGrid = false
            UserDefaults.standard.set(HomeTab.schedule.rawValue, forKey: "home.tab"); return
        case "scheduleGrid":
            DebugFlags.scheduleGrid = true
            UserDefaults.standard.set(HomeTab.schedule.rawValue, forKey: "home.tab"); return
        case "memos", "projects":
            UserDefaults.standard.set(HomeTab.memos.rawValue, forKey: "home.tab"); return
        case "sshSettings":
            UserDefaults.standard.set(true, forKey: Prefs.developerMode)
            UserDefaults.standard.set(true, forKey: Prefs.sshEnabled)
            path = [.settings]; return
        case "sshHosts":
            UserDefaults.standard.set(true, forKey: Prefs.developerMode)
            UserDefaults.standard.set(true, forKey: Prefs.sshEnabled)
            path = [.sshHosts]; return
        case "sshKeys":
            UserDefaults.standard.set(true, forKey: Prefs.developerMode)
            UserDefaults.standard.set(true, forKey: Prefs.sshEnabled)
            if SSHStore.shared.keys.isEmpty {
                SSHStore.shared.generateEd25519Key(name: "主力 Ed25519", comment: "frog-ios", requireBiometrics: true)
            }
            path = [.sshKeys]; return
        case "sshTerminal":
            UserDefaults.standard.set(true, forKey: Prefs.developerMode)
            UserDefaults.standard.set(true, forKey: Prefs.sshEnabled)
            let targetID: UUID
            if let existing = SSHStore.shared.hosts.first {
                targetID = existing.id
            } else {
                let key = SSHStore.shared.keys.first ?? SSHStore.shared.generateEd25519Key(name: "主力 Ed25519", comment: "frog-ios", requireBiometrics: false)
                let demo = SSHHostProfile(id: UUID(), name: "测试服务器", host: "127.0.0.1", port: 22222, username: "dev", authKind: .key, keyID: key.id, startupCommand: "", lastConnectedAt: nil)
                SSHStore.shared.upsertHost(demo, password: nil)
                targetID = demo.id
            }
            path = [.sshHosts, .sshTerminal(targetID)]; return
        default: break
        }
        for _ in 0..<60 {
            if let s = model.servers.first, s.isOnline, let g = s.devices.first(where: { $0.id == "local" }),
               let b = g.bots.first, model.session(BotRef(server: s.id, device: g.id, bot: b.id))?.ready == true {
                let ref = BotRef(server: s.id, device: g.id, bot: b.id)
                switch screen {
                case "chat": path = [.chat(ref)]
                case "tasks": DebugFlags.openTray = true; path = [.chat(ref)]
                case "settings": path = [.settings]
                case "relay": path = [.settings, .relay]
                case "bot": path = [.chat(ref), .bot(ref)]
                case "channels": path = [.server(s.id), .channels(ref)]
                case "scheduler": path = [.chat(ref), .scheduler(ref)]
                default: break
                }
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        #endif
    }

    @ViewBuilder
    private func destination(_ nav: Nav) -> some View {
        switch nav {
        case .chat(let ref):
            if let s = model.session(ref) {
                ChatView(session: s, path: $path)
            } else {
                Unavailable(text: "这个 Bot 现在连不上。服务器离线或 Bot 已删除。")
            }
        case .memoEditor(let id, let memoID):
            if let s = model.server(id) {
                MemoEditorView(server: s, initialMemoID: memoID, path: $path)
            } else {
                Unavailable(text: "这台服务器已经移除了。")
            }
        case .projectDetail(let id, let projectID):
            if let s = model.server(id) {
                ProjectDetailView(server: s, projectID: projectID, path: $path)
            } else {
                Unavailable(text: "这台服务器已经移除了。")
            }
        case .scheduler(let ref):
            if let s = model.session(ref) { SchedulerView(session: s) } else { Unavailable(text: "这个 Bot 现在连不上。") }
        case .knowledge(let ref):
            if let s = model.session(ref) { KnowledgeView(session: s) } else { Unavailable(text: "这个 Bot 现在连不上。") }
        case .bot(let ref): BotSettingsView(ref: ref)
        case .channels(let ref):
            if let s = model.session(ref) { ChannelsView(session: s) } else { Unavailable(text: "这台服务器现在连不上。") }
        case .agy(let id):
            if let s = model.server(id) { AgyHomeView(server: s, path: $path) } else { Unavailable(text: "这台服务器已经移除了。") }
        case .agyChat(let id, let sid, let pid, let title):
            if let s = model.server(id) { AgyChatView(server: s, sessionID: sid, projectID: pid, title: title, path: $path) }
            else { Unavailable(text: "这台服务器已经移除了。") }
        case .settings: SettingsView(path: $path)
        case .server(let id):
            if let s = model.server(id) { ServerSettingsView(server: s, path: $path) } else { Unavailable(text: "这台服务器已经移除了。") }
        case .cliAuth(let id):
            if let s = model.server(id) { CLIAuthView(server: s) } else { Unavailable(text: "这台服务器已经移除了。") }
        case .proxyGateway(let id):
            if let s = model.server(id) { ProxyGatewayView(server: s) } else { Unavailable(text: "这台服务器已经移除了。") }
        case .relay: RelaySettingsView()
        case .notifications: NotificationSettingsView()
        case .sshHosts: SSHHostsView(path: $path)
        case .sshKeys: SSHKeysView()
        case .sshKnownHosts: SSHKnownHostsView()
        case .sshTerminal(let hostID): SSHTerminalView(hostID: hostID, path: $path)
        }
    }
}

struct Unavailable: View {
    let text: String
    var body: some View {
        ContentUnavailableView(text, systemImage: "wifi.exclamationmark")
    }
}

/// 首次打开欢迎页：黑白灰极简风，扫码 / 粘贴连接码 / 手动连接主机。
struct FirstRunView: View {
    @Environment(AppModel.self) private var model
    @State private var showingScanner = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            FrogMark(size: 84)
            Text("frog")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.fg)
                .padding(.top, 18)

            VStack(spacing: 12) {
                Button {
                    Haptics.tap()
                    showingScanner = true
                } label: {
                    Label("扫码连接", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(busy)

                Button {
                    pastePair()
                } label: {
                    Label(busy ? "正在连接…" : "粘贴连接码", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .secondary))
                .disabled(busy)

                Button { model.sheet = .addServer } label: {
                    Text("手动连接")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                        .padding(.top, 6)
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            .padding(.top, 36)

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
                    .multilineTextAlignment(.center)
                    .padding(.top, 14)
            }

            Spacer()
        }
        .frame(maxWidth: 360)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.homeCanvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingScanner) {
            QRScannerSheet { code in
                showingScanner = false
                pair(code)
            }
        }
    }

    private func pastePair() {
        Haptics.tap()
        guard let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "剪贴板为空"
            return
        }
        pair(clip)
    }

    private func pair(_ raw: String) {
        busy = true
        error = nil
        Task {
            do {
                try await model.connectWithPairCode(raw)
                Haptics.success()
            } catch {
                self.error = error.localizedDescription
                Haptics.error()
            }
            busy = false
        }
    }
}

@MainActor
enum DebugFlags {
    static var openTray = false
    static var scheduleGrid = false
}
