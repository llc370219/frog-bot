import AppKit
import SwiftUI

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255,
                  alpha: alpha)
    }
}

extension Color {
    /// 随系统浅色 / 深色模式自动切换的颜色。
    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkAlpha ?? alpha)
                : NSColor(hex: light, alpha: alpha)
        })
    }
}

/// 极简黑白灰原生 macOS 配色（对齐 iOS 端与现代桌面工作台质感）：
/// 中性浅灰/炭黑画布、克制分隔线、纯黑白高对比主强调色；仅在在线状态、未读数、风险审批与日程今日标记处保留语义色。
enum Theme {
    // 底色
    static let canvas = Color.dynamic(0xffffff, 0x19191b)
    static let sidebarCanvas = Color.dynamic(0xf6f6f8, 0x202022)
    static let inspectorCanvas = Color.dynamic(0xf9f9fb, 0x1d1d1f)
    static let s1 = Color.dynamic(0xffffff, 0x202022)
    static let s2 = Color.dynamic(0xf2f2f5, 0x27272a)          // 卡片 / 输入框底
    static let s3 = Color.dynamic(0x000000, 0xffffff, alpha: 0.075, darkAlpha: 0.10) // 选中
    static let hover = Color.dynamic(0x000000, 0xffffff, alpha: 0.045, darkAlpha: 0.06)
    static let composer = Color.dynamic(0xffffff, 0x252528)
    static let bubble = Color.dynamic(0xf0f1f4, 0x2b2b2f)
    static let code = Color.dynamic(0xf3f3f6, 0x242427)
    static let button = Color.dynamic(0xffffff, 0x38383c)

    // 顶部模式切换器（对齐截图中的深炭灰内嵌胶囊风格）
    static let segmentTrack = Color.dynamic(0xe9e9ed, 0x2d2d30)
    static let segmentActive = Color.dynamic(0xffffff, 0x4c4c51)
    static let segmentActiveBorder = Color.dynamic(0x000000, 0xffffff, alpha: 0.09, darkAlpha: 0.18)

    // 文字
    static let fg = Color.dynamic(0x1d1d1f, 0xf2f2f5)
    static let fg2 = Color.dynamic(0x3a3a3c, 0xcacace)
    static let fg3 = Color.dynamic(0x6e6e73, 0x8e8e94)
    static let fg4 = Color.dynamic(0x8a8a8e, 0x717177)

    // 线
    static let line = Color.dynamic(0x000000, 0xffffff, alpha: 0.085, darkAlpha: 0.085)
    static let line2 = Color.dynamic(0x000000, 0xffffff, alpha: 0.14, darkAlpha: 0.16)

    // 主强调色：纯黑白灰高对比
    static let accent = Color.dynamic(0x1d1d1f, 0xf2f2f5)
    static let accentHover = Color.dynamic(0x333336, 0xdcdcde)
    static let onAccent = Color.dynamic(0xffffff, 0x161618)
    static let accentSoft = Color.dynamic(0x000000, 0xffffff, alpha: 0.075, darkAlpha: 0.12)

    // 克制语义色
    static let ok = Color.dynamic(0x28b850, 0x30d158)
    static let statusOnline = Color.dynamic(0x28b850, 0x30d158)
    static let unreadBadge = Color.dynamic(0x007aff, 0x2f76f6)
    static let warn = Color.dynamic(0x9a5500, 0xe5a93b)
    static let warnDot = Color.dynamic(0xd97706, 0xf59e0b)
    static let warnSoft = Color.dynamic(0xd97706, 0xf59e0b, alpha: 0.11, darkAlpha: 0.15)
    static let danger = Color.dynamic(0xc4161c, 0xff6961)
    static let dangerSoft = Color.dynamic(0xc4161c, 0xff6961, alpha: 0.09, darkAlpha: 0.14)
    static let notionRed = Color(red: 0.89, green: 0.37, blue: 0.32)
    static let personalBlue = Color(red: 0.36, green: 0.52, blue: 0.72)

    static let shadow = Color.dynamic(0x000000, 0x000000, alpha: 0.10, darkAlpha: 0.45)

    static let contentWidth: CGFloat = 700
    /// 顶部标题栏统一高度（对齐 macOS 26/27 unifiedCompact 原生红绿灯中心 20pt）
    static let topBarHeight: CGFloat = 40
    static let mono = Font.system(size: 12, design: .monospaced)
}

// MARK: 常用小部件

/// 扁平卡片：浅灰底、圆角；需要强调时加一圈细边。
struct CardBackground: ViewModifier {
    var fill: Color = Theme.s2
    var border: Color? = nil
    var radius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                if let border {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1)
                }
            }
    }
}

extension View {
    func card(fill: Color = Theme.s2, border: Color? = nil, radius: CGFloat = 12) -> some View {
        modifier(CardBackground(fill: fill, border: border, radius: radius))
    }
}

/// macOS 风格的按钮：默认（绿色实心）、普通（白底细边）、危险（红字）、安静（无底）。
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger, quiet }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PushBody(configuration: configuration, kind: kind, compact: compact)
    }

    private struct PushBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: kind == .primary ? .medium : .regular))
                .lineLimit(1)
                .padding(.horizontal, compact ? 9 : 12)
                .frame(height: compact ? 22 : 26)
                .foregroundStyle(foreground)
                .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    if kind == .secondary || kind == .danger {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5)
                    }
                }
                .shadow(color: kind == .quiet ? .clear : Theme.shadow.opacity(0.6), radius: 0.75, y: 0.5)
                .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }

        private var foreground: Color {
            switch kind {
            case .primary: return Theme.onAccent
            case .secondary: return Theme.fg
            case .danger: return Theme.danger
            case .quiet: return configuration.isPressed ? Theme.fg : Theme.fg3
            }
        }

        private var background: Color {
            switch kind {
            case .primary: return configuration.isPressed ? Theme.accentHover : Theme.accent
            case .secondary, .danger: return Theme.button
            case .quiet: return configuration.isPressed ? Theme.hover : .clear
            }
        }
    }
}

/// 只有图标的小按钮
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 26
    var tint: Color = Theme.fg3

    func makeBody(configuration: Configuration) -> some View {
        IconBody(configuration: configuration, size: size, tint: tint)
    }

    private struct IconBody: View {
        let configuration: ButtonStyleConfiguration
        let size: CGFloat
        let tint: Color
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: size * 0.5, weight: .regular))
                .foregroundStyle(configuration.isPressed ? Theme.fg : tint)
                .frame(width: size, height: size)
                .background(configuration.isPressed ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(Rectangle())
        }
    }
}

/// 小标签（风险等级、状态等）
@MainActor
struct Chip: View {
    var text: String
    var systemImage: String? = nil
    var tint: Color = Theme.fg3
    var fill: Color = Theme.s2

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .semibold)) }
            Text(text)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(fill, in: Capsule())
    }
}

/// 描边小胶囊（「默认渠道」「当前选择」）
@MainActor
struct OutlinePill: View {
    var text: String
    var systemImage: String? = nil
    var tint: Color = Theme.fg3

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9, weight: .bold)) }
            Text(text)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .overlay(Capsule().strokeBorder(tint == Theme.fg3 ? Theme.line2 : tint, lineWidth: 1))
    }
}

/// 三个跳动的小点：正在输入
@MainActor
struct TypingDots: View {
    var color: Color = Theme.fg4
    var size: CGFloat = 6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: size * 0.7) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 1000 / 1200 + Double(i) * -0.125).truncatingRemainder(dividingBy: 1)
                    let p = phase < 0 ? phase + 1 : phase
                    let lift = p < 0.4 ? sin(p / 0.4 * .pi) : 0
                    Circle()
                        .fill(color)
                        .frame(width: size, height: size)
                        .opacity(0.35 + 0.65 * lift)
                        .offset(y: -2 * lift)
                }
            }
        }
        .frame(height: size + 4)
    }
}

/// 一闪一闪的圆点（正在工作）
@MainActor
struct PulseDot: View {
    var color: Color = Theme.accent
    var size: CGFloat = 6
    @State private var on = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(on ? 0.3 : 1)
            .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

/// 细线转圈（运行中）
@MainActor
struct Spinner: View {
    var size: CGFloat = 14
    var tint: Color = Theme.fg3

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let angle = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360
            ZStack {
                Circle().stroke(Theme.line2, lineWidth: 1.5)
                Circle().trim(from: 0, to: 0.25).stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .rotationEffect(.degrees(angle))
            }
        }
        .frame(width: size, height: size)
    }
}

/// 出现时轻轻上浮
struct Rise: ViewModifier {
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 4)
            .onAppear { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
    }
}

extension View {
    func rise() -> some View { modifier(Rise()) }
}

/// 设置页里的分组：白底圆角（系统设置的样式）。行之间用 RowDivider() 隔开。
@MainActor
struct FormGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(Theme.groupFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

@MainActor
struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 0.5).padding(.horizontal, 12) }
}

/// 设置分组里的一行：左边标题，右边内容
@MainActor
struct FormRow<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.fg)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
    }
}

extension Theme {
    /// 设置窗口里分组的底色（窗口底是浅灰，分组是白色）
    static let groupFill = Color.dynamic(0xffffff, 0x2a2a2c)
    static let settingsBG = Color.dynamic(0xf5f5f6, 0x1e1e1e)
}

/// 苹果美学分段选择器（柔和凹槽轨道 + 滑动高光滑块 + 固定紧凑高度，避免 Capsule 在 ZStack 中撑大）
@MainActor
struct AppleSegmentedControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var compact: Bool = false
    var icon: ((Option) -> String?)? = nil
    var title: (Option) -> String

    @Namespace private var thumbNS

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { opt in
                let active = selection == opt
                Button {
                    guard selection != opt else { return }
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = opt
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let sym = icon?(opt) {
                            Image(systemName: sym)
                                .font(.system(size: compact ? 10 : 10.5, weight: active ? .semibold : .regular))
                        }
                        Text(title(opt))
                            .font(.system(size: compact ? 11 : 11.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? Theme.fg : Theme.fg3)
                    .padding(.horizontal, compact ? 8 : 10)
                    .frame(height: compact ? 22 : 24)
                    .background {
                        if active {
                            Capsule()
                                .fill(Theme.segmentActive)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [Theme.segmentActiveBorder, Theme.line.opacity(0.4)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.65
                                        )
                                )
                                .shadow(color: Theme.shadow.opacity(0.28), radius: 1.5, y: 0.5)
                                .matchedGeometryEffect(id: "apple-seg-thumb", in: thumbNS)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .padding(2)
        .background(Theme.segmentTrack, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Theme.line, lineWidth: 0.5)
        )
        .fixedSize()
    }
}

/// 苹果美学轻透胶囊选择芯片（用于多选/单选筛选，避免生硬的纯白反色块）
@MainActor
struct AppleFilterChip: View {
    let title: String
    var icon: AnyView? = nil
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let icon { icon }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? Theme.fg : (hovering ? Theme.fg2 : Theme.fg3))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(active ? Theme.segmentActive : (hovering ? Theme.hover : Theme.s2.opacity(0.65)))
            )
            .overlay(
                Capsule()
                    .strokeBorder(active ? Theme.segmentActiveBorder : Theme.line.opacity(0.7), lineWidth: 0.6)
            )
            .shadow(color: active ? Theme.shadow.opacity(0.25) : .clear, radius: 1.5, y: 0.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 紧凑黑白灰开关（同步 iOS 端 MonochromeSwitch 风格）
@MainActor
struct MonochromeSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Theme.accent : Theme.s3)
                    .frame(width: 30, height: 17)
                    .overlay(
                        Capsule()
                            .strokeBorder(isOn ? Color.clear : Theme.line2, lineWidth: 0.5)
                    )
                Circle()
                    .fill(isOn ? Theme.onAccent : Theme.fg3)
                    .frame(width: 13, height: 13)
                    .padding(2)
                    .shadow(color: .black.opacity(0.16), radius: 1.5, x: 0, y: 0.5)
            }
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 允许在自定义隐藏标题栏区域原生拖拽窗口（而不影响下方内容与关系图拖拽）。
@MainActor
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragNSView { DragNSView() }
    func updateNSView(_ nsView: DragNSView, context: Context) {}

    final class DragNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.zoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// 配置主窗口为透明全尺寸标题栏，让红黄绿窗口按钮自然融入顶部自定义导航栏。
@MainActor
struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let win = view.window {
                configure(win)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let win = nsView.window {
            configure(win)
        }
    }

    private func configure(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        // 挂载透明 unifiedCompact NSToolbar，让红绿灯按 macOS 26/27 同心圆角布局并垂直居中于 40pt 顶栏
        if window.toolbar == nil {
            let toolbar = NSToolbar(identifier: "io.github.llc370219.frog.mainToolbar")
            toolbar.showsBaselineSeparator = false
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        }
        if window.toolbarStyle != .unifiedCompact {
            window.toolbarStyle = .unifiedCompact
        }
    }
}
