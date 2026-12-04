import AppKit
import SwiftUI

// MARK: - Notion 风格个人日程表（与 Bot 定时任务解耦，完全对齐 Windows NotionCalendarPanel.tsx）

enum MacCalendarViewSpan: String, CaseIterable, Hashable {
    case day = "日"
    case threeDay = "3天"
    case week = "周"
}

enum MacCalendarColor: String, CaseIterable, Hashable, Identifiable {
    case blue, green, amber, purple, rose, gray
    var id: String { rawValue }

    var label: String {
        switch self {
        case .blue: return "天空蓝"
        case .green: return "薄荷绿"
        case .amber: return "暖琥珀"
        case .purple: return "柔和紫"
        case .rose: return "浅玫瑰"
        case .gray: return "中性灰"
        }
    }

    var dotColor: Color {
        switch self {
        case .blue: return Color(red: 0.357, green: 0.706, blue: 0.925)
        case .green: return Color(red: 0.373, green: 0.788, blue: 0.475)
        case .amber: return Color(red: 0.878, green: 0.635, blue: 0.231)
        case .purple: return Color(red: 0.596, green: 0.463, blue: 0.878)
        case .rose: return Color(red: 0.871, green: 0.420, blue: 0.498)
        case .gray: return Color(red: 0.553, green: 0.553, blue: 0.580)
        }
    }

    struct ThemePalette {
        let bg: Color
        let bar: Color
        let title: Color
        let meta: Color
    }

    static func palette(for raw: String?, isDark: Bool) -> ThemePalette {
        let c = MacCalendarColor(rawValue: (raw ?? "blue").lowercased()) ?? .blue
        if !isDark {
            switch c {
            case .green:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xddf7e1)), bar: Color(nsColor: NSColor(hex: 0x6fd184)), title: Color(nsColor: NSColor(hex: 0x265c34)), meta: Color(nsColor: NSColor(hex: 0x558761)))
            case .amber:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xfdefd2)), bar: Color(nsColor: NSColor(hex: 0xe2a542)), title: Color(nsColor: NSColor(hex: 0x6b4710)), meta: Color(nsColor: NSColor(hex: 0x97743f)))
            case .purple:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xeee5fc)), bar: Color(nsColor: NSColor(hex: 0x9a7ae6)), title: Color(nsColor: NSColor(hex: 0x482d7d)), meta: Color(nsColor: NSColor(hex: 0x7a63a8)))
            case .rose:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xfce3e7)), bar: Color(nsColor: NSColor(hex: 0xe07285)), title: Color(nsColor: NSColor(hex: 0x732635)), meta: Color(nsColor: NSColor(hex: 0xa15b69)))
            case .gray:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xebebe6)), bar: Color(nsColor: NSColor(hex: 0x9a9992)), title: Color(nsColor: NSColor(hex: 0x37352f)), meta: Color(nsColor: NSColor(hex: 0x787774)))
            case .blue:
                return ThemePalette(bg: Color(nsColor: NSColor(hex: 0xdff2fc)), bar: Color(nsColor: NSColor(hex: 0x6cbcf0)), title: Color(nsColor: NSColor(hex: 0x235170)), meta: Color(nsColor: NSColor(hex: 0x5c849f)))
            }
        }
        switch c {
        case .green:
            return ThemePalette(bg: Color(red: 79/255, green: 173/255, blue: 118/255).opacity(0.22), bar: Color(nsColor: NSColor(hex: 0x56b87f)), title: Color(nsColor: NSColor(hex: 0xb7e8c9)), meta: Color(nsColor: NSColor(hex: 0x7fae91)))
        case .amber:
            return ThemePalette(bg: Color(red: 214/255, green: 155/255, blue: 56/255).opacity(0.22), bar: Color(nsColor: NSColor(hex: 0xd9a043)), title: Color(nsColor: NSColor(hex: 0xf0d5a4)), meta: Color(nsColor: NSColor(hex: 0xb39a6e)))
        case .purple:
            return ThemePalette(bg: Color(red: 150/255, green: 118/255, blue: 220/255).opacity(0.23), bar: Color(nsColor: NSColor(hex: 0x9b7de0)), title: Color(nsColor: NSColor(hex: 0xd7c8f5)), meta: Color(nsColor: NSColor(hex: 0x9d8ec0)))
        case .rose:
            return ThemePalette(bg: Color(red: 220/255, green: 108/255, blue: 128/255).opacity(0.22), bar: Color(nsColor: NSColor(hex: 0xdf7286)), title: Color(nsColor: NSColor(hex: 0xf2c2cb)), meta: Color(nsColor: NSColor(hex: 0xb8828d)))
        case .gray:
            return ThemePalette(bg: Color(red: 158/255, green: 158/255, blue: 166/255).opacity(0.20), bar: Color(nsColor: NSColor(hex: 0x8a8a93)), title: Color(nsColor: NSColor(hex: 0xd4d4d8)), meta: Color(nsColor: NSColor(hex: 0x94949c)))
        case .blue:
            return ThemePalette(bg: Color(red: 84/255, green: 158/255, blue: 206/255).opacity(0.22), bar: Color(nsColor: NSColor(hex: 0x5ca7d6)), title: Color(nsColor: NSColor(hex: 0xb9def5)), meta: Color(nsColor: NSColor(hex: 0x7fa6c0)))
        }
    }
}

enum MacCalendarHelper {
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.locale = Locale(identifier: "zh_CN")
        return cal
    }

    static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let monthZh = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
    static let weekdayFullZh = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
    static let weekdayShortZh = ["日", "一", "二", "三", "四", "五", "六"]

    static func dayKey(_ date: Date) -> String { dayKeyFormatter.string(from: date) }
    static func date(from key: String) -> Date? { dayKeyFormatter.date(from: key) }
    static func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }
    static func todayIso() -> String { dayKey(Date()) }

    static func addDays(_ iso: String, _ days: Int) -> String {
        guard let d = date(from: iso) else { return iso }
        let next = calendar.date(byAdding: .day, value: days, to: startOfDay(d)) ?? d
        return dayKey(next)
    }

    static func weekDatesMonToSun(_ anchorIso: String) -> [String] {
        guard let d = date(from: anchorIso) else { return [anchorIso] }
        let wd = calendar.component(.weekday, from: d) // 1 Sun .. 7 Sat
        let diffToMon = (wd == 1) ? -6 : (2 - wd)
        let mon = calendar.date(byAdding: .day, value: diffToMon, to: startOfDay(d)) ?? d
        return (0..<7).map { i in
            dayKey(calendar.date(byAdding: .day, value: i, to: mon) ?? mon)
        }
    }

    static func goWeekday(_ iso: String) -> Int {
        guard let d = date(from: iso) else { return 1 }
        return calendar.component(.weekday, from: d) - 1 // 0 Sun .. 6 Sat
    }

    static func isoWeekNumber(_ iso: String) -> Int {
        guard let d = date(from: iso) else { return 1 }
        var isoCal = Calendar(identifier: .iso8601)
        isoCal.timeZone = TimeZone.current
        return isoCal.component(.weekOfYear, from: d)
    }

    static func localGmtLabel() -> String {
        let secs = TimeZone.current.secondsFromGMT()
        let sign = secs >= 0 ? "+" : "-"
        let absMin = abs(secs) / 60
        let h = absMin / 60
        let m = absMin % 60
        return m > 0 ? String(format: "GMT%@%d:%02d", sign, h, m) : "GMT\(sign)\(h)"
    }

    static func formatMinToHHMM(_ totalMin: Int) -> String {
        let clamped = max(0, min(24 * 60, totalMin))
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    static func snapMinutes(_ min: Double, step: Int = 15) -> Int {
        Int((min / Double(step)).rounded()) * step
    }

    static func matchEvent(_ ev: PersonalCalendarEvent, on iso: String) -> Bool {
        if ev.date == iso { return true }
        guard ev.date <= iso else { return false }
        let wd = goWeekday(iso)
        switch ev.repeat_rule {
        case "daily": return true
        case "weekdays": return (1...5).contains(wd)
        case "weekly": return goWeekday(ev.date) == wd
        default: return false
        }
    }

    struct EventInstance: Identifiable {
        let id: String
        let date: String
        let startMin: Int
        let endMin: Int
        let event: PersonalCalendarEvent
        var col: Int
        var cols: Int
    }

    /// 贪心重叠分栏布局（Notion Calendar 同款并发日程排布算法）
    static func layoutDayEvents(_ events: [PersonalCalendarEvent], on iso: String) -> [EventInstance] {
        var raw: [EventInstance] = events
            .filter { matchEvent($0, on: iso) }
            .map { ev in
                let startMin = ev.start_hour * 60 + ev.start_minute
                let dur = max(15, ev.duration_minutes)
                let endMin = min(24 * 60, startMin + dur)
                return EventInstance(id: "\(ev.id)@\(iso)", date: iso, startMin: startMin, endMin: endMin, event: ev, col: 0, cols: 1)
            }
            .sorted { a, b in
                if a.startMin != b.startMin { return a.startMin < b.startMin }
                return a.endMin > b.endMin
            }

        var idx = 0
        while idx < raw.count {
            let startIdx = idx
            var maxEnd = raw[idx].endMin
            idx += 1
            while idx < raw.count && raw[idx].startMin < maxEnd {
                if raw[idx].endMin > maxEnd { maxEnd = raw[idx].endMin }
                idx += 1
            }
            var colEnds: [Int] = []
            for k in startIdx..<idx {
                var placed = -1
                for c in 0..<colEnds.count where colEnds[c] <= raw[k].startMin {
                    placed = c
                    colEnds[c] = raw[k].endMin
                    break
                }
                if placed == -1 {
                    placed = colEnds.count
                    colEnds.append(raw[k].endMin)
                }
                raw[k].col = placed
            }
            let totalCols = max(1, colEnds.count)
            for k in startIdx..<idx { raw[k].cols = totalCols }
        }
        return raw
    }
}

struct MacCalendarEventDraft: Identifiable {
    let id = UUID()
    var date: String
    var startHour: Int
    var startMinute: Int
    var durationMinutes: Int
}

private enum CalendarModalEditing: Identifiable {
    case create(MacCalendarEventDraft)
    case edit(PersonalCalendarEvent)

    var id: String {
        switch self {
        case .create(let d): return "new-\(d.id.uuidString)"
        case .edit(let ev): return "edit-\(ev.id)"
        }
    }
}

// MARK: - 主入口（嵌入右侧栏 + 可展开完整周视图弹窗）

@MainActor
struct RightSchedulePanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    var createTrigger: Int = 0

    @State private var selectedDate = MacCalendarHelper.todayIso()
    @State private var expanded = false
    @State private var editing: CalendarModalEditing? = nil

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private var activeSessionBusy: Bool {
        guard let ref = model.selection else { return false }
        return model.session(ref)?.busy ?? false
    }

    var body: some View {
        Group {
            if let server, let ws = workspace {
                NotionCalendarGridView(
                    isModal: false,
                    server: server,
                    workspace: ws,
                    selectedDate: $selectedDate,
                    onRefresh: { Task { await ws.refreshSchedules() } },
                    onExpand: { expanded = true },
                    onClose: nil,
                    onOpenNew: { editing = .create($0) },
                    onOpenEdit: { editing = .edit($0) }
                )
                .task(id: server.id) {
                    await ws.refreshSchedules()
                }
                .onChange(of: activeSessionBusy) { wasBusy, isBusy in
                    // AI 完成回复后可能调用了个人日程工具，自动刷新
                    if wasBusy && !isBusy {
                        Task { await ws.refreshSchedules() }
                    }
                }
                .onChange(of: createTrigger) { _, newVal in
                    if newVal > 0 {
                        let nowH = Calendar.current.component(.hour, from: Date())
                        editing = .create(MacCalendarEventDraft(
                            date: selectedDate,
                            startHour: min(22, nowH + 1),
                            startMinute: 0,
                            durationMinutes: 60
                        ))
                    }
                }
                .sheet(isPresented: $expanded) {
                    NotionCalendarGridView(
                        isModal: true,
                        server: server,
                        workspace: ws,
                        selectedDate: $selectedDate,
                        onRefresh: { Task { await ws.refreshSchedules() } },
                        onExpand: nil,
                        onClose: { expanded = false },
                        onOpenNew: { editing = .create($0) },
                        onOpenEdit: { editing = .edit($0) }
                    )
                    .frame(minWidth: 940, idealWidth: 1080, minHeight: 620, idealHeight: 720)
                }
                .sheet(item: $editing) { target in
                    NotionEventEditorSheet(workspace: ws, editing: target)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后显示个人日程表")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.inspectorCanvas)
            }
        }
    }
}

// MARK: - 24 小时可拖拽时间轴网格（支持新建拖拽 / 跨天移动 / 底部拉长时长）

@MainActor
private struct NotionCalendarGridView: View {
    @Environment(\.colorScheme) private var colorScheme
    let isModal: Bool
    let server: ServerEntry
    let workspace: MacHostWorkspaceStore
    @Binding var selectedDate: String
    let onRefresh: () -> Void
    let onExpand: (() -> Void)?
    let onClose: (() -> Void)?
    let onOpenNew: (MacCalendarEventDraft) -> Void
    let onOpenEdit: (PersonalCalendarEvent) -> Void

    @State private var span: MacCalendarViewSpan
    @State private var didInitialScroll = false

    // 交互拖拽预览状态
    @State private var createDrag: (date: String, anchorMin: Int, currentMin: Int)? = nil
    @State private var moveDrag: (event: PersonalCalendarEvent, originDate: String, originStartMin: Int, durationMin: Int, grabOffsetMin: Double, targetDate: String, targetStartMin: Int)? = nil
    @State private var resizeDrag: (event: PersonalCalendarEvent, startMin: Int, originDur: Int, targetDur: Int)? = nil

    init(
        isModal: Bool,
        server: ServerEntry,
        workspace: MacHostWorkspaceStore,
        selectedDate: Binding<String>,
        onRefresh: @escaping () -> Void,
        onExpand: (() -> Void)?,
        onClose: (() -> Void)?,
        onOpenNew: @escaping (MacCalendarEventDraft) -> Void,
        onOpenEdit: @escaping (PersonalCalendarEvent) -> Void
    ) {
        self.isModal = isModal
        self.server = server
        self.workspace = workspace
        self._selectedDate = selectedDate
        self.onRefresh = onRefresh
        self.onExpand = onExpand
        self.onClose = onClose
        self.onOpenNew = onOpenNew
        self.onOpenEdit = onOpenEdit
        self._span = State(initialValue: isModal ? .week : .day)
    }

    private var isDark: Bool { colorScheme == .dark }
    private var hourH: CGFloat { isModal ? 54 : 46 }
    private var gutterW: CGFloat { isModal ? 58 : 48 }
    private var totalH: CGFloat { 24 * hourH }
    private var today: String { MacCalendarHelper.todayIso() }
    private var gmtLabel: String { MacCalendarHelper.localGmtLabel() }

    private var visibleDates: [String] {
        switch span {
        case .week: return MacCalendarHelper.weekDatesMonToSun(selectedDate)
        case .threeDay: return [selectedDate, MacCalendarHelper.addDays(selectedDate, 1), MacCalendarHelper.addDays(selectedDate, 2)]
        case .day: return [selectedDate]
        }
    }

    private var weekStripDates: [String] {
        MacCalendarHelper.weekDatesMonToSun(selectedDate)
    }

    private var monthHeaderLabel: String {
        let anchor = visibleDates[visibleDates.count / 2]
        let parts = anchor.split(separator: "-").compactMap { Int($0) }
        let y = parts.count > 0 ? parts[0] : 2026
        let m = parts.count > 1 ? parts[1] : 1
        if isModal, (1...12).contains(m) {
            return "\(MacCalendarHelper.monthZh[m - 1]) \(y)"
        }
        return "\(m)月 \(y)"
    }

    private var previewEvents: [PersonalCalendarEvent] {
        if let mv = moveDrag {
            return workspace.personalEvents.map { ev in
                guard ev.id == mv.event.id else { return ev }
                var copy = ev
                copy.date = mv.targetDate
                copy.start_hour = mv.targetStartMin / 60
                copy.start_minute = mv.targetStartMin % 60
                return copy
            }
        }
        if let rz = resizeDrag {
            return workspace.personalEvents.map { ev in
                guard ev.id == rz.event.id else { return ev }
                var copy = ev
                copy.duration_minutes = rz.targetDur
                return copy
            }
        }
        return workspace.personalEvents
    }

    private func stepRange(_ dir: Int) {
        let delta = span == .week ? 7 * dir : (span == .threeDay ? 3 * dir : dir)
        withAnimation(.snappy(duration: 0.16)) {
            selectedDate = MacCalendarHelper.addDays(selectedDate, delta)
        }
    }

    private func patchEvent(_ ev: PersonalCalendarEvent, date: String? = nil, startHour: Int? = nil, startMinute: Int? = nil, durationMinutes: Int? = nil) {
        var next = ev
        if let date { next.date = date }
        if let startHour { next.start_hour = startHour }
        if let startMinute { next.start_minute = startMinute }
        if let durationMinutes { next.duration_minutes = durationMinutes }
        Task {
            do {
                try await workspace.updatePersonalEvent(next)
            } catch {
                await workspace.refreshSchedules()
            }
        }
    }

    var body: some View {
        let bg = isModal ? Theme.canvas : Theme.inspectorCanvas
        VStack(spacing: 0) {
            calendarTopBar

            if !isModal && span == .day {
                compactWeekStrip
                Rectangle().fill(Theme.line).frame(height: 0.5)
            }

            columnHeadersRow
            Rectangle().fill(Theme.line).frame(height: 0.5)

            if isModal {
                allDayRow
                Rectangle().fill(Theme.line).frame(height: 0.5)
            }

            timeGridScrollView
        }
        .background(bg)
    }

    // MARK: 顶部日期与视图工具栏

    private var calendarTopBar: some View {
        let spanOptions: [MacCalendarViewSpan] = isModal ? [.day, .threeDay, .week] : [.day, .threeDay]
        return HStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(monthHeaderLabel)
                    .font(.system(size: isModal ? 17 : 13, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                if isModal {
                    let anchor = visibleDates[visibleDates.count / 2]
                    Text("第 \(MacCalendarHelper.isoWeekNumber(anchor)) 周")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }

                if workspace.loadingSchedules {
                    ProgressView().controlSize(.mini)
                }
            }

            Spacer(minLength: 4)

            AppleSegmentedControl(
                options: spanOptions,
                selection: $span,
                compact: true,
                title: { $0.rawValue }
            )

            // < 今天 > 导航胶囊
            HStack(spacing: 0) {
                Button { stepRange(-1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .help("上一个区间")

                Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

                Button {
                    withAnimation(.snappy(duration: 0.16)) { selectedDate = today }
                } label: {
                    Text("今天")
                        .font(.system(size: 10.5, weight: selectedDate == today ? .semibold : .medium))
                        .foregroundStyle(selectedDate == today ? Theme.fg : Theme.fg3)
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                }
                .buttonStyle(.plain)
                .help("回到今天")

                Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

                Button { stepRange(1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .help("下一个区间")
            }
            .background(Theme.segmentTrack, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))

            if isModal {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .help("刷新日程")
            }

            Button {
                let nowH = Calendar.current.component(.hour, from: Date())
                onOpenNew(MacCalendarEventDraft(
                    date: selectedDate,
                    startHour: min(22, nowH + 1),
                    startMinute: 0,
                    durationMinutes: 60
                ))
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 24))
            .disabled(!server.isOnline)
            .help("新建个人日程")

            if !isModal, let onExpand {
                Button(action: onExpand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .help("展开完整周视图")
            }

            if isModal, let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 26))
                .keyboardShortcut(.escape, modifiers: [])
                .help("关闭")
            }
        }
        .padding(.horizontal, isModal ? 16 : 10)
        .padding(.top, isModal ? 12 : 7)
        .padding(.bottom, isModal ? 10 : 6)
    }

    // MARK: 紧凑 7 日选择条（仅右侧单日模式显示）

    private var compactWeekStrip: some View {
        HStack(spacing: 2) {
            ForEach(weekStripDates, id: \.self) { iso in
                let dNum = Int(iso.suffix(2)) ?? 1
                let isT = iso == today
                let isS = iso == selectedDate
                let wd = MacCalendarHelper.goWeekday(iso)
                let hasEv = workspace.personalEvents.contains { MacCalendarHelper.matchEvent($0, on: iso) }

                Button {
                    withAnimation(.snappy(duration: 0.15)) { selectedDate = iso }
                } label: {
                    VStack(spacing: 2.5) {
                        Text(MacCalendarHelper.weekdayShortZh[wd])
                            .font(.system(size: 10.5, weight: isT ? .semibold : .regular))
                            .foregroundStyle(isT ? Theme.notionRed : Theme.fg4)

                        Text("\(dNum)")
                            .font(.system(size: 12, weight: isT || isS ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isT ? .white : Theme.fg)
                            .frame(width: 24, height: 24)
                            .background {
                                if isT {
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Theme.notionRed)
                                } else if isS {
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Theme.segmentActive)
                                }
                            }

                        Circle()
                            .fill(hasEv ? Color(nsColor: NSColor(hex: 0x5ca7d6)) : Color.clear)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 5)
    }

    // MARK: 列头行（GMT+8 + 日期名）

    private var columnHeadersRow: some View {
        HStack(spacing: 0) {
            Text(gmtLabel)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(Theme.fg4)
                .frame(width: gutterW, alignment: .trailing)
                .padding(.trailing, 6)

            HStack(spacing: 0) {
                ForEach(visibleDates, id: \.self) { iso in
                    let wd = MacCalendarHelper.goWeekday(iso)
                    let dNum = Int(iso.suffix(2)) ?? 1
                    let isT = iso == today
                    HStack(spacing: 5) {
                        Text(isModal || visibleDates.count == 1 ? MacCalendarHelper.weekdayFullZh[wd] : "周\(MacCalendarHelper.weekdayShortZh[wd])")
                            .font(.system(size: isModal ? 12.5 : 11.5, weight: isT ? .semibold : .regular))
                            .foregroundStyle(isT ? Theme.notionRed : Theme.fg3)

                        Text("\(dNum)")
                            .font(.system(size: isModal ? 12.5 : 11.5, weight: isT ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isT ? .white : Theme.fg)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 21, minHeight: 21)
                            .background {
                                if isT {
                                    RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Theme.notionRed)
                                }
                            }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isModal ? 6 : 4)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Theme.line).frame(width: 0.5)
                    }
                }
            }
        }
    }

    // MARK: 全天行（仅展开大周视图）

    private var allDayRow: some View {
        HStack(spacing: 0) {
            Text("全天")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.fg4)
                .frame(width: gutterW, alignment: .trailing)
                .padding(.trailing, 8)

            HStack(spacing: 0) {
                ForEach(visibleDates, id: \.self) { _ in
                    Rectangle()
                        .fill(Color.clear)
                        .frame(maxWidth: .infinity)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Theme.line).frame(width: 0.5)
                        }
                }
            }
        }
        .frame(height: 24)
    }

    // MARK: 24 小时可滚动时间轴

    private var timeGridScrollView: some View {
        let currentEvents = previewEvents
        let colsData = visibleDates.map { ($0, MacCalendarHelper.layoutDayEvents(currentEvents, on: $0)) }
        let blockBorderColor = isModal ? Theme.canvas : Theme.inspectorCanvas

        return TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let nowComps = MacCalendarHelper.calendar.dateComponents([.hour, .minute], from: ctx.date)
            let nowMin = (nowComps.hour ?? 9) * 60 + (nowComps.minute ?? 0)
            let nowTopPx = CGFloat(nowMin) / 60.0 * hourH
            let nowLabel = MacCalendarHelper.formatMinToHHMM(nowMin)

            ScrollViewReader { proxy in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        // 左侧时间刻度槽 + 红色当前时间胶囊
                        ZStack(alignment: .topTrailing) {
                            Color.clear.frame(width: gutterW, height: totalH)

                            ForEach(0..<24, id: \.self) { h in
                                Color.clear
                                    .frame(width: 1, height: hourH)
                                    .offset(y: CGFloat(h) * hourH)
                                    .id("cal-h-\(h)")

                                if h > 0 && abs(CGFloat(h) * hourH - nowTopPx) >= 14 {
                                    Text(String(format: "%02d:00", h))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.fg4)
                                        .padding(.trailing, 7)
                                        .offset(y: CGFloat(h) * hourH - 6)
                                }
                            }

                            // 红色当前时间胶囊
                            Text(nowLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4.5)
                                .frame(height: 17)
                                .background(Color(nsColor: NSColor(hex: 0xe0483e)), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(.trailing, 4)
                                .offset(y: max(0, nowTopPx - 8.5))
                                .zIndex(15)
                        }
                        .frame(width: gutterW, height: totalH)

                        // 右侧日列区域
                        GeometryReader { geo in
                            let colCount = max(1, visibleDates.count)
                            let colW = geo.size.width / CGFloat(colCount)

                            ZStack(alignment: .topLeading) {
                                // 24 小时水平格线 + 半小时虚线
                                ForEach(0..<24, id: \.self) { h in
                                    if h > 0 {
                                        Rectangle()
                                            .fill(Theme.line)
                                            .frame(width: geo.size.width, height: 0.5)
                                            .offset(y: CGFloat(h) * hourH)
                                            .allowsHitTesting(false)
                                    }
                                    Path { p in
                                        let y = CGFloat(h) * hourH + hourH / 2
                                        p.move(to: CGPoint(x: 0, y: y))
                                        p.addLine(to: CGPoint(x: geo.size.width, y: y))
                                    }
                                    .stroke(Theme.line.opacity(0.42), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .allowsHitTesting(false)
                                }

                                // 实时红色当前时间线
                                ZStack(alignment: .leading) {
                                    Rectangle()
                                        .fill(Color(nsColor: NSColor(hex: 0xe0483e)))
                                        .frame(width: geo.size.width, height: 1.5)
                                    Circle()
                                        .fill(Color(nsColor: NSColor(hex: 0xe0483e)))
                                        .frame(width: 6, height: 6)
                                        .offset(x: -3)
                                }
                                .offset(y: nowTopPx - 3)
                                .zIndex(14)
                                .allowsHitTesting(false)

                                // 日列背景（支持拖拽创建）+ 日程块
                                ForEach(Array(colsData.enumerated()), id: \.element.0) { colIdx, colPair in
                                    let iso = colPair.0
                                    let items = colPair.1
                                    let colX = CGFloat(colIdx) * colW

                                    // 空白列画布：点击/拖拽新建日程
                                    Color.clear
                                        .frame(width: colW, height: totalH)
                                        .contentShape(Rectangle())
                                        .overlay(alignment: .leading) {
                                            Rectangle().fill(Theme.line).frame(width: 0.5)
                                        }
                                        .gesture(
                                            DragGesture(minimumDistance: 0, coordinateSpace: .named("notionCalCols"))
                                                .onChanged { val in
                                                    guard server.isOnline else { return }
                                                    let startMin = max(0, min(23 * 60 + 45, MacCalendarHelper.snapMinutes(Double(val.startLocation.y / hourH) * 60)))
                                                    let curMin = max(0, min(24 * 60, MacCalendarHelper.snapMinutes(Double(val.location.y / hourH) * 60)))
                                                    createDrag = (iso, startMin, curMin)
                                                }
                                                .onEnded { val in
                                                    guard server.isOnline else {
                                                        createDrag = nil
                                                        return
                                                    }
                                                    let anchor = createDrag?.anchorMin ?? MacCalendarHelper.snapMinutes(Double(val.startLocation.y / hourH) * 60)
                                                    let cur = createDrag?.currentMin ?? anchor
                                                    createDrag = nil
                                                    let lo = max(0, min(23 * 60 + 45, min(anchor, cur)))
                                                    let hi = max(anchor, cur)
                                                    let dur = (hi - lo >= 15) ? (hi - lo) : 60
                                                    onOpenNew(MacCalendarEventDraft(
                                                        date: iso,
                                                        startHour: lo / 60,
                                                        startMinute: lo % 60,
                                                        durationMinutes: min(dur, 24 * 60 - lo)
                                                    ))
                                                }
                                        )
                                        .offset(x: colX)

                                    // 拖拽新建预览块
                                    if let cd = createDrag, cd.date == iso {
                                        let lo = min(cd.anchorMin, cd.currentMin)
                                        let hi = max(lo + 30, max(cd.anchorMin, cd.currentMin))
                                        let topY = CGFloat(lo) / 60.0 * hourH
                                        let hPx = max(20, CGFloat(hi - lo) / 60.0 * hourH)
                                        Text("新日程 · \(MacCalendarHelper.formatMinToHHMM(lo)) – \(MacCalendarHelper.formatMinToHHMM(hi))")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(isDark ? Color(nsColor: NSColor(hex: 0xd0ecfc)) : Color(nsColor: NSColor(hex: 0x1b4a69)))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .frame(width: max(30, colW - 6), height: hPx, alignment: .topLeading)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(Color(nsColor: NSColor(hex: 0x5ca7d6)).opacity(isDark ? 0.30 : 0.34))
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .strokeBorder(Color(nsColor: NSColor(hex: 0x5ca7d6)), lineWidth: 1)
                                            )
                                            .offset(x: colX + 3, y: topY)
                                            .zIndex(20)
                                            .allowsHitTesting(false)
                                    }

                                    // 已有个人日程块
                                    ForEach(items) { inst in
                                        let pal = MacCalendarColor.palette(for: inst.event.color, isDark: isDark)
                                        let topY = CGFloat(inst.startMin) / 60.0 * hourH
                                        let heightPx = max(22, CGFloat(inst.endMin - inst.startMin) / 60.0 * hourH - 2)
                                        let subW = colW / CGFloat(max(1, inst.cols))
                                        let blockX = colX + CGFloat(inst.col) * subW + 2
                                        let blockW = max(28, subW - 4)
                                        let compact = heightPx < 36
                                        let done = inst.event.completed == true
                                        let isDraggingThis = (moveDrag?.event.id == inst.event.id) || (resizeDrag?.event.id == inst.event.id)

                                        ZStack(alignment: .bottom) {
                                            HStack(spacing: 0) {
                                                Rectangle()
                                                    .fill(pal.bar)
                                                    .frame(width: 3.5)

                                                Group {
                                                    if compact {
                                                        HStack(spacing: 5) {
                                                            Text(inst.event.title)
                                                                .font(.system(size: 11.5, weight: .medium))
                                                                .strikethrough(done)
                                                                .foregroundStyle(pal.title)
                                                                .lineLimit(1)
                                                            Text("\(MacCalendarHelper.formatMinToHHMM(inst.startMin))")
                                                                .font(.system(size: 10, design: .monospaced))
                                                                .foregroundStyle(pal.meta)
                                                                .lineLimit(1)
                                                        }
                                                    } else {
                                                        VStack(alignment: .leading, spacing: 1.5) {
                                                            Text(inst.event.title)
                                                                .font(.system(size: 11.5, weight: .medium))
                                                                .strikethrough(done)
                                                                .foregroundStyle(pal.title)
                                                                .lineLimit(1)
                                                            Text("\(MacCalendarHelper.formatMinToHHMM(inst.startMin)) – \(MacCalendarHelper.formatMinToHHMM(inst.endMin))")
                                                                .font(.system(size: 10, design: .monospaced))
                                                                .foregroundStyle(pal.meta)
                                                                .lineLimit(1)
                                                            if heightPx >= 58, let note = inst.event.note, !note.isEmpty {
                                                                Text(note)
                                                                    .font(.system(size: 10.5))
                                                                    .foregroundStyle(pal.meta.opacity(0.88))
                                                                    .lineLimit(2)
                                                            }
                                                        }
                                                    }
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, compact ? 2 : 4)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
                                            }
                                            .frame(width: blockW, height: heightPx)
                                            .background(pal.bg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .strokeBorder(blockBorderColor, lineWidth: 1)
                                            )
                                            .opacity(done ? 0.52 : (isDraggingThis ? 0.88 : 1))
                                            .shadow(color: isDraggingThis ? Theme.shadow : .clear, radius: 6, y: 3)
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                onOpenEdit(inst.event)
                                            }
                                            .gesture(
                                                DragGesture(minimumDistance: 5, coordinateSpace: .named("notionCalCols"))
                                                    .onChanged { val in
                                                        let cursorMin = Double(val.location.y / hourH) * 60.0
                                                        let grabOffset: Double
                                                        if let existing = moveDrag, existing.event.id == inst.event.id {
                                                            grabOffset = existing.grabOffsetMin
                                                        } else {
                                                            let startCursorMin = Double(val.startLocation.y / hourH) * 60.0
                                                            grabOffset = max(0, startCursorMin - Double(inst.startMin))
                                                        }
                                                        let dur = inst.endMin - inst.startMin
                                                        let rawStart = cursorMin - grabOffset
                                                        let maxStart = max(0, 24 * 60 - dur)
                                                        let snappedStart = max(0, min(maxStart, MacCalendarHelper.snapMinutes(rawStart)))

                                                        var targetDate = inst.date
                                                        if visibleDates.count > 1 && colW > 0 {
                                                            let cIdx = max(0, min(visibleDates.count - 1, Int(floor(val.location.x / colW))))
                                                            targetDate = visibleDates[cIdx]
                                                        }
                                                        moveDrag = (inst.event, inst.date, inst.startMin, dur, grabOffset, targetDate, snappedStart)
                                                    }
                                                    .onEnded { _ in
                                                        if let mv = moveDrag {
                                                            moveDrag = nil
                                                            if mv.targetDate != mv.originDate || mv.targetStartMin != mv.originStartMin {
                                                                patchEvent(
                                                                    mv.event,
                                                                    date: mv.targetDate,
                                                                    startHour: mv.targetStartMin / 60,
                                                                    startMinute: mv.targetStartMin % 60
                                                                )
                                                            }
                                                        }
                                                    }
                                            )

                                            // 底部拉动调整时长手柄
                                            Color.clear
                                                .frame(width: blockW, height: 7)
                                                .contentShape(Rectangle())
                                                .gesture(
                                                    DragGesture(minimumDistance: 3, coordinateSpace: .named("notionCalCols"))
                                                        .onChanged { val in
                                                            let originDur = resizeDrag?.originDur ?? (inst.endMin - inst.startMin)
                                                            let deltaMin = Double(val.translation.height / hourH) * 60.0
                                                            let maxDur = 24 * 60 - inst.startMin
                                                            let nextDur = max(15, min(maxDur, MacCalendarHelper.snapMinutes(Double(originDur) + deltaMin)))
                                                            resizeDrag = (inst.event, inst.startMin, originDur, nextDur)
                                                        }
                                                        .onEnded { _ in
                                                            if let rz = resizeDrag {
                                                                resizeDrag = nil
                                                                if rz.targetDur != rz.originDur {
                                                                    patchEvent(rz.event, durationMinutes: rz.targetDur)
                                                                }
                                                            }
                                                        }
                                                )
                                        }
                                        .offset(x: blockX, y: topY + 1)
                                        .zIndex(isDraggingThis ? 25 : Double(4 + inst.col))
                                        .help("\(inst.event.title)\n\(MacCalendarHelper.formatMinToHHMM(inst.startMin)) – \(MacCalendarHelper.formatMinToHHMM(inst.endMin))")
                                    }
                                }
                            }
                            .coordinateSpace(name: "notionCalCols")
                        }
                        .frame(height: totalH)
                    }
                    .frame(height: totalH)
                }
                .onAppear {
                    if !didInitialScroll {
                        didInitialScroll = true
                        let targetH = max(0, (nowComps.hour ?? 9) - 2)
                        DispatchQueue.main.async {
                            proxy.scrollTo("cal-h-\(targetH)", anchor: .top)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 个人日程新建 / 编辑弹窗（对齐 Windows NotionEventModal）

@MainActor
private struct NotionEventEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: MacHostWorkspaceStore
    let editing: CalendarModalEditing

    @State private var title: String
    @State private var eventDay: Date
    @State private var startTime: Date
    @State private var endTime: Date
    @State private var repeatRule: String
    @State private var color: MacCalendarColor
    @State private var note: String
    @State private var completed: Bool
    @State private var saving = false
    @State private var error: String?

    private let repeatChoices: [(String, String)] = [
        ("once", "不重复"),
        ("daily", "每天"),
        ("weekdays", "工作日"),
        ("weekly", "每周"),
    ]

    init(workspace: MacHostWorkspaceStore, editing: CalendarModalEditing) {
        self.workspace = workspace
        self.editing = editing

        let cal = MacCalendarHelper.calendar
        let baseDay: Date
        let sh: Int
        let sm: Int
        let dur: Int

        switch editing {
        case .create(let draft):
            baseDay = MacCalendarHelper.date(from: draft.date) ?? Date()
            sh = draft.startHour
            sm = draft.startMinute
            dur = draft.durationMinutes
            _title = State(initialValue: "")
            _repeatRule = State(initialValue: "once")
            _color = State(initialValue: .blue)
            _note = State(initialValue: "")
            _completed = State(initialValue: false)
        case .edit(let item):
            baseDay = MacCalendarHelper.date(from: item.date) ?? Date()
            sh = item.start_hour
            sm = item.start_minute
            dur = max(15, item.duration_minutes)
            _title = State(initialValue: item.title)
            _repeatRule = State(initialValue: item.repeat_rule)
            _color = State(initialValue: MacCalendarColor(rawValue: item.color ?? "blue") ?? .blue)
            _note = State(initialValue: item.note ?? "")
            _completed = State(initialValue: item.completed ?? false)
        }

        let startDate = cal.date(bySettingHour: sh, minute: sm, second: 0, of: baseDay) ?? baseDay
        let endTotalMin = min(23 * 60 + 55, sh * 60 + sm + dur)
        let endDate = cal.date(bySettingHour: endTotalMin / 60, minute: endTotalMin % 60, second: 0, of: baseDay) ?? startDate.addingTimeInterval(TimeInterval(dur * 60))

        _eventDay = State(initialValue: baseDay)
        _startTime = State(initialValue: startDate)
        _endTime = State(initialValue: endDate)
    }

    private var computedDurationMinutes: Int {
        let cal = MacCalendarHelper.calendar
        let sc = cal.dateComponents([.hour, .minute], from: startTime)
        let ec = cal.dateComponents([.hour, .minute], from: endTime)
        let diff = (ec.hour ?? 10) * 60 + (ec.minute ?? 0) - ((sc.hour ?? 9) * 60 + (sc.minute ?? 0))
        return diff
    }

    private var isEdit: Bool {
        if case .edit = editing { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isEdit ? "编辑个人日程" : "新建个人日程")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(size: 24))
            }

            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 11) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("日程标题").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                    TextField("例如：项目周会、深度开发、健身", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { save() }
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("日期").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        DatePicker("", selection: $eventDay, displayedComponents: .date)
                            .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("开始").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("结束（\(max(0, computedDurationMinutes))m）").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                }

                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("重复").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        Picker("", selection: $repeatRule) {
                            ForEach(repeatChoices, id: \.0) { item in
                                Text(item.1).tag(item.0)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("颜色标签").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        HStack(spacing: 8) {
                            ForEach(MacCalendarColor.allCases) { c in
                                let selected = color == c
                                Button {
                                    color = c
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(c.dotColor)
                                            .frame(width: 22, height: 22)
                                        if selected {
                                            Circle()
                                                .strokeBorder(Theme.fg, lineWidth: 2)
                                                .frame(width: 22, height: 22)
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .help(c.label)
                            }
                        }
                        .frame(height: 26)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("备注").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                    TextField("会议链接、地点或要点…", text: $note, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(3...5)
                }

                if isEdit {
                    Toggle("标记为已完成", isOn: $completed)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))
                }
            }

            HStack(spacing: 8) {
                if case .edit(let item) = editing {
                    Button("删除", role: .destructive) {
                        deleteItem(item)
                    }
                    .buttonStyle(PillButtonStyle(kind: .danger, compact: true))
                    .disabled(saving)
                }

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(kind: .quiet, compact: true))

                Button(saving ? "保存中…" : "保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 430)
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let dur = computedDurationMinutes
        if dur < 15 {
            error = "结束时间需晚于开始时间至少 15 分钟"
            return
        }
        let cal = MacCalendarHelper.calendar
        let sc = cal.dateComponents([.hour, .minute], from: startTime)
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)

        saving = true
        error = nil
        Task {
            do {
                let existingID: String
                if case .edit(let item) = editing { existingID = item.id } else { existingID = "" }
                let ev = PersonalCalendarEvent(
                    id: existingID,
                    title: cleanTitle,
                    date: MacCalendarHelper.dayKey(eventDay),
                    start_hour: sc.hour ?? 9,
                    start_minute: sc.minute ?? 0,
                    duration_minutes: dur,
                    repeat_rule: repeatRule,
                    color: color.rawValue,
                    note: cleanNote.isEmpty ? nil : cleanNote,
                    completed: completed
                )
                if case .edit = editing {
                    try await workspace.updatePersonalEvent(ev)
                } else {
                    try await workspace.createPersonalEvent(ev)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }

    private func deleteItem(_ item: PersonalCalendarEvent) {
        saving = true
        Task {
            do {
                try await workspace.deletePersonalEvent(item.id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
