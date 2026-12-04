import SwiftUI

// MARK: - 日程页分区与视图模式（个人日程与 Bot 定时任务解耦，对齐 Windows / macOS v0.1.15）

enum ScheduleTabSection: String, CaseIterable, Hashable {
    case personal = "个人日程"
    case automations = "Bot 定时"

    var shortLabel: String {
        switch self {
        case .personal: return "日程"
        case .automations: return "定时"
        }
    }
}

enum ScheduleDisplayMode: String, Hashable {
    case agenda // 周条 + 议程列表
    case grid   // 3日 24 小时时间轴网格
}

// MARK: - 个人日程 6 色 Notion 调色板（自适应浅色 / 深色模式）

enum PersonalEventColor: String, CaseIterable, Hashable, Identifiable {
    case blue
    case green
    case amber
    case purple
    case rose
    case gray

    var id: String { rawValue }

    var label: String {
        switch self {
        case .blue: return "海蓝"
        case .green: return "草绿"
        case .amber: return "琥珀"
        case .purple: return "丁香"
        case .rose: return "莓红"
        case .gray: return "石墨"
        }
    }

    static func resolve(_ raw: String?) -> PersonalEventColor {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let hit = PersonalEventColor(rawValue: raw) else {
            return .blue
        }
        return hit
    }

    /// 左侧强调竖条 & 颜色选择圆点
    var accent: Color {
        switch self {
        case .blue: return Color.dynamic(0x3b82f6, 0x60a5fa)
        case .green: return Color.dynamic(0x16a34a, 0x4ade80)
        case .amber: return Color.dynamic(0xd97706, 0xfbbf24)
        case .purple: return Color.dynamic(0x7c3aed, 0xa78bfa)
        case .rose: return Color.dynamic(0xe11d48, 0xfb7185)
        case .gray: return Color.dynamic(0x6b7280, 0x9ca3af)
        }
    }

    /// 时间轴块柔和底色
    var softFill: Color {
        switch self {
        case .blue: return Color.dynamic(0x3b82f6, 0x60a5fa, alpha: 0.14, darkAlpha: 0.20)
        case .green: return Color.dynamic(0x16a34a, 0x4ade80, alpha: 0.14, darkAlpha: 0.20)
        case .amber: return Color.dynamic(0xd97706, 0xfbbf24, alpha: 0.15, darkAlpha: 0.22)
        case .purple: return Color.dynamic(0x7c3aed, 0xa78bfa, alpha: 0.14, darkAlpha: 0.20)
        case .rose: return Color.dynamic(0xe11d48, 0xfb7185, alpha: 0.14, darkAlpha: 0.20)
        case .gray: return Color.dynamic(0x6b7280, 0x9ca3af, alpha: 0.14, darkAlpha: 0.22)
        }
    }

    /// 时间轴块文字色
    var blockText: Color {
        switch self {
        case .blue: return Color.dynamic(0x1d4ed8, 0xdbeafe)
        case .green: return Color.dynamic(0x15803d, 0xdcfce7)
        case .amber: return Color.dynamic(0x92400e, 0xfef3c7)
        case .purple: return Color.dynamic(0x5b21b6, 0xede9fe)
        case .rose: return Color.dynamic(0x9f1239, 0xffe4e6)
        case .gray: return Color.dynamic(0x374151, 0xe5e7eb)
        }
    }
}

// MARK: - 个人日程按日展开实例

struct PersonalEventOccurrence: Identifiable, Hashable {
    let id: String // ev.id + "@" + dateKey
    let event: PersonalCalendarEvent
    let dateKey: String

    var color: PersonalEventColor { PersonalEventColor.resolve(event.color) }
    var isCompleted: Bool { event.completed ?? false }
    var durationMinutes: Int { max(15, event.duration_minutes) }
    var startMinutesOfDay: Int { event.start_hour * 60 + event.start_minute }
    var endMinutesOfDay: Int { min(24 * 60, startMinutesOfDay + durationMinutes) }

    var timeRangeText: String {
        let s = String(format: "%02d:%02d", event.start_hour, event.start_minute)
        let eH = (endMinutesOfDay / 60) % 24
        let eM = endMinutesOfDay % 60
        let e = String(format: "%02d:%02d", eH, eM)
        return "\(s)–\(e)"
    }

    var durationText: String {
        if durationMinutes < 60 { return "\(durationMinutes) min" }
        let h = durationMinutes / 60
        let m = durationMinutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    var repeatLabel: String {
        ScheduleCalendarHelper.repeatLabel(for: event.repeat_rule)
    }
}

enum ScheduleCalendarHelper {
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // 周一起始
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

    static func dayKey(_ date: Date) -> String {
        dayKeyFormatter.string(from: date)
    }

    static func date(from key: String) -> Date? {
        dayKeyFormatter.date(from: key)
    }

    static func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    static func addDays(_ date: Date, _ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: startOfDay(date)) ?? date
    }

    static func weekStart(containing date: Date) -> Date {
        let d = startOfDay(date)
        let weekday = calendar.component(.weekday, from: d) // 1=Sun, 2=Mon...
        let offsetToMon = (weekday + 5) % 7
        return addDays(d, -offsetToMon)
    }

    static func monthTitle(_ date: Date) -> String {
        let months = ["一月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "十一月", "十二月"]
        let m = calendar.component(.month, from: date)
        guard (1...12).contains(m) else { return "" }
        return months[m - 1]
    }

    static func shortWeekday(_ date: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let w = calendar.component(.weekday, from: date) // 1..7
        return names[(w - 1) % 7]
    }

    static func daySectionLabel(_ date: Date) -> String {
        let today = startOfDay(Date())
        let target = startOfDay(date)
        let diff = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        let m = calendar.component(.month, from: target)
        let d = calendar.component(.day, from: target)
        if diff == 0 { return "今天" }
        if diff == 1 { return "明天 · \(m)月\(d)日" }
        if diff == -1 { return "昨天 · \(m)月\(d)日" }
        return "\(shortWeekday(target)) · \(m)月\(d)日"
    }

    /// 0=Sun..6=Sat（与 Go 后端 time.Weekday 一致）
    static func goWeekday(_ date: Date) -> Int {
        calendar.component(.weekday, from: date) - 1
    }

    static func matchesPersonalEvent(_ ev: PersonalCalendarEvent, on date: Date) -> Bool {
        let targetKey = dayKey(date)
        if ev.date == targetKey { return true }
        guard let origin = Self.date(from: ev.date), startOfDay(date) >= startOfDay(origin) else { return false }
        switch ev.repeat_rule {
        case "daily":
            return true
        case "weekdays":
            let w = goWeekday(date)
            return (1...5).contains(w)
        case "weekly":
            return goWeekday(date) == goWeekday(origin)
        default:
            return false
        }
    }

    static func repeatLabel(for rule: String) -> String {
        switch rule {
        case "daily": return "每天"
        case "weekdays": return "工作日"
        case "weekly": return "每周"
        default: return "不重复"
        }
    }

    /// 贪心重叠列分配：把同一天重叠时间段的个人日程拆成并排窄列
    static func layoutColumns(for items: [PersonalEventOccurrence]) -> [(occ: PersonalEventOccurrence, col: Int, cols: Int)] {
        guard !items.isEmpty else { return [] }
        let sorted = items.sorted {
            if $0.startMinutesOfDay != $1.startMinutesOfDay { return $0.startMinutesOfDay < $1.startMinutesOfDay }
            return $0.durationMinutes > $1.durationMinutes
        }
        var clusters: [[PersonalEventOccurrence]] = []
        var cur: [PersonalEventOccurrence] = []
        var curEnd = -1
        for item in sorted {
            if cur.isEmpty || item.startMinutesOfDay < curEnd {
                cur.append(item)
                curEnd = max(curEnd, item.endMinutesOfDay)
            } else {
                clusters.append(cur)
                cur = [item]
                curEnd = item.endMinutesOfDay
            }
        }
        if !cur.isEmpty { clusters.append(cur) }

        var result: [(PersonalEventOccurrence, Int, Int)] = []
        for cluster in clusters {
            var colEnds: [Int] = []
            var placed: [(PersonalEventOccurrence, Int)] = []
            for item in cluster {
                var assigned = -1
                for i in 0..<colEnds.count {
                    if colEnds[i] <= item.startMinutesOfDay {
                        assigned = i
                        colEnds[i] = item.endMinutesOfDay
                        break
                    }
                }
                if assigned == -1 {
                    assigned = colEnds.count
                    colEnds.append(item.endMinutesOfDay)
                }
                placed.append((item, assigned))
            }
            let totalCols = max(1, colEnds.count)
            for (item, c) in placed {
                result.append((item, c, totalCols))
            }
        }
        return result
    }
}

// MARK: - 日程主视图（个人日程 6 色 Notion 日历 + 独立 6 模式 Bot 定时任务）

struct ScheduleTabView: View {
    let server: ServerEntry
    let workspace: HostWorkspaceStore
    @Binding var section: ScheduleTabSection
    @Binding var botFilter: String?
    @Binding var displayMode: ScheduleDisplayMode
    @Binding var selectedDate: Date
    @Binding var searchText: String
    @Binding var showingSearch: Bool
    let scheduleRevision: Int
    let anyBotBusy: Bool
    var onEditPersonalEvent: (PersonalCalendarEvent) -> Void
    var onCreatePersonalEvent: (_ date: Date, _ hour: Int?) -> Void
    var onEditBotSchedule: (AggregatedSchedule) -> Void
    var onCreateBotSchedule: () -> Void

    @State private var actionError: String?
    @State private var runningScheduleID: String?
    @State private var deletingSchedule: AggregatedSchedule?

    private let notionRed = Color(red: 0.89, green: 0.37, blue: 0.32)

    private var weekDays: [Date] {
        let mon = ScheduleCalendarHelper.weekStart(containing: selectedDate)
        return (0..<7).map { ScheduleCalendarHelper.addDays(mon, $0) }
    }

    private func personalOccurrences(on date: Date) -> [PersonalEventOccurrence] {
        let key = ScheduleCalendarHelper.dayKey(date)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return workspace.personalEvents
            .filter { ScheduleCalendarHelper.matchesPersonalEvent($0, on: date) }
            .filter { ev in
                guard !q.isEmpty else { return true }
                return ev.title.lowercased().contains(q) || (ev.note?.lowercased().contains(q) ?? false)
            }
            .map { PersonalEventOccurrence(id: "\($0.id)@\(key)", event: $0, dateKey: key) }
            .sorted {
                if $0.startMinutesOfDay != $1.startMinutesOfDay { return $0.startMinutesOfDay < $1.startMinutesOfDay }
                return $0.event.title < $1.event.title
            }
    }

    private var filteredBotSchedules: [AggregatedSchedule] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return workspace.botSchedules.filter { s in
            if let botFilter, !botFilter.isEmpty, s.bot_id != botFilter { return false }
            guard !q.isEmpty else { return true }
            return s.title.lowercased().contains(q)
                || s.bot_name.lowercased().contains(q)
                || (s.prompt?.lowercased().contains(q) ?? false)
                || Fmt.formatScheduleRule(s).lowercased().contains(q)
        }
        .sorted { a, b in
            if a.enabled != b.enabled { return a.enabled }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    var body: some View {
        let refreshKey = "\(server.id.uuidString)|\(scheduleRevision)"
        VStack(spacing: 0) {
            topHeader

            if showingSearch {
                inlineSearchBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            syncBanners

            if let err = actionError ?? workspace.lastError {
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }

            if section == .personal {
                if displayMode == .agenda {
                    weekStrip
                    Divider().overlay(Theme.line)
                    agendaList
                } else {
                    threeDayTimeGrid
                }
            } else {
                botAutomationsContent
            }
        }
        .task(id: refreshKey) {
            await workspace.refreshSchedules()
        }
        .onChange(of: anyBotBusy) { wasBusy, isBusy in
            // AI 调用日历工具后没有单独 SSE 事件，待 Bot 回复结束自动同步最新日程
            if wasBusy && !isBusy {
                Task { await workspace.refreshSchedules() }
            }
        }
        .confirmationDialog(
            "删除定时任务「\(deletingSchedule?.title ?? "")」？",
            isPresented: Binding(get: { deletingSchedule != nil }, set: { if !$0 { deletingSchedule = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let item = deletingSchedule {
                    Task {
                        do {
                            try await workspace.deleteBotSchedule(botID: item.bot_id, scheduleID: item.id)
                            actionError = nil
                        } catch {
                            actionError = error.localizedDescription
                        }
                    }
                }
                deletingSchedule = nil
            }
        }
    }

    // MARK: - 顶部标题行 + 个人日程 / Bot 定时 解耦切换 + 搜索 + 今天/刷新

    private var topHeader: some View {
        let todayDay = ScheduleCalendarHelper.calendar.component(.day, from: Date())
        let isTodaySelected = ScheduleCalendarHelper.dayKey(selectedDate) == ScheduleCalendarHelper.dayKey(Date())

        return HStack(spacing: 8) {
            if section == .personal {
                Menu {
                    Button {
                        Haptics.tap()
                        selectedDate = ScheduleCalendarHelper.addDays(selectedDate, -7)
                    } label: { Label("上一周", systemImage: "chevron.left") }
                    Button {
                        Haptics.tap()
                        selectedDate = Date()
                    } label: { Label("本周 / 今天", systemImage: "calendar") }
                    Button {
                        Haptics.tap()
                        selectedDate = ScheduleCalendarHelper.addDays(selectedDate, 7)
                    } label: { Label("下一周", systemImage: "chevron.right") }
                } label: {
                    HStack(spacing: 4) {
                        Text(ScheduleCalendarHelper.monthTitle(selectedDate))
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(Theme.fg)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                    }
                }
            } else {
                let enabledCount = workspace.botSchedules.filter(\.enabled).count
                HStack(spacing: 6) {
                    Text("定时任务")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if !workspace.botSchedules.isEmpty {
                        Text("\(enabledCount)/\(workspace.botSchedules.count)")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Theme.s2, in: Capsule())
                    }
                }
            }

            Spacer(minLength: 4)

            // 个人日程 / Bot 定时 解耦切换胶囊
            HStack(spacing: 2) {
                ForEach(ScheduleTabSection.allCases, id: \.self) { sec in
                    let active = section == sec
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) { section = sec }
                    } label: {
                        Text(sec.rawValue)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Theme.onAccent : Theme.fg3)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 5)
                            .background(active ? Theme.accent : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Theme.s2, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))

            Button {
                Haptics.tap()
                withAnimation(.snappy(duration: 0.2)) {
                    showingSearch.toggle()
                    if !showingSearch { searchText = "" }
                }
            } label: {
                Image(systemName: showingSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                    .frame(width: 28, height: 30)
            }
            .buttonStyle(.plain)

            if section == .personal {
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.22)) { selectedDate = Date() }
                } label: {
                    Text("\(todayDay)日")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isTodaySelected ? Theme.fg : Theme.fg2)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到今天")
            } else {
                Button {
                    Haptics.tap()
                    Task { await workspace.refreshSchedules() }
                } label: {
                    if workspace.loadingSchedules {
                        ProgressView().controlSize(.mini).frame(width: 28, height: 30)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                            .frame(width: 28, height: 30)
                    }
                }
                .buttonStyle(.plain)
                .disabled(workspace.loadingSchedules)
                .accessibilityLabel("刷新定时任务")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    private var inlineSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Theme.fg3)
            TextField(section == .personal ? "搜索个人日程或备注…" : "搜索 Bot 定时任务、规则或指令…", text: $searchText)
                .font(.system(size: 14.5))
                .foregroundStyle(Theme.fg)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.fg4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var syncBanners: some View {
        if let notice = workspace.syncNotice {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                Text(notice)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.fg2)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.2)) { workspace.syncNotice = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }

        if !workspace.pendingOutbox.isEmpty {
            Button {
                Haptics.tap()
                Task { await workspace.refreshSchedules() }
            } label: {
                HStack(spacing: 6) {
                    if workspace.syncingOutbox {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "icloud.and.arrow.up")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                    }
                    Text(workspace.syncingOutbox ? "正在同步离线改动…" : "等待联网同步 · \(workspace.pendingOutbox.count) 项")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    if !workspace.syncingOutbox {
                        Text("立即重试")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    // MARK: - 个人日程：7 日周条 + 议程列表

    private var weekStrip: some View {
        let todayKey = ScheduleCalendarHelper.dayKey(Date())
        let selectedKey = ScheduleCalendarHelper.dayKey(selectedDate)

        return HStack(spacing: 0) {
            ForEach(weekDays, id: \.self) { day in
                let dKey = ScheduleCalendarHelper.dayKey(day)
                let isSelected = dKey == selectedKey
                let isToday = dKey == todayKey
                let dayNum = ScheduleCalendarHelper.calendar.component(.day, from: day)
                let dayEvents = personalOccurrences(on: day)

                Button {
                    Haptics.tap()
                    withAnimation(.snappy(duration: 0.2)) { selectedDate = day }
                } label: {
                    VStack(spacing: 6) {
                        Text(ScheduleCalendarHelper.shortWeekday(day))
                            .font(.system(size: 12, weight: isToday || isSelected ? .semibold : .regular))
                            .foregroundStyle(isToday || isSelected ? Theme.fg : Theme.fg3)

                        Text("\(dayNum)")
                            .font(.system(size: 15, weight: isToday || isSelected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isToday ? .white : isSelected ? Theme.onAccent : Theme.fg2)
                            .frame(width: 30, height: 30)
                            .background {
                                if isToday {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(notionRed)
                                } else if isSelected {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent)
                                }
                            }

                        HStack(spacing: 3) {
                            ForEach(Array(dayEvents.prefix(3).enumerated()), id: \.offset) { _, ev in
                                Circle()
                                    .fill(ev.color.accent.opacity(ev.isCompleted ? 0.35 : 0.95))
                                    .frame(width: 4.5, height: 4.5)
                            }
                        }
                        .frame(height: 5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .gesture(
            DragGesture(minimumDistance: 36)
                .onEnded { v in
                    if v.translation.width < -44 {
                        withAnimation(.snappy(duration: 0.22)) { selectedDate = ScheduleCalendarHelper.addDays(selectedDate, 7) }
                    } else if v.translation.width > 44 {
                        withAnimation(.snappy(duration: 0.22)) { selectedDate = ScheduleCalendarHelper.addDays(selectedDate, -7) }
                    }
                }
        )
    }

    private var agendaList: some View {
        let selStart = ScheduleCalendarHelper.startOfDay(selectedDate)
        let daysToShow = (0..<7).map { ScheduleCalendarHelper.addDays(selStart, $0) }
        let todayKey = ScheduleCalendarHelper.dayKey(Date())

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(daysToShow, id: \.self) { day in
                    let dayEvents = personalOccurrences(on: day)
                    let isSelectedDay = ScheduleCalendarHelper.dayKey(day) == ScheduleCalendarHelper.dayKey(selectedDate)
                    let isToday = ScheduleCalendarHelper.dayKey(day) == todayKey

                    if !dayEvents.isEmpty || isSelectedDay {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(ScheduleCalendarHelper.daySectionLabel(day))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isToday ? Theme.fg : Theme.fg3)
                                Spacer()
                                if isSelectedDay {
                                    Button {
                                        Haptics.tap()
                                        onCreatePersonalEvent(day, nil)
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.fg4)
                                            .frame(width: 26, height: 26)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)

                            if dayEvents.isEmpty {
                                Text("暂无日程，点右下角新建或直接让 Bot 帮你安排")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Theme.fg4)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 6)
                            } else {
                                VStack(spacing: 4) {
                                    ForEach(dayEvents) { occ in
                                        personalAgendaRow(occ)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 96)
        }
        .refreshable {
            await workspace.refreshSchedules()
        }
    }

    private func personalAgendaRow(_ occ: PersonalEventOccurrence) -> some View {
        let done = occ.isCompleted
        return Button {
            Haptics.tap()
            onEditPersonalEvent(occ.event)
        } label: {
            HStack(alignment: .center, spacing: 11) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(occ.color.accent)
                    .opacity(done ? 0.35 : 1)
                    .frame(width: 3.5, height: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text(occ.event.title)
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(done ? Theme.fg4 : Theme.fg)
                        .strikethrough(done, color: Theme.fg4)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text("\(occ.timeRangeText)  \(occ.durationText)")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(Theme.fg3)

                        if occ.repeatLabel != "不重复" {
                            Text("· \(occ.repeatLabel)")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.fg4)
                        }
                    }

                    if let note = occ.event.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        Text(note)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Button {
                    Haptics.tap()
                    toggleEventCompleted(occ.event)
                } label: {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(done ? occ.color.accent : Theme.fg4)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(done ? "标记为未完成" : "标记为已完成")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func toggleEventCompleted(_ ev: PersonalCalendarEvent) {
        var next = ev
        next.completed = !(ev.completed ?? false)
        Task {
            do {
                try await workspace.updatePersonalEvent(next)
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    // MARK: - 个人日程：3 日 24 小时时间轴网格（6 色自适应 + 重叠并排 + 点空白新建）

    private var threeDayTimeGrid: some View {
        let baseDay = ScheduleCalendarHelper.startOfDay(selectedDate)
        let columns = [baseDay, ScheduleCalendarHelper.addDays(baseDay, 1), ScheduleCalendarHelper.addDays(baseDay, 2)]
        let todayKey = ScheduleCalendarHelper.dayKey(Date())
        let hourHeight: CGFloat = 62
        let axisWidth: CGFloat = 50
        let tzOffset = TimeZone.current.secondsFromGMT() / 3600
        let tzLabel = tzOffset >= 0 ? "GMT+\(tzOffset)" : "GMT\(tzOffset)"

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(tzLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg4)
                    .frame(width: axisWidth)

                ForEach(columns, id: \.self) { col in
                    let isToday = ScheduleCalendarHelper.dayKey(col) == todayKey
                    let dayNum = ScheduleCalendarHelper.calendar.component(.day, from: col)
                    HStack(spacing: 4) {
                        Text(ScheduleCalendarHelper.shortWeekday(col))
                            .font(.system(size: 13, weight: isToday ? .semibold : .regular))
                            .foregroundStyle(isToday ? Theme.fg : Theme.fg3)

                        Text("\(dayNum)日")
                            .font(.system(size: 13, weight: isToday ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(isToday ? .white : Theme.fg3)
                            .padding(.horizontal, isToday ? 6 : 0)
                            .padding(.vertical, isToday ? 2.5 : 0)
                            .background {
                                if isToday {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(notionRed)
                                }
                            }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.line).frame(height: 0.5)
            }

            TimelineView(.periodic(from: .now, by: 60)) { timelineCtx in
                let nowComps = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: timelineCtx.date)
                let nowHour = CGFloat(nowComps.hour ?? 9) + CGFloat(nowComps.minute ?? 0) / 60.0
                let nowLabel = String(format: "%02d:%02d", nowComps.hour ?? 9, nowComps.minute ?? 0)

                ScrollViewReader { proxy in
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(0..<24, id: \.self) { hour in
                                    HStack(alignment: .top, spacing: 0) {
                                        Text(String(format: "%02d:00", hour))
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundStyle(Theme.fg4)
                                            .frame(width: axisWidth, alignment: .center)
                                            .offset(y: -6)

                                        VStack(spacing: 0) {
                                            Rectangle().fill(Theme.line).frame(height: 0.5)
                                            Spacer()
                                        }
                                    }
                                    .frame(height: hourHeight)
                                    .id("hour-\(hour)")
                                }
                            }

                            GeometryReader { geo in
                                let colW = (geo.size.width - axisWidth) / CGFloat(max(1, columns.count))

                                ForEach(Array(columns.enumerated()), id: \.offset) { colIdx, col in
                                    let x0 = axisWidth + CGFloat(colIdx) * colW
                                    let isToday = ScheduleCalendarHelper.dayKey(col) == todayKey

                                    Rectangle()
                                        .fill(Theme.line.opacity(0.7))
                                        .frame(width: 0.5, height: hourHeight * 24)
                                        .offset(x: x0)

                                    // 点击空白时间格快速创建日程
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .frame(width: colW, height: hourHeight * 24)
                                        .offset(x: x0)
                                        .onTapGesture { loc in
                                            let tappedHour = max(0, min(23, Int(loc.y / hourHeight)))
                                            Haptics.tap()
                                            onCreatePersonalEvent(col, tappedHour)
                                        }

                                    let laidOut = ScheduleCalendarHelper.layoutColumns(for: personalOccurrences(on: col))
                                    ForEach(laidOut, id: \.occ.id) { item in
                                        let ev = item.occ
                                        let topY = CGFloat(ev.startMinutesOfDay) / 60.0 * hourHeight
                                        let blockH = max(30, CGFloat(ev.durationMinutes) / 60.0 * hourHeight - 3)
                                        let subW = max(24, (colW - 6) / CGFloat(item.cols))
                                        let leftX = x0 + 3 + CGFloat(item.col) * subW
                                        let done = ev.isCompleted

                                        Button {
                                            Haptics.tap()
                                            onEditPersonalEvent(ev.event)
                                        } label: {
                                            HStack(spacing: 0) {
                                                Rectangle()
                                                    .fill(ev.color.accent)
                                                    .frame(width: 3)

                                                VStack(alignment: .leading, spacing: 1.5) {
                                                    Text(ev.event.title)
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                        .foregroundStyle(ev.color.blockText)
                                                        .strikethrough(done, color: ev.color.blockText)
                                                        .lineLimit(blockH < 44 ? 1 : 2)
                                                    if blockH >= 38 {
                                                        Text(ev.timeRangeText)
                                                            .font(.system(size: 10).monospacedDigit())
                                                            .foregroundStyle(ev.color.blockText.opacity(0.75))
                                                            .lineLimit(1)
                                                    }
                                                }
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 3.5)

                                                Spacer(minLength: 0)
                                            }
                                            .frame(width: max(22, subW - 2), height: blockH, alignment: .topLeading)
                                            .background(ev.color.softFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                    .strokeBorder(ev.color.accent.opacity(0.28), lineWidth: 0.6)
                                            )
                                            .opacity(done ? 0.55 : 1)
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: leftX, y: topY + 1)
                                    }

                                    if isToday {
                                        let lineY = nowHour * hourHeight
                                        HStack(spacing: 0) {
                                            Rectangle().fill(notionRed).frame(width: 2.5, height: 10)
                                            Rectangle().fill(notionRed).frame(width: max(20, colW - 2.5), height: 2)
                                        }
                                        .offset(x: x0, y: lineY - 5)
                                    }
                                }

                                if columns.contains(where: { ScheduleCalendarHelper.dayKey($0) == todayKey }) {
                                    Text(nowLabel)
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(notionRed, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .position(x: axisWidth / 2, y: nowHour * hourHeight)
                                }
                            }
                            .frame(height: hourHeight * 24)
                        }
                        .padding(.top, 10)
                        .padding(.bottom, 90)
                    }
                    .onAppear {
                        let targetHour = max(0, (nowComps.hour ?? 8) - 2)
                        proxy.scrollTo("hour-\(targetHour)", anchor: .top)
                    }
                }
            }
        }
    }

    // MARK: - Bot 定时任务独立视图（6 模式规则卡片 + Bot 筛选 + 立即运行 + 开关）

    private var botAutomationsContent: some View {
        VStack(spacing: 0) {
            if workspace.localBots.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        botFilterChip(id: nil, name: "全部 Bot", profile: nil)
                        ForEach(workspace.localBots) { bot in
                            botFilterChip(id: bot.id, name: bot.name, profile: bot)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }

            Divider().overlay(Theme.line)

            ScrollView {
                LazyVStack(spacing: 10) {
                    let list = filteredBotSchedules
                    if workspace.loadingSchedules && workspace.botSchedules.isEmpty {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding(.top, 80)
                    } else if list.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "clock.badge.checkmark")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(Theme.fg4)
                            Text(workspace.botSchedules.isEmpty ? "还没有 Bot 定时任务" : "没有匹配的定时任务")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                            Text("支持单次、每天、每周、每月、间隔窗口和 Cron 六种触发模式")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.fg4)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                            if workspace.botSchedules.isEmpty {
                                Button("新建定时任务") {
                                    Haptics.tap()
                                    onCreateBotSchedule()
                                }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                .padding(.top, 4)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 88)
                    } else {
                        ForEach(list) { item in
                            botAutomationCard(item)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 96)
            }
            .refreshable {
                await workspace.refreshSchedules()
            }
        }
    }

    private func botFilterChip(id: String?, name: String, profile: BotProfile?) -> some View {
        let active = botFilter == id
        return Button {
            Haptics.tap()
            withAnimation(.snappy(duration: 0.18)) { botFilter = id }
        } label: {
            HStack(spacing: 5) {
                if let profile {
                    BotAvatar(client: server.client, profile: profile, size: 18, forceCircleBacking: active)
                }
                Text(name)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
            }
            .padding(.horizontal, profile == nil ? 11 : 8)
            .padding(.vertical, 5.5)
            .background(active ? Theme.accent : Theme.s2, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: active ? 0 : 0.5))
        }
        .buttonStyle(.plain)
    }

    private func botAutomationCard(_ item: AggregatedSchedule) -> some View {
        let ruleText = Fmt.formatScheduleRule(item)
        let status = Fmt.formatScheduleStatusZh(item.last_status)
        let isRunningThis = runningScheduleID == "\(item.bot_id):\(item.id)"

        return Button {
            Haptics.tap()
            onEditBotSchedule(item)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(item.enabled ? Theme.fg : Theme.fg3)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: 4) {
                        BotAvatar(
                            client: server.client,
                            profile: BotProfile(id: item.bot_id, name: item.bot_name, instructions: nil, avatarSlot: item.bot_avatar_slot),
                            size: 16
                        )
                        Text(item.bot_name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Theme.homeCanvas.opacity(0.6), in: Capsule())
                }

                // 规则 + 状态 + 重叠策略
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(ruleText)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.s3, in: Capsule())

                    if (item.overlap ?? "skip") == "queue" {
                        Text("排队")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3)
                            .background(Theme.s3, in: Capsule())
                    }

                    if let status {
                        Text(status.text)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(statusColor(status.tone))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(statusBg(status.tone), in: Capsule())
                    }

                    Spacer(minLength: 0)
                }

                if let prompt = item.prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty, prompt != item.title {
                    Text(prompt)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    if !item.enabled {
                        Text("已暂停")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                    } else if let next = item.next_run_local, !next.isEmpty {
                        Text("下次：\(next)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                    } else {
                        Text("等待调度")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                    }

                    Spacer(minLength: 6)

                    Button {
                        Haptics.tap()
                        runNow(item)
                    } label: {
                        Group {
                            if isRunningThis {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.fg2)
                            }
                        }
                        .frame(width: 28, height: 28)
                        .background(Theme.homeCanvas.opacity(0.75), in: Circle())
                        .overlay(Circle().strokeBorder(Theme.line, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunningThis)
                    .accessibilityLabel("立即运行")

                    MonochromeSwitch(
                        isOn: Binding(
                            get: { item.enabled },
                            set: { val in
                                Task {
                                    do {
                                        try await workspace.toggleBotSchedule(botID: item.bot_id, scheduleID: item.id, enabled: val)
                                        actionError = nil
                                    } catch {
                                        actionError = error.localizedDescription
                                    }
                                }
                            }
                        )
                    )
                }
            }
            .padding(14)
            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
            .opacity(item.enabled ? 1 : 0.72)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onEditBotSchedule(item)
            } label: { Label("编辑定时任务", systemImage: "pencil") }
            Button {
                runNow(item)
            } label: { Label("立即运行一次", systemImage: "play.fill") }
            Button {
                Task {
                    do { try await workspace.toggleBotSchedule(botID: item.bot_id, scheduleID: item.id, enabled: !item.enabled) }
                    catch { actionError = error.localizedDescription }
                }
            } label: { Label(item.enabled ? "暂停" : "启用", systemImage: item.enabled ? "pause.circle" : "play.circle") }
            Divider()
            Button(role: .destructive) {
                deletingSchedule = item
            } label: { Label("删除", systemImage: "trash") }
        }
    }

    private func runNow(_ item: AggregatedSchedule) {
        let key = "\(item.bot_id):\(item.id)"
        runningScheduleID = key
        Task {
            do {
                try await workspace.runBotScheduleNow(botID: item.bot_id, scheduleID: item.id)
                Haptics.success()
                actionError = nil
            } catch {
                actionError = error.localizedDescription
                Haptics.error()
            }
            if runningScheduleID == key { runningScheduleID = nil }
        }
    }

    private func statusColor(_ tone: Fmt.ScheduleStatusTone) -> Color {
        switch tone {
        case .ok: return Theme.statusOnline
        case .warn: return Theme.warn
        case .danger: return Theme.danger
        case .neutral: return Theme.fg3
        }
    }

    private func statusBg(_ tone: Fmt.ScheduleStatusTone) -> Color {
        switch tone {
        case .ok: return Theme.statusOnline.opacity(0.14)
        case .warn: return Theme.warnSoft
        case .danger: return Theme.dangerSoft
        case .neutral: return Theme.s3
        }
    }
}

// MARK: - 日程底部悬浮栏（根据「个人日程 / Bot 定时」自适应）

struct ScheduleBottomBar: View {
    @Binding var section: ScheduleTabSection
    @Binding var botFilter: String?
    @Binding var displayMode: ScheduleDisplayMode
    let localBots: [BotProfile]
    var onCreatePersonal: () -> Void
    var onCreateAutomation: () -> Void

    var body: some View {
        HStack {
            Menu {
                Section("日程板块") {
                    ForEach(ScheduleTabSection.allCases, id: \.self) { sec in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { section = sec }
                        } label: {
                            if section == sec { Label(sec.rawValue, systemImage: "checkmark") }
                            else { Text(sec.rawValue) }
                        }
                    }
                }

                if section == .personal {
                    Section("日历视图") {
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.22)) { displayMode = .agenda }
                        } label: {
                            if displayMode == .agenda { Label("议程列表", systemImage: "checkmark") }
                            else { Label("议程列表", systemImage: "list.bullet") }
                        }
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.22)) { displayMode = .grid }
                        } label: {
                            if displayMode == .grid { Label("三日时间轴", systemImage: "checkmark") }
                            else { Label("三日时间轴", systemImage: "calendar.day.timeline.left") }
                        }
                    }
                } else if !localBots.isEmpty {
                    Section("按 Bot 筛选") {
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.18)) { botFilter = nil }
                        } label: {
                            if botFilter == nil { Label("全部 Bot", systemImage: "checkmark") }
                            else { Text("全部 Bot") }
                        }
                        ForEach(localBots) { bot in
                            Button {
                                Haptics.tap()
                                withAnimation(.snappy(duration: 0.18)) { botFilter = bot.id }
                            } label: {
                                if botFilter == bot.id { Label(bot.name, systemImage: "checkmark") }
                                else { Text(bot.name) }
                            }
                        }
                    }
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 48, height: 48)
                        .glassControl(shape: .circle, elevated: false)

                    if section == .automations && botFilter != nil {
                        Circle()
                            .fill(Theme.unreadBadge)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 1.5))
                            .offset(x: -2, y: 2)
                    }
                }
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("日程菜单")

            Spacer()

            if section == .personal {
                HStack(spacing: 4) {
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.22)) {
                            displayMode = (displayMode == .agenda) ? .grid : .agenda
                        }
                    } label: {
                        Image(systemName: displayMode == .agenda ? "calendar" : "list.bullet.rectangle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 52, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel(displayMode == .agenda ? "切换到时间轴视图" : "切换到议程视图")

                    Button {
                        Haptics.tap()
                        onCreatePersonal()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(Theme.fg)
                            .frame(width: 52, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassPressStyle())
                    .accessibilityLabel("新建个人日程")
                }
                .padding(.horizontal, 6)
                .frame(height: 48)
                .glassControl(shape: .capsule, elevated: false)
            } else {
                Button {
                    Haptics.tap()
                    onCreateAutomation()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                        Text("新建定时")
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(
                        Capsule()
                            .fill(Theme.accent)
                            .shadow(color: .black.opacity(0.22), radius: 10, x: 0, y: 4)
                    )
                    .overlay(Capsule().strokeBorder(Theme.glassStrokeTop, lineWidth: 0.75))
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("新建 Bot 定时任务")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Theme.homeCanvas.opacity(0), location: 0),
                    .init(color: Theme.homeCanvas.opacity(0.9), location: 0.45),
                    .init(color: Theme.homeCanvas, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }
}

// MARK: - 个人日程新建 / 编辑表单（6 色 + 重复 + 完成状态）

struct PersonalEventEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: HostWorkspaceStore
    let existing: PersonalCalendarEvent?

    @State private var title: String
    @State private var eventDate: Date
    @State private var durationMinutes: Int
    @State private var repeatRule: String // once | daily | weekdays | weekly
    @State private var color: PersonalEventColor
    @State private var note: String
    @State private var completed: Bool
    @State private var saving = false
    @State private var error: String?

    private let durationChoices = [15, 30, 45, 60, 90, 120, 180]
    private let repeatChoices: [(String, String)] = [
        ("once", "不重复"),
        ("daily", "每天"),
        ("weekdays", "工作日"),
        ("weekly", "每周"),
    ]

    init(
        workspace: HostWorkspaceStore,
        existing: PersonalCalendarEvent? = nil,
        defaultDate: Date = Date(),
        defaultHour: Int? = nil
    ) {
        self.workspace = workspace
        self.existing = existing

        let initialDate: Date = {
            if let existing {
                let base = ScheduleCalendarHelper.date(from: existing.date) ?? defaultDate
                return ScheduleCalendarHelper.calendar.date(
                    bySettingHour: existing.start_hour,
                    minute: existing.start_minute,
                    second: 0,
                    of: base
                ) ?? base
            }
            let h = defaultHour ?? 9
            return ScheduleCalendarHelper.calendar.date(bySettingHour: h, minute: 0, second: 0, of: defaultDate) ?? defaultDate
        }()

        self._title = State(initialValue: existing?.title ?? "")
        self._eventDate = State(initialValue: initialDate)
        self._durationMinutes = State(initialValue: max(15, existing?.duration_minutes ?? 60))
        self._repeatRule = State(initialValue: existing?.repeat_rule ?? "once")
        self._color = State(initialValue: PersonalEventColor.resolve(existing?.color))
        self._note = State(initialValue: existing?.note ?? "")
        self._completed = State(initialValue: existing?.completed ?? false)
    }

    private var endTimePreview: String {
        let comps = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: eventDate)
        let startMin = (comps.hour ?? 9) * 60 + (comps.minute ?? 0)
        let endMin = min(24 * 60, startMin + durationMinutes)
        return String(format: "%02d:%02d", (endMin / 60) % 24, endMin % 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error {
                        Text(error)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.danger)
                    }

                    TextField("日程标题", text: $title)
                        .font(.system(size: 16, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(spacing: 0) {
                        DatePicker("开始时间", selection: $eventDate, displayedComponents: [.date, .hourAndMinute])
                            .font(.system(size: 14.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                        Divider().overlay(Theme.line).padding(.leading, 14)

                        HStack {
                            Text("时长").font(.system(size: 14.5)).foregroundStyle(Theme.fg)
                            Text("至 \(endTimePreview)")
                                .font(.system(size: 12.5).monospacedDigit())
                                .foregroundStyle(Theme.fg4)
                            Spacer()
                            Picker("", selection: $durationMinutes) {
                                ForEach(durationChoices, id: \.self) { d in
                                    Text(d < 60 ? "\(d) 分钟" : "\(d / 60) 小时" + (d % 60 == 0 ? "" : " \(d % 60) 分")).tag(d)
                                }
                            }
                            .labelsHidden()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        Divider().overlay(Theme.line).padding(.leading, 14)

                        HStack {
                            Text("重复").font(.system(size: 14.5)).foregroundStyle(Theme.fg)
                            Spacer()
                            Picker("", selection: $repeatRule) {
                                ForEach(repeatChoices, id: \.0) { item in
                                    Text(item.1).tag(item.0)
                                }
                            }
                            .labelsHidden()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        if existing != nil {
                            Divider().overlay(Theme.line).padding(.leading, 14)
                            HStack {
                                Text("标记已完成").font(.system(size: 14.5)).foregroundStyle(Theme.fg)
                                Spacer()
                                MonochromeSwitch(isOn: $completed)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))

                    // 6 色 Notion 调色选择
                    VStack(alignment: .leading, spacing: 10) {
                        Text("颜色标签")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        HStack(spacing: 12) {
                            ForEach(PersonalEventColor.allCases) { opt in
                                let active = color == opt
                                Button {
                                    Haptics.tap()
                                    withAnimation(.snappy(duration: 0.16)) { color = opt }
                                } label: {
                                    VStack(spacing: 5) {
                                        ZStack {
                                            Circle()
                                                .fill(opt.accent)
                                                .frame(width: 28, height: 28)
                                            if active {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                        .padding(3)
                                        .overlay(
                                            Circle().strokeBorder(active ? opt.accent : Color.clear, lineWidth: 1.8)
                                        )

                                        Text(opt.label)
                                            .font(.system(size: 11, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? Theme.fg : Theme.fg4)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))

                    TextField("地点或备注（可选）", text: $note, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...5)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let existing {
                        Button(role: .destructive) {
                            deleteExisting(existing)
                        } label: {
                            Text("删除此日程")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.danger)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle(existing == nil ? "新建个人日程" : "编辑个人日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(saving)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            error = "请填写日程标题"
            return
        }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let comps = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: eventDate)
        let ev = PersonalCalendarEvent(
            id: existing?.id ?? "",
            title: cleanTitle,
            date: ScheduleCalendarHelper.dayKey(eventDate),
            start_hour: comps.hour ?? 9,
            start_minute: comps.minute ?? 0,
            duration_minutes: durationMinutes,
            repeat_rule: repeatRule,
            color: color.rawValue,
            note: cleanNote.isEmpty ? nil : cleanNote,
            completed: existing != nil ? completed : false,
            updated_at: existing?.updated_at
        )
        saving = true
        error = nil
        Task {
            do {
                if existing != nil {
                    try await workspace.updatePersonalEvent(ev)
                } else {
                    try await workspace.createPersonalEvent(ev)
                }
                Haptics.success()
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }

    private func deleteExisting(_ ev: PersonalCalendarEvent) {
        Haptics.tap()
        saving = true
        Task {
            do {
                try await workspace.deletePersonalEvent(ev.id)
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

// MARK: - 6 模式 Bot 定时任务编辑器（日程页 & 单 Bot 自动调度器共用）

enum BotAutomationBackend {
    case workspace(HostWorkspaceStore, defaultBotID: String?)
    case session(BotSession)
}

struct BotAutomationEditable: Hashable {
    var id: String
    var botID: String
    var title: String
    var prompt: String
    var enabled: Bool
    var kind: String
    var atLocal: String?
    var hour: Int?
    var minute: Int?
    var weekdays: [Int]?
    var monthDays: [Int]?
    var intervalMinutes: Int?
    var windowStart: String?
    var windowEnd: String?
    var cronExpr: String?
    var overlap: String?

    init(from agg: AggregatedSchedule) {
        self.id = agg.id
        self.botID = agg.bot_id
        self.title = agg.title
        self.prompt = agg.prompt ?? ""
        self.enabled = agg.enabled
        self.kind = agg.kind ?? "daily"
        self.atLocal = agg.at_local
        self.hour = agg.hour
        self.minute = agg.minute
        self.weekdays = agg.weekdays
        self.monthDays = agg.month_days
        self.intervalMinutes = agg.interval_minutes
        self.windowStart = agg.window_start
        self.windowEnd = agg.window_end
        self.cronExpr = agg.cron_expr
        self.overlap = agg.overlap
    }

    init(from s: Schedule, botID: String) {
        self.id = s.id
        self.botID = botID
        self.title = s.title
        self.prompt = s.prompt ?? ""
        self.enabled = s.enabled
        self.kind = s.kind ?? "daily"
        self.atLocal = s.at_local
        self.hour = s.hour
        self.minute = s.minute
        self.weekdays = s.weekdays
        self.monthDays = s.month_days
        self.intervalMinutes = s.interval_minutes
        self.windowStart = s.window_start
        self.windowEnd = s.window_end
        self.cronExpr = s.cron_expr
        self.overlap = s.overlap
    }
}

struct BotAutomationEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let backend: BotAutomationBackend
    let existing: BotAutomationEditable?
    var onSaved: (() -> Void)? = nil

    private enum TriggerKind: String, CaseIterable, Hashable {
        case once = "once"
        case daily = "daily"
        case weekly = "weekly"
        case monthly = "monthly"
        case interval = "interval"
        case cron = "cron"

        var label: String {
            switch self {
            case .once: return "单次"
            case .daily: return "每天"
            case .weekly: return "每周"
            case .monthly: return "每月"
            case .interval: return "间隔"
            case .cron: return "Cron"
            }
        }
    }

    @State private var title: String
    @State private var prompt: String
    @State private var selectedBotID: String
    @State private var kind: TriggerKind
    @State private var onceDate: Date
    @State private var clockTime: Date
    @State private var selectedWeekdays: Set<Int>
    @State private var selectedMonthDays: Set<Int>
    @State private var intervalMinutes: Int
    @State private var useWindow: Bool
    @State private var windowStart: Date
    @State private var windowEnd: Date
    @State private var useIntervalWeekdays: Bool
    @State private var cronExpr: String
    @State private var overlap: String // skip | queue
    @State private var saving = false
    @State private var error: String?

    private static let weekdayOrder: [(Int, String)] = [
        (1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (0, "日")
    ]
    private static let intervalPresets: [(Int, String)] = [
        (5, "5分"), (10, "10分"), (15, "15分"), (30, "30分"), (60, "1小时"), (120, "2小时"), (240, "4小时")
    ]
    private static let cronPresets: [(String, String)] = [
        ("每5分钟", "*/5 * * * *"),
        ("每小时", "0 * * * *"),
        ("工作日9点", "0 9 * * 1-5"),
        ("每月1日9点", "0 9 1 * *"),
        ("周五18点", "0 18 * * 5"),
    ]

    init(backend: BotAutomationBackend, existing: BotAutomationEditable? = nil, onSaved: (() -> Void)? = nil) {
        self.backend = backend
        self.existing = existing
        self.onSaved = onSaved

        let cal = ScheduleCalendarHelper.calendar
        let now = Date()

        let defaultBot: String = {
            if let existing { return existing.botID }
            switch backend {
            case .workspace(let ws, let def):
                return def ?? ws.localBots.first?.id ?? "main"
            case .session(let sess):
                return sess.ref.bot
            }
        }()

        let initKind = TriggerKind(rawValue: (existing?.kind ?? "daily").lowercased()) ?? .daily

        let initOnceDate: Date = {
            if let at = existing?.atLocal, at.count >= 16 {
                let f = DateFormatter()
                f.calendar = Calendar(identifier: .gregorian)
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd HH:mm"
                if let parsed = f.date(from: String(at.prefix(16))) { return parsed }
            }
            return cal.date(byAdding: .hour, value: 1, to: now) ?? now
        }()

        let initClock = cal.date(
            bySettingHour: existing?.hour ?? 9,
            minute: existing?.minute ?? 0,
            second: 0,
            of: now
        ) ?? now

        let initWeekdays: Set<Int> = {
            if let w = existing?.weekdays, !w.isEmpty { return Set(w) }
            return Set([1, 2, 3, 4, 5])
        }()

        let initMonthDays: Set<Int> = {
            if let md = existing?.monthDays, !md.isEmpty { return Set(md) }
            return Set([1])
        }()

        func parseHHMM(_ raw: String?, fallbackH: Int, fallbackM: Int) -> Date {
            if let raw, raw.count >= 5 {
                let parts = raw.prefix(5).split(separator: ":")
                if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
                    return cal.date(bySettingHour: h, minute: m, second: 0, of: now) ?? now
                }
            }
            return cal.date(bySettingHour: fallbackH, minute: fallbackM, second: 0, of: now) ?? now
        }

        let hasWin = !(existing?.windowStart ?? "").isEmpty && !(existing?.windowEnd ?? "").isEmpty
        let hasIntWeekdays = initKind == .interval && !(existing?.weekdays ?? []).isEmpty

        self._title = State(initialValue: existing?.title ?? "")
        self._prompt = State(initialValue: existing?.prompt ?? "")
        self._selectedBotID = State(initialValue: defaultBot)
        self._kind = State(initialValue: initKind)
        self._onceDate = State(initialValue: initOnceDate)
        self._clockTime = State(initialValue: initClock)
        self._selectedWeekdays = State(initialValue: initWeekdays)
        self._selectedMonthDays = State(initialValue: initMonthDays)
        self._intervalMinutes = State(initialValue: max(1, min(1440, existing?.intervalMinutes ?? 30)))
        self._useWindow = State(initialValue: hasWin)
        self._windowStart = State(initialValue: parseHHMM(existing?.windowStart, fallbackH: 9, fallbackM: 0))
        self._windowEnd = State(initialValue: parseHHMM(existing?.windowEnd, fallbackH: 22, fallbackM: 0))
        self._useIntervalWeekdays = State(initialValue: hasIntWeekdays)
        self._cronExpr = State(initialValue: existing?.cronExpr ?? "0 9 * * 1-5")
        self._overlap = State(initialValue: (existing?.overlap ?? "skip") == "queue" ? "queue" : "skip")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error {
                        Text(error)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.danger)
                    }

                    TextField("任务标题（如：每日晨报、每小时巡检）", text: $title)
                        .font(.system(size: 16, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if case .workspace(let ws, _) = backend, !ws.localBots.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("执行 Bot")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.fg3)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(ws.localBots) { bot in
                                        let active = selectedBotID == bot.id
                                        Button {
                                            Haptics.tap()
                                            selectedBotID = bot.id
                                        } label: {
                                            HStack(spacing: 6) {
                                                BotAvatar(client: ws.client, profile: bot, size: 22, forceCircleBacking: active)
                                                Text(bot.name)
                                                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                                    .foregroundStyle(active ? Theme.onAccent : Theme.fg)
                                            }
                                            .padding(.leading, 6)
                                            .padding(.trailing, 11)
                                            .padding(.vertical, 6)
                                            .background(active ? Theme.accent : Theme.s2, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(existing != nil && existing?.botID != bot.id)
                                    }
                                }
                            }
                        }
                    }

                    // 6 模式触发节奏选择器
                    VStack(alignment: .leading, spacing: 10) {
                        Text("触发模式")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(TriggerKind.allCases, id: \.self) { k in
                                let active = kind == k
                                Button {
                                    Haptics.tap()
                                    withAnimation(.snappy(duration: 0.16)) { kind = k }
                                } label: {
                                    Text(k.label)
                                        .font(.system(size: 13.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(active ? Theme.accent : Theme.s2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    triggerConfigCard

                    // 重叠策略
                    VStack(alignment: .leading, spacing: 8) {
                        Text("重叠处理策略")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                        Picker("重叠策略", selection: $overlap) {
                            Text("上次未完则跳过").tag("skip")
                            Text("排队等待执行").tag("queue")
                        }
                        .pickerStyle(.segmented)
                    }

                    // Prompt 指令
                    VStack(alignment: .leading, spacing: 8) {
                        Text("执行指令（Prompt）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                        TextField("到点时发给 Bot 的具体指令…", text: $prompt, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(3...6)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if let existing {
                        VStack(spacing: 10) {
                            Button {
                                Haptics.tap()
                                runExistingNow(existing)
                            } label: {
                                Text("立即运行一次")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.fg)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                deleteExisting(existing)
                            } label: {
                                Text("删除此定时任务")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.danger)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle(existing == nil ? "新建 Bot 定时任务" : "编辑定时任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(saving)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var triggerConfigCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch kind {
            case .once:
                DatePicker("执行日期与时间", selection: $onceDate, displayedComponents: [.date, .hourAndMinute])
                    .font(.system(size: 14.5))

            case .daily:
                DatePicker("每天触发时间", selection: $clockTime, displayedComponents: [.hourAndMinute])
                    .font(.system(size: 14.5))

            case .weekly:
                DatePicker("触发时间", selection: $clockTime, displayedComponents: [.hourAndMinute])
                    .font(.system(size: 14.5))
                Divider().overlay(Theme.line)
                weekdaySelector

            case .monthly:
                DatePicker("触发时间", selection: $clockTime, displayedComponents: [.hourAndMinute])
                    .font(.system(size: 14.5))
                Divider().overlay(Theme.line)
                VStack(alignment: .leading, spacing: 8) {
                    Text("选择每月日期（可多选）")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg3)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                        ForEach(1...31, id: \.self) { day in
                            let active = selectedMonthDays.contains(day)
                            Button {
                                Haptics.tap()
                                if active {
                                    if selectedMonthDays.count > 1 { selectedMonthDays.remove(day) }
                                } else {
                                    selectedMonthDays.insert(day)
                                }
                            } label: {
                                Text("\(day)")
                                    .font(.system(size: 13, weight: active ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 32)
                                    .background(active ? Theme.accent : Theme.homeCanvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

            case .interval:
                VStack(alignment: .leading, spacing: 10) {
                    Stepper(value: $intervalMinutes, in: 1...1440, step: intervalMinutes >= 60 ? 15 : 5) {
                        HStack {
                            Text("间隔周期")
                                .font(.system(size: 14.5))
                            Spacer()
                            Text(intervalMinutes >= 60 && intervalMinutes % 60 == 0
                                 ? "每 \(intervalMinutes / 60) 小时"
                                 : "每 \(intervalMinutes) 分钟")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.fg2)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.intervalPresets, id: \.0) { mins, lbl in
                                let active = intervalMinutes == mins
                                Button {
                                    Haptics.tap()
                                    intervalMinutes = mins
                                } label: {
                                    Text(lbl)
                                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Theme.onAccent : Theme.fg3)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(active ? Theme.accent : Theme.homeCanvas.opacity(0.65), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Divider().overlay(Theme.line)

                    HStack {
                        Text("限定生效时段")
                            .font(.system(size: 14.5))
                        Spacer()
                        MonochromeSwitch(isOn: $useWindow)
                    }

                    if useWindow {
                        HStack(spacing: 12) {
                            DatePicker("起", selection: $windowStart, displayedComponents: [.hourAndMinute])
                                .labelsHidden()
                            Text("至").font(.system(size: 13)).foregroundStyle(Theme.fg3)
                            DatePicker("止", selection: $windowEnd, displayedComponents: [.hourAndMinute])
                                .labelsHidden()
                            Spacer()
                        }
                    }

                    Divider().overlay(Theme.line)

                    HStack {
                        Text("限定星期")
                            .font(.system(size: 14.5))
                        Spacer()
                        MonochromeSwitch(isOn: $useIntervalWeekdays)
                    }

                    if useIntervalWeekdays {
                        weekdaySelector
                    }
                }

            case .cron:
                VStack(alignment: .leading, spacing: 10) {
                    Text("标准 5 段 Cron 表达式（分 时 日 月 周）")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg3)

                    TextField("例如：0 9 * * 1-5", text: $cronExpr)
                        .font(.system(size: 15, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Theme.homeCanvas.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.cronPresets, id: \.1) { name, expr in
                                let active = cronExpr.trimmingCharacters(in: .whitespaces) == expr
                                Button {
                                    Haptics.tap()
                                    cronExpr = expr
                                } label: {
                                    Text(name)
                                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Theme.onAccent : Theme.fg3)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(active ? Theme.accent : Theme.homeCanvas.opacity(0.65), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private var weekdaySelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Self.weekdayOrder, id: \.0) { day, label in
                    let active = selectedWeekdays.contains(day)
                    Button {
                        Haptics.tap()
                        if active {
                            if selectedWeekdays.count > 1 { selectedWeekdays.remove(day) }
                        } else {
                            selectedWeekdays.insert(day)
                        }
                    } label: {
                        Text(label)
                            .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(active ? Theme.accent : Theme.homeCanvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                presetChip("工作日") { selectedWeekdays = Set([1, 2, 3, 4, 5]) }
                presetChip("周末") { selectedWeekdays = Set([0, 6]) }
                presetChip("每天") { selectedWeekdays = Set([0, 1, 2, 3, 4, 5, 6]) }
            }
        }
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.fg3)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.homeCanvas.opacity(0.65), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func hhmmString(_ date: Date) -> String {
        let c = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0)
    }

    private func buildPayload() -> (payload: ScheduleDraftPayload?, error: String?) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return (nil, "请填写任务标题") }
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let comps = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: clockTime)
        let h = comps.hour ?? 9
        let m = comps.minute ?? 0

        var draft = ScheduleDraftPayload(
            title: cleanTitle,
            prompt: cleanPrompt.isEmpty ? cleanTitle : cleanPrompt,
            kind: kind.rawValue,
            timezone: TimeZone.current.identifier,
            overlap: overlap,
            enabled: existing?.enabled ?? true
        )

        switch kind {
        case .once:
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm"
            draft.at_local = f.string(from: onceDate)
        case .daily:
            draft.hour = h
            draft.minute = m
        case .weekly:
            let days = selectedWeekdays.sorted()
            guard !days.isEmpty else { return (nil, "请至少选择一天") }
            draft.hour = h
            draft.minute = m
            draft.weekdays = days
        case .monthly:
            let days = selectedMonthDays.sorted()
            guard !days.isEmpty else { return (nil, "请至少选择一个日期") }
            draft.hour = h
            draft.minute = m
            draft.month_days = days
        case .interval:
            draft.interval_minutes = max(1, min(1440, intervalMinutes))
            if useWindow {
                draft.window_start = hhmmString(windowStart)
                draft.window_end = hhmmString(windowEnd)
            }
            if useIntervalWeekdays {
                draft.weekdays = selectedWeekdays.sorted()
            }
        case .cron:
            let expr = cronExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard expr.split(whereSeparator: \.isWhitespace).count == 5 else {
                return (nil, "Cron 表达式需为 5 段（分 时 日 月 周）")
            }
            draft.cron_expr = expr
        }
        return (draft, nil)
    }

    private func save() {
        let built = buildPayload()
        guard let draft = built.payload else {
            error = built.error
            return
        }
        saving = true
        error = nil
        Task {
            do {
                switch backend {
                case .workspace(let ws, _):
                    if let existing {
                        try await ws.updateBotSchedule(botID: existing.botID, scheduleID: existing.id, draft: draft)
                    } else {
                        try await ws.createBotSchedule(botID: selectedBotID, draft: draft)
                    }
                case .session(let sess):
                    if let existing {
                        _ = try await sess.updateSchedule(id: existing.id, draft)
                    } else {
                        _ = try await sess.createSchedule(draft)
                    }
                }
                Haptics.success()
                onSaved?()
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }

    private func runExistingNow(_ item: BotAutomationEditable) {
        saving = true
        Task {
            do {
                switch backend {
                case .workspace(let ws, _):
                    try await ws.runBotScheduleNow(botID: item.botID, scheduleID: item.id)
                case .session(let sess):
                    try await sess.schedule(item.id, "run")
                }
                Haptics.success()
                onSaved?()
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }

    private func deleteExisting(_ item: BotAutomationEditable) {
        Haptics.tap()
        saving = true
        Task {
            do {
                switch backend {
                case .workspace(let ws, _):
                    try await ws.deleteBotSchedule(botID: item.botID, scheduleID: item.id)
                case .session(let sess):
                    try await sess.schedule(item.id, "delete")
                }
                onSaved?()
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
