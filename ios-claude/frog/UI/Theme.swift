import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255,
                  green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255,
                  alpha: alpha)
    }
}

extension Color {
    /// 随系统浅色 / 深色模式自动切换的颜色
    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil) -> Color {
        Color(uiColor: UIColor { t in
            t.userInterfaceStyle == .dark ? UIColor(hex: dark, alpha: darkAlpha ?? alpha) : UIColor(hex: light, alpha: alpha)
        })
    }
}

/// 极简黑白灰配色（中性画布 + 黑白主强调色，无绿色、无多余彩色），仅在风险确认与危险操作时保留克制语义色。
enum Theme {
    static let canvas = Color(uiColor: .systemBackground)
    /// 主画布：深色为沉静炭黑（参考 Notion / 现代 iOS 暗黑质感），浅色为纯净白
    static let homeCanvas = Color.dynamic(0xffffff, 0x191919)
    static let grouped = Color(uiColor: .systemGroupedBackground)
    static let s1 = Color(uiColor: .secondarySystemGroupedBackground)
    static let s2 = Color.dynamic(0xf3f3f5, 0x232326)          // 卡片底
    static let s3 = Color.dynamic(0x000000, 0xffffff, alpha: 0.07, darkAlpha: 0.11)
    static let bubble = Color.dynamic(0xf1f1f4, 0x262629)
    /// 聊天页用户消息气泡：柔和中性灰，阅读舒适无视觉压迫
    static let userBubble = Color.dynamic(0xf0f1f4, 0x2a2a2e)
    static let code = Color.dynamic(0xf4f4f6, 0x212124)
    static let field = Color.dynamic(0xffffff, 0x242426)

    /// 顶部/底部悬浮毛玻璃控件底色与高光描边
    static let glassFill = Color.dynamic(0xf3f3f6, 0x242426, alpha: 0.92, darkAlpha: 0.92)
    static let glassActiveFill = Color.dynamic(0xeaeaee, 0x2f2f33, alpha: 0.96, darkAlpha: 0.96)
    static let glassStrokeTop = Color.dynamic(0x000000, 0xffffff, alpha: 0.10, darkAlpha: 0.16)
    static let glassStrokeBottom = Color.dynamic(0x000000, 0xffffff, alpha: 0.04, darkAlpha: 0.04)

    static let fg = Color.dynamic(0x1d1d1f, 0xf2f2f5)
    static let fg2 = Color.dynamic(0x3a3a3c, 0xc8c8ce)
    static let fg3 = Color.dynamic(0x6e6e73, 0x8e8e93)
    static let fg4 = Color.dynamic(0x8a8a8e, 0x737378)

    static let line = Color.dynamic(0x000000, 0xffffff, alpha: 0.08, darkAlpha: 0.09)
    static let line2 = Color.dynamic(0x000000, 0xffffff, alpha: 0.15, darkAlpha: 0.16)

    /// 全局主强调色：纯粹黑白灰高对比（浅色为深墨黑，深色为纯净白）
    static let accent = Color.dynamic(0x1d1d1f, 0xf2f2f5)
    static let onAccent = Color.dynamic(0xffffff, 0x161618)
    static let accentSoft = Color.dynamic(0x000000, 0xffffff, alpha: 0.07, darkAlpha: 0.12)
    /// 保留别名以兼容已有引用，统一为黑白灰主操作色
    static let primaryBlue = Color.dynamic(0x1d1d1f, 0xf2f2f5)

    /// 完成/在线/运行态（控件保持黑白灰；仅真实在线/运行状态点与未读消息徽章使用语义色）
    static let ok = Color.dynamic(0x3a3a3c, 0xd1d1d6)
    static let statusOnline = Color.dynamic(0x28b850, 0x30d158)
    static let unreadBadge = Color.dynamic(0x007aff, 0x2f76f6)
    static let warn = Color.dynamic(0x9a5500, 0xe5a93b)
    static let warnDot = Color.dynamic(0xd97706, 0xf59e0b)
    static let warnSoft = Color.dynamic(0xd97706, 0xf59e0b, alpha: 0.11, darkAlpha: 0.15)
    static let danger = Color.dynamic(0xc4161c, 0xff6961)
    static let dangerSoft = Color.dynamic(0xc4161c, 0xff6961, alpha: 0.09, darkAlpha: 0.14)

    static let mono = Font.system(size: 13, design: .monospaced)
    /// iPad 上聊天内容的最大宽度
    static let contentWidth: CGFloat = 760
}

// MARK: 常用小部件

struct CardBackground: ViewModifier {
    var fill: Color = Theme.s2
    var border: Color? = nil
    var radius: CGFloat = 14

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
    func card(fill: Color = Theme.s2, border: Color? = nil, radius: CGFloat = 14) -> some View {
        modifier(CardBackground(fill: fill, border: border, radius: radius))
    }
}

/// 胶囊按钮：主要（绿色实心）、普通（浅灰底）、危险（红字）
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, danger }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, compact: compact)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 14 : 15, weight: kind == .primary ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, compact ? 12 : 16)
                .frame(minHeight: compact ? 32 : 40)
                .foregroundStyle(kind == .primary ? Theme.onAccent : kind == .danger ? Theme.danger : Theme.fg)
                .background(kind == .primary ? Theme.accent : Theme.s3, in: Capsule())
                .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(Capsule())
        }
    }
}

/// 小标签（风险等级、状态等）
struct Chip: View {
    var text: String
    var systemImage: String? = nil
    var tint: Color = Theme.fg3
    var fill: Color = Theme.s2

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .semibold)) }
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(fill, in: Capsule())
    }
}

/// 描边小胶囊（「默认」「当前选择」）
struct OutlinePill: View {
    var text: String
    var systemImage: String? = nil
    var tint: Color = Theme.fg3

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 10, weight: .bold)) }
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .overlay(Capsule().strokeBorder(tint == Theme.fg3 ? Theme.line2 : tint, lineWidth: 1))
    }
}

/// 三个跳动的小点：正在输入
struct TypingDots: View {
    var color: Color = Theme.fg4
    var size: CGFloat = 7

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

/// 细线转圈（运行中）
struct Spinner: View {
    var size: CGFloat = 16
    var tint: Color = Theme.fg3

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let angle = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360
            ZStack {
                Circle().stroke(Theme.line2, lineWidth: 1.75)
                Circle().trim(from: 0, to: 0.25).stroke(tint, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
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
            .offset(y: shown ? 0 : 5)
            .onAppear { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
    }
}

extension View {
    func rise() -> some View { modifier(Rise()) }
}

/// 自动换行的横向排列（工具标签、选项按钮用）
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

@MainActor
func copy(_ text: String) {
    UIPasteboard.general.string = text
    Haptics.tap()
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

/// 一行说明文字（设置页、空状态）
struct Note: View {
    var text: String
    var tone: Color = Theme.fg3
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(tone)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 共享毛玻璃悬浮控件与边缘右滑返回

enum GlassShapeKind {
    case circle
    case capsule
    case rounded(CGFloat)
}

struct GlassControlModifier: ViewModifier {
    let shape: GlassShapeKind
    let elevated: Bool

    func body(content: Content) -> some View {
        let fill = elevated ? Theme.glassActiveFill : Theme.glassFill
        let topAlpha: Double = elevated ? 1.0 : 0.65
        let strokeGradient = LinearGradient(
            colors: [Theme.glassStrokeTop.opacity(topAlpha), Theme.glassStrokeBottom],
            startPoint: .top,
            endPoint: .bottom
        )

        switch shape {
        case .circle:
            content
                .background(
                    Circle()
                        .fill(fill)
                        .shadow(color: .black.opacity(elevated ? 0.22 : 0.14), radius: elevated ? 10 : 6, x: 0, y: 2)
                )
                .overlay(
                    Circle()
                        .strokeBorder(strokeGradient, lineWidth: 0.75)
                )
        case .capsule:
            content
                .background(
                    Capsule()
                        .fill(fill)
                        .shadow(color: .black.opacity(elevated ? 0.22 : 0.14), radius: elevated ? 10 : 6, x: 0, y: 2)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(strokeGradient, lineWidth: 0.75)
                )
        case .rounded(let radius):
            content
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(fill)
                        .shadow(color: .black.opacity(elevated ? 0.22 : 0.14), radius: elevated ? 10 : 6, x: 0, y: 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(strokeGradient, lineWidth: 0.75)
                )
        }
    }
}

extension View {
    func glassControl(shape: GlassShapeKind, elevated: Bool = false) -> some View {
        modifier(GlassControlModifier(shape: shape, elevated: elevated))
    }

    /// 隐藏默认导航栏后，恢复系统左侧边缘右滑返回手势
    func enableInteractivePop() -> some View {
        background(InteractivePopEnabler())
    }
}

struct GlassPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// 纯黑白灰极简开关（完全避免系统默认绿色的 Toggle）
struct MonochromeSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Theme.accent : Theme.s3)
                    .frame(width: 42, height: 24)
                    .overlay(
                        Capsule()
                            .strokeBorder(isOn ? Color.clear : Theme.line2, lineWidth: 0.5)
                    )

                Circle()
                    .fill(isOn ? Theme.onAccent : Theme.fg3)
                    .frame(width: 18, height: 18)
                    .padding(3)
                    .shadow(color: .black.opacity(0.16), radius: 2, x: 0, y: 1)
            }
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
    }
}

/// 全局 Toggle 样式：把所有设置表单、弹窗中的开关统一为纯黑白灰开关，避免系统绿色。
struct MonochromeToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 8)
            MonochromeSwitch(isOn: configuration.$isOn)
        }
    }
}

private struct InteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ uiViewController: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            enable()
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enable()
        }
        private func enable() {
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }
}
