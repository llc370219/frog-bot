import AppKit
import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

// MARK: - 客户端更新检查（Sparkle 正式签名版优先；无签名公钥的本地/预览版自动回退到 GitHub Releases 实时检查）

@MainActor
@Observable
final class ClientReleaseChecker {
    static let shared = ClientReleaseChecker()

    var checking = false
    var statusText: String?
    var hasUpdate = false
    var releaseURL: URL?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    func checkGitHubRelease() async {
        guard !checking else { return }
        checking = true
        statusText = "正在检查最新版本…"
        hasUpdate = false
        releaseURL = nil
        defer { checking = false }

        struct GHRelease: Decodable {
            let tag_name: String
            let html_url: String?
            let draft: Bool?
            let prerelease: Bool?
        }

        do {
            let includeBeta = currentVersion.contains("-")
            let endpoint = includeBeta
                ? "https://api.github.com/repos/llc370219/frog-bot/releases?per_page=20"
                : "https://api.github.com/repos/llc370219/frog-bot/releases/latest"
            var req = URLRequest(url: URL(string: endpoint)!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("frog-macos/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 12
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                statusText = "检查失败，请稍后重试"
                return
            }
            let picked: GHRelease?
            if includeBeta {
                let list = try JSONDecoder().decode([GHRelease].self, from: data)
                picked = list.first(where: { $0.draft != true && ($0.tag_name.hasPrefix("clients-v") || $0.tag_name.hasPrefix("v")) })
            } else {
                picked = try JSONDecoder().decode(GHRelease.self, from: data)
            }
            guard let rel = picked else {
                statusText = "已是最新版本（v\(currentVersion)）"
                return
            }
            let latestTag = rel.tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let u = rel.html_url { releaseURL = URL(string: u) }
            if VersionCompat.isSemverNewer(current: currentVersion, candidate: latestTag) {
                hasUpdate = true
                statusText = "发现新版本 \(latestTag)"
            } else {
                hasUpdate = false
                statusText = "已是最新版本（v\(currentVersion)）"
            }
        } catch {
            statusText = "检查失败：\(error.localizedDescription)"
        }
    }
}

/// 始终可用的客户端版本与检查更新行（未嵌入 Sparkle 公钥的预览/本地版也会展示并支持一键检查 GitHub Release）
@MainActor
struct FallbackClientUpdateRow: View {
    @State private var checker = ClientReleaseChecker.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FormRow(title: "客户端版本") {
                Text("frog \(checker.currentVersion)")
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(Theme.fg3)

                if checker.hasUpdate, let url = checker.releaseURL {
                    Button("前往下载") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                }

                Button {
                    Task { await checker.checkGitHubRelease() }
                } label: {
                    HStack(spacing: 4) {
                        if checker.checking {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 10.5))
                        }
                        Text(checker.checking ? "检查中…" : "检查更新")
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                .disabled(checker.checking)
            }

            if let msg = checker.statusText {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundStyle(checker.hasUpdate ? Theme.statusOnline : Theme.fg4)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
    }
}

#if canImport(Sparkle)
private struct ClientUpdaterKey: EnvironmentKey {
    static let defaultValue: SPUUpdater? = nil
}

extension EnvironmentValues {
    var clientUpdater: SPUUpdater? {
        get { self[ClientUpdaterKey.self] }
        set { self[ClientUpdaterKey.self] = newValue }
    }
}

private final class ClientUpdateMenuState: ObservableObject {
    @Published var canCheck = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }
}

struct ClientUpdateMenuItem: View {
    @StateObject private var state: ClientUpdateMenuState
    let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _state = StateObject(wrappedValue: ClientUpdateMenuState(updater: updater))
    }

    var body: some View {
        Button("检查客户端更新…", action: updater.checkForUpdates)
            .disabled(!state.canCheck)
    }
}

/// 设置 › 通用 里的「客户端版本」行：版本号 + 检查更新按钮（和应用菜单里的「检查客户端更新…」是同一个动作）
struct ClientUpdateRow: View {
    @StateObject private var state: ClientUpdateMenuState
    let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _state = StateObject(wrappedValue: ClientUpdateMenuState(updater: updater))
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    var body: some View {
        FormRow(title: "客户端版本") {
            Text("frog \(version)")
                .font(.system(size: 12.5))
                .monospacedDigit()
                .foregroundStyle(Theme.fg3)
            Button {
                updater.checkForUpdates()
            } label: {
                Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            .disabled(!state.canCheck)
        }
    }
}

struct ClientUpdatePreference: View {
    let updater: SPUUpdater
    @State private var automaticallyChecks: Bool

    init(updater: SPUUpdater) {
        self.updater = updater
        _automaticallyChecks = State(initialValue: updater.automaticallyChecksForUpdates)
    }

    var body: some View {
        FormRow(title: "自动检查客户端更新") {
            Toggle("自动检查客户端更新", isOn: $automaticallyChecks)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .onChange(of: automaticallyChecks) {
            if updater.automaticallyChecksForUpdates != automaticallyChecks {
                updater.automaticallyChecksForUpdates = automaticallyChecks
            }
        }
        .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { automaticallyChecks = $0 }
    }
}
#endif
