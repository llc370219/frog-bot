import SwiftUI

/// 轻量 Markdown：段落、标题、列表、引用、代码块、分隔线；行内的粗体、斜体、代码、链接交给系统解析。
enum MDBlock: Hashable {
    case paragraph(String)
    case heading(Int, String)
    case code(String, String)
    case list(ordered: Bool, start: Int, items: [String])
    case quote(String)
    case rule
}

enum Markdown {
    private final class Box { let blocks: [MDBlock]; init(_ b: [MDBlock]) { blocks = b } }
    private static let cache = NSCache<NSString, Box>()

    static func blocks(_ text: String) -> [MDBlock] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) { return hit.blocks }
        let out = parse(text)
        cache.setObject(Box(out), forKey: key)
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }

    private static func listItem(_ line: String) -> (ordered: Bool, number: Int, text: String)? {
        let t = line.drop(while: { $0 == " " })
        if let c = t.first, "-*+".contains(c), t.dropFirst().first == " " {
            return (false, 0, String(t.dropFirst(2)))
        }
        let digits = t.prefix(while: { $0.isASCII && $0.isNumber })
        if !digits.isEmpty, digits.count < 6 {
            let rest = t.dropFirst(digits.count)
            if let c = rest.first, c == "." || c == ")", rest.dropFirst().first == " " {
                return (true, Int(digits) ?? 1, String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    private static func heading(_ t: String) -> (Int, String)? {
        let hashes = t.prefix(while: { $0 == "#" })
        guard (1...6).contains(hashes.count), t.dropFirst(hashes.count).first == " " else { return nil }
        return (hashes.count, String(t.dropFirst(hashes.count + 1)))
    }

    static func parse(_ text: String) -> [MDBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MDBlock] = []
        var para: [String] = []
        func flush() {
            if !para.isEmpty {
                blocks.append(.paragraph(para.joined(separator: "\n")))
                para.removeAll()
            }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                flush()
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                i += 1
                blocks.append(.code(lang, code.joined(separator: "\n")))
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if let h = heading(t) { flush(); blocks.append(.heading(h.0, h.1)); i += 1; continue }
            if t == "---" || t == "***" || t == "___" { flush(); blocks.append(.rule); i += 1; continue }
            if t.hasPrefix(">") {
                flush()
                var rows: [String] = []
                while i < lines.count {
                    let q = lines[i].trimmingCharacters(in: .whitespaces)
                    guard q.hasPrefix(">") else { break }
                    rows.append(String(q.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.quote(rows.joined(separator: "\n")))
                continue
            }
            if let first = listItem(line), para.isEmpty || first.ordered == false || first.number == 1 {
                flush()
                var items: [String] = [first.text]
                i += 1
                while i < lines.count {
                    let l = lines[i]
                    if let next = listItem(l), next.ordered == first.ordered {
                        items.append(next.text); i += 1
                    } else if l.hasPrefix("  ") || l.hasPrefix("\t"), !l.trimmingCharacters(in: .whitespaces).isEmpty {
                        // 缩进的续行（含嵌套列表）并进上一项
                        let cont = l.trimmingCharacters(in: .whitespaces)
                        if let sub = listItem(cont) {
                            items[items.count - 1] += "\n" + (sub.ordered ? "\(sub.number). " : "◦ ") + sub.text
                        } else {
                            items[items.count - 1] += "\n" + cont
                        }
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(ordered: first.ordered, start: first.number, items: items))
                continue
            }
            para.append(line)
            i += 1
        }
        flush()
        return blocks
    }
}

extension Markdown {
    /// 把一段话拆成一句一句：句号、叹号、问号、换行处断开，行内代码里不断。
    static func splitSentences(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inCode = false
        let chars = Array(text)
        var i = 0
        func push() {
            let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            cur = ""
        }
        while i < chars.count {
            let ch = chars[i]
            cur.append(ch)
            if ch == "`" { inCode.toggle() }
            if inCode { i += 1; continue }
            if ch == "\n" {
                push()
            } else if ch == "。" || ch == "！" || ch == "？" {
                if i + 1 < chars.count, "”\"’'".contains(chars[i + 1]) {
                    i += 1
                    cur.append(chars[i])
                }
                push()
            } else if ch == "!" || ch == "?" {
                if i + 1 == chars.count || chars[i + 1].isWhitespace { push() }
            }
            i += 1
        }
        push()
        return out
    }
}

/// 助理的已完成回复：像短信一样以干净稳定的左侧气泡呈现；
/// 普通段落/列表/引用合并为完整气泡，仅在出现独立代码块时分离成代码卡片以便横向阅读。
@MainActor
struct AssistantBubbles: View {
    let text: String
    var isFirstInGroup: Bool = true
    var isLastInGroup: Bool = true
    var onLongPressBubble: ((String, CGRect) -> Void)? = nil

    private enum Segment: Hashable {
        case text(String, singleParagraph: String?)
        case code(lang: String, code: String)

        var copyText: String {
            switch self {
            case .text(let md, _): return md
            case .code(_, let code): return code
            }
        }
    }

    private var segments: [Segment] {
        let blocks = Markdown.blocks(text)
        var out: [Segment] = []
        var buffer: [MDBlock] = []

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            if buffer.count == 1, case .paragraph(let p) = buffer[0] {
                out.append(.text(p, singleParagraph: p))
            } else {
                let md = buffer.map(Self.source).joined(separator: "\n\n")
                out.append(.text(md, singleParagraph: nil))
            }
            buffer.removeAll()
        }

        for b in blocks {
            if case .code(let lang, let code) = b {
                flushBuffer()
                out.append(.code(lang: lang, code: code))
            } else {
                buffer.append(b)
            }
        }
        flushBuffer()
        return out
    }

    var body: some View {
        let list = segments
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, seg in
                let segFirst = (i == 0) ? isFirstInGroup : true
                let segLast = (i == list.count - 1) ? isLastInGroup : true
                switch seg {
                case .text(let md, let singleParagraph):
                    InteractiveAssistantBubble(
                        isFirst: segFirst,
                        isLast: segLast,
                        copyText: text,
                        onLongPress: onLongPressBubble
                    ) {
                        if let single = singleParagraph {
                            Text(Markdown.inline(single))
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.fg)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            MarkdownView(text: md, streaming: false, fontSize: 16, fillWidth: false)
                        }
                    }
                    .padding(.trailing, 52)
                case .code(let lang, let code):
                    CodeBlock(lang: lang, code: code)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 16)
                }
            }
        }
    }

    /// 把一个块还原成 Markdown 文本，交给 MarkdownView 显示
    fileprivate nonisolated static func source(_ b: MDBlock) -> String {
        switch b {
        case .paragraph(let s): return s
        case .heading(let l, let s): return String(repeating: "#", count: l) + " " + s
        case .code(let lang, let c): return "```\(lang)\n\(c)\n```"
        case .list(let ordered, let start, let items):
            return items.enumerated().map { (ordered ? "\(start + $0.offset). " : "- ") + $0.element }.joined(separator: "\n")
        case .quote(let s): return s.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        case .rule: return "---"
        }
    }
}

private struct InteractiveAssistantBubble<Content: View>: View {
    let isFirst: Bool
    let isLast: Bool
    let copyText: String?
    var onLongPress: ((String, CGRect) -> Void)?
    @ViewBuilder var content: () -> Content

    @State private var frameInRoot: CGRect = .zero

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: isFirst ? 18 : 6,
            bottomLeadingRadius: isLast ? 5 : 6,
            bottomTrailingRadius: 18,
            topTrailingRadius: 18,
            style: .continuous
        )
    }

    var body: some View {
        content()
            .padding(.horizontal, 14)
            .padding(.vertical, 9.5)
            .background(Color.dynamic(0xf0f0f3, 0x262629), in: shape)
            .frame(maxWidth: 540, alignment: .leading)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named("chatRoot"))
            } action: { rect in
                frameInRoot = rect
            }
            .contentShape(shape)
            .onLongPressGesture(minimumDuration: 0.34) {
                guard let copyText, !copyText.isEmpty, let onLongPress else { return }
                Haptics.tap()
                onLongPress(copyText, frameInRoot)
            }
    }
}

@MainActor
struct MarkdownView: View {
    let text: String
    var streaming = false
    var fontSize: CGFloat = 16
    var fillWidth = true
    var pulseCursor = false
    var textColor: Color = Theme.fg

    var body: some View {
        let blocks = Markdown.blocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                blockView(block, last: idx == blocks.count - 1)
            }
            if blocks.isEmpty && streaming {
                Text(pulseCursor ? "●" : "▍")
                    .font(.system(size: pulseCursor ? 9 : fontSize))
                    .foregroundStyle(pulseCursor ? Theme.fg3 : Theme.accent)
            }
        }
        .frame(maxWidth: fillWidth ? .infinity : nil, alignment: .leading)
    }

    private func inlineText(_ s: String, last: Bool) -> Text {
        var t = Text(Markdown.inline(s))
        if streaming && last {
            if pulseCursor {
                t = t + Text(" ●").font(.system(size: 8.5)).foregroundColor(Theme.fg3)
            } else {
                t = t + Text(" ▍").foregroundColor(Theme.accent)
            }
        }
        return t
    }

    @ViewBuilder
    private func blockView(_ block: MDBlock, last: Bool) -> some View {
        switch block {
        case .paragraph(let s):
            inlineText(s, last: last)
                .font(.system(size: fontSize))
                .foregroundStyle(textColor)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let s):
            inlineText(s, last: last)
                .font(.system(size: level == 1 ? fontSize + 4.5 : level == 2 ? fontSize + 2.5 : fontSize + 0.5, weight: .semibold))
                .foregroundStyle(textColor)
                .padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code):
            CodeBlock(lang: lang, code: code)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(start + i)." : "•")
                            .font(.system(size: fontSize, weight: ordered ? .regular : .bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.fg3)
                            .frame(minWidth: 14, alignment: .trailing)
                        inlineText(item, last: last && i == items.count - 1)
                            .font(.system(size: fontSize))
                            .foregroundStyle(textColor)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let s):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.line2).frame(width: 3)
                inlineText(s, last: last)
                    .font(.system(size: fontSize))
                    .foregroundStyle(Theme.fg3)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .rule:
            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 4)
        }
    }
}

@MainActor
struct CodeBlock: View {
    let lang: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "代码" : lang)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.fg4)
                Spacer()
                Button {
                    copy(code)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Theme.ok : Theme.fg4)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.fg2)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            }
        }
        .background(Theme.code, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
