import AppKit
import SwiftUI

/// 打包进 App 的静态图片资源（Bot 头像、Agent 图标），同时兼容开发态 `swift run` 从仓库 assets 读取。
@MainActor
enum BundledImage {
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    private static let searchRoots: [URL] = {
        var roots: [URL] = []
        if let res = Bundle.main.resourceURL { roots.append(res) }
        let fm = FileManager.default
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        roots.append(cwd.appendingPathComponent("assets", isDirectory: true))
        roots.append(cwd.appendingPathComponent("../../assets", isDirectory: true).standardizedFileURL)
        if let exe = Bundle.main.executableURL {
            var cur = exe.deletingLastPathComponent()
            for _ in 0..<6 {
                let candidate = cur.appendingPathComponent("assets", isDirectory: true)
                if fm.fileExists(atPath: candidate.path) {
                    roots.append(candidate)
                    break
                }
                cur = cur.deletingLastPathComponent()
            }
        }
        return roots
    }()

    static func named(_ relative: String) -> NSImage? {
        if let img = cache[relative] { return img }
        if missing.contains(relative) { return nil }
        for root in searchRoots {
            let url = root.appendingPathComponent(relative)
            if let img = NSImage(contentsOf: url), img.isValid {
                cache[relative] = img
                return img
            }
        }
        missing.insert(relative)
        return nil
    }
}

/// Bot 头像：内置 224 张线条涂鸦，同步 iOS 端圆形极简视觉（浅色直融画布，深色配柔和浅灰圆底保证线条锐利）。
@MainActor
struct BotAvatar: View {
    @Environment(\.colorScheme) private var colorScheme
    let client: ServerClient?
    let profile: BotProfile
    var size: CGFloat = 28
    var forceCircleBacking: Bool = false

    private static let count = 224

    static func file(_ profile: BotProfile) -> String {
        let n = (profile.avatarSlot ?? slot(profile.id)) % count
        return "avatar-" + String(format: "%03d", n + 1) + ".webp"
    }

    /// 基于 FNV-1a 的稳定槽位映射
    static func slot(_ id: String) -> Int {
        var h: UInt32 = 0x811c9dc5
        for u in id.utf16 { h = (h ^ UInt32(u)) &* 0x01000193 }
        return Int(h % UInt32(count))
    }

    var body: some View {
        let file = Self.file(profile)
        let isDark = (colorScheme == .dark)
        let bundled = BundledImage.named("bot-avatars/" + file)
        let needsBacking = isDark || forceCircleBacking
        let circleFill: Color = needsBacking
            ? Color(nsColor: NSColor(hex: isDark ? 0xededf0 : 0xffffff))
            : (bundled != nil ? .clear : Theme.s2)

        Group {
            if let img = bundled {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .blendMode(.multiply)
            } else {
                Text(String(profile.name.prefix(1)))
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(isDark && !needsBacking ? Theme.fg2 : Color.black.opacity(0.6))
            }
        }
        .padding(needsBacking ? size * 0.06 : size * 0.02)
        .frame(width: size, height: size)
        .background(circleFill, in: Circle())
        .clipShape(Circle())
    }
}

/// 内置 Frog 的默认头像（avatar-003）
@MainActor
struct FrogAgentAvatar: View {
    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 24

    var body: some View {
        let isDark = (colorScheme == .dark)
        Group {
            if let img = BundledImage.named("bot-avatars/avatar-003.webp") {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .blendMode(.multiply)
            } else {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
            }
        }
        .padding(isDark ? size * 0.06 : size * 0.02)
        .frame(width: size, height: size)
        .background(isDark ? Color(nsColor: NSColor(hex: 0xededf0)) : Color.clear, in: Circle())
        .clipShape(Circle())
    }
}

/// Agent CLI 的图标（codex / claude / pi / grok / agy）
@MainActor
struct AgentIcon: View {
    let id: String
    var client: ServerClient?
    var size: CGFloat = 22

    private var file: String {
        switch id.lowercased() {
        case "agy", "antigravity": return "agy.png"
        case "claude", "claude-code": return "claude.png"
        case "codex", "openai": return "codex.png"
        case "gemini", "gemini-cli": return "gemini.png"
        case "opencode": return "opencode.png"
        case "grok", "grok-cli": return "grok.png"
        case "pi": return "pi.png"
        default: return "\(id.lowercased()).png"
        }
    }

    var body: some View {
        Group {
            if let img = BundledImage.named("agent-icons/" + file) {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }

    private var fallback: some View {
        Image(systemName: "terminal")
            .font(.system(size: size * 0.55))
            .foregroundStyle(Theme.fg3)
    }
}

/// 带登录 Cookie 的图片加载（AsyncImage 不能加请求头）
@MainActor
struct RemoteImage<Placeholder: View>: View {
    let client: ServerClient
    let path: String
    var query: [URLQueryItem] = []
    var contentMode: ContentMode = .fit
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? ImageCache.shared.cached(ImageCache.shared.key(client, path: path, query: query)) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: path) {
            image = await ImageCache.shared.load(client, path: path, query: query)
        }
    }
}
