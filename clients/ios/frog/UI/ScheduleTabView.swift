import SwiftUI

// MARK: - 日程数据枚举与统一视图项

enum ScheduleKind: String, CaseIterable, Hashable {
    case bot = "Bot 自动化"
    case personal = "个人日程"
}

enum ScheduleSourceFilter: String, CaseIterable, Hashable {
    case all = "全部"
    case bot = "Bot 自动化"
    case personal = "个人"
}

enum ScheduleDisplayMode: String, Hashable {
    case agenda   // 周条 + 议程列表
    case grid     // 3日 24 小时时间轴网格
}

/// 统一承载一条 Bot 自动化计划或个人日历事件在某一天上的展示实例
struct ScheduleOccurrence: Identifiable, Hashable {
    let id: String              // sourceID + "@" + dateKey
    let sourceID: String        // schedule.id 或 calendarEvent.id
    let kind: ScheduleKind
    let dateKey: String         // YYYY-MM-DD
    let title: String
    let startHour: Int
    let startMinute: Int
    let durationMinutes: Int
    let repeatLabel: String
    let enabled: Bool
    let botID: String?
    let botName: String?
    let botAvatarSlot: Int?
    let noteOrPrompt: String

    // 回溯原始对象供编辑弹窗使用
    let rawBotSchedule: AggregatedSchedule?
    let rawPersonalEvent: PersonalCalendarEvent?

    var startMinutesOfDay: Int { startHour * 60 + startMinute }
    var endMinutesOfDay: Int { min(24 * 60, startMinutesOfDay + durationMinutes) }

    var timeRangeText: String {
        let s = String(format: "%02d:%02d", startHour, startMinute)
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

    static func matchesBotSchedule(_ s: AggregatedSchedule, on date: Date) -> Bool {
        let targetKey = dayKey(date)
        switch s.kind {
        case "daily":
            return true
        case "weekly":
            let w = goWeekday(date)
            return (s.weekdays ?? []).contains(w)
        case "once":
            if let at = s.at_local, at.count >= 10 {
                return String(at.prefix(10)) == targetKey
            }
            if let next = s.next_run_local, next.count >= 10 {
                return String(next.prefix(10)) == targetKey
            }
            return false
        default:
            return false
        }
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

    static func repeatLabel(for s: AggregatedSchedule) -> String {
        switch s.kind {
        case "daily": return "每天"
        case "weekly":
            let days = Set(s.weekdays ?? [])
            if days == Set([1, 2, 3, 4, 5]) { return "工作日" }
            let names = ["日", "一", "二", "三", "四", "五", "六"]
            let text = (s.weekdays ?? []).sorted().compactMap { (0..<7).contains($0) ? "周" + names[$0] : nil }.joined(separator: "、")
            return text.isEmpty ? "每周" : "每" + text
        default:
            return "不重复"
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
}

// MARK: - 日程主视图（Notion 日历风格：周条议程 + 3日时间轴 + Bot 自动化与个人日程真实接口）

struct ScheduleTabView: View {
    let server: ServerEntry
    let workspace: HostWorkspaceStore
    @Binding var sourceFilter: ScheduleSourceFilter
    @Binding var displayMode: ScheduleDisplayMode
    @Binding var selectedDate: Date
    @Binding var searchText: String
    @Binding var showingSearch: Bool
    var onEditOccurrence: (ScheduleOccurrence) -> Void
    var onCreateForDate: (Date) -> Void

    @State private var actionError: String?

    private let notionRed = Color(red: 0.89, green: 0.37, blue: 0.32)
    private let personalBar = Color(red: 0.36, green: 0.52, blue: 0.72)
    private let botBar = Color.dynamic(0x1d1d1f, 0xd8d8de)

    private var weekDays: [Date] {
        let mon = ScheduleCalendarHelper.weekStart(containing: selectedDate)
        return (0..<7).map { ScheduleCalendarHelper.addDays(mon, $0) }
    }

    private func occurrences(on date: Date) -> [ScheduleOccurrence] {
        let key = ScheduleCalendarHelper.dayKey(date)
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [ScheduleOccurrence] = []

        if sourceFilter == .all || sourceFilter == .bot {
            for s in workspace.botSchedules where ScheduleCalendarHelper.matchesBotSchedule(s, on: date) {
                var h = s.hour ?? 9
                var m = s.minute ?? 0
                if s.kind == "once", let at = s.at_local, at.count >= 16 {
                    let parts = at.dropFirst(11).prefix(5).split(separator: ":")
                    if parts.count == 2, let hh = Int(parts[0]), let mm = Int(parts[1]) {
                        h = hh; m = mm
                    }
                }
                let occ = ScheduleOccurrence(
                    id: "bot:\(s.bot_id):\(s.id)@\(key)",
                    sourceID: s.id,
                    kind: .bot,
                    dateKey: key,
                    title: s.title,
                    startHour: h,
                    startMinute: m,
                    durationMinutes: 30,
                    repeatLabel: ScheduleCalendarHelper.repeatLabel(for: s),
                    enabled: s.enabled,
                    botID: s.bot_id,
                    botName: s.bot_name,
                    botAvatarSlot: s.bot_avatar_slot,
                    noteOrPrompt: s.prompt ?? "",
                    rawBotSchedule: s,
                    rawPersonalEvent: nil
                )
                if q.isEmpty || occ.title.lowercased().contains(q) || (occ.botName?.lowercased().contains(q) ?? false) || occ.noteOrPrompt.lowercased().contains(q) {
                    out.append(occ)
                }
            }
        }

        if sourceFilter == .all || sourceFilter == .personal {
            for ev in workspace.personalEvents where ScheduleCalendarHelper.matchesPersonalEvent(ev, on: date) {
                let occ = ScheduleOccurrence(
                    id: "per:\(ev.id)@\(key)",
                    sourceID: ev.id,
                    kind: .personal,
                    dateKey: key,
                    title: ev.title,
                    startHour: ev.start_hour,
                    startMinute: ev.start_minute,
                    durationMinutes: max(15, ev.duration_minutes),
                    repeatLabel: ScheduleCalendarHelper.repeatLabel(for: ev.repeat_rule),
                    enabled: true,
                    botID: nil,
                    botName: nil,
                    botAvatarSlot: nil,
                    noteOrPrompt: ev.note ?? "",
                    rawBotSchedule: nil,
                    rawPersonalEvent: ev
                )
                if q.isEmpty || occ.title.lowercased().contains(q) || occ.noteOrPrompt.lowercased().contains(q) {
                    out.append(occ)
                }
            }
        }

        return out.sorted {
            if $0.startMinutesOfDay != $1.startMinutesOfDay { return $0.startMinutesOfDay < $1.startMinutesOfDay }
            return $0.title < $1.title
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            monthHeader

            if showingSearch {
                inlineSearchBar
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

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

            if let err = actionError ?? workspace.lastError {
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }

            if displayMode == .agenda {
                weekStrip
                Divider().overlay(Theme.line)
                agendaList
            } else {
                threeDayTimeGrid
            }
        }
        .task(id: server.id) {
            await workspace.refreshSchedules()
        }
    }

    // MARK: - 顶部月份行 + 来源切换 + 搜索 + 回到今天

    private var monthHeader: some View {
        let todayDay = ScheduleCalendarHelper.calendar.component(.day, from: Date())
        let isTodaySelected = ScheduleCalendarHelper.dayKey(selectedDate) == ScheduleCalendarHelper.dayKey(Date())

        return HStack(spacing: 8) {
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

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                ForEach(ScheduleSourceFilter.allCases, id: \.self) { f in
                    let active = sourceFilter == f
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.2)) { sourceFilter = f }
                    } label: {
                        Text(f == .bot ? "Bot" : f.rawValue)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Theme.onAccent : Theme.fg3)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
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
            TextField("搜索日程或 Bot 自动化…", text: $searchText)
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
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }

    // MARK: - 议程视图：7日周条 + 按日议程列表

    private var weekStrip: some View {
        let todayKey = ScheduleCalendarHelper.dayKey(Date())
        let selectedKey = ScheduleCalendarHelper.dayKey(selectedDate)

        return HStack(spacing: 0) {
            ForEach(weekDays, id: \.self) { day in
                let dKey = ScheduleCalendarHelper.dayKey(day)
                let isSelected = dKey == selectedKey
                let isToday = dKey == todayKey
                let dayNum = ScheduleCalendarHelper.calendar.component(.day, from: day)
                let hasEvents = !occurrences(on: day).isEmpty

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

                        Circle()
                            .fill(hasEvents ? Theme.fg3 : Color.clear)
                            .frame(width: 4, height: 4)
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
                    let dayEvents = occurrences(on: day)
                    let isSelectedDay = ScheduleCalendarHelper.dayKey(day) == ScheduleCalendarHelper.dayKey(selectedDate)
                    let isToday = ScheduleCalendarHelper.dayKey(day) == todayKey

                    if !dayEvents.isEmpty || isSelectedDay {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(ScheduleCalendarHelper.daySectionLabel(day))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isToday ? Theme.fg : Theme.fg3)
                                Spacer()
                                if isSelectedDay {
                                    Button {
                                        Haptics.tap()
                                        onCreateForDate(day)
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.fg4)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)

                            if dayEvents.isEmpty {
                                Text("暂无安排，点右下角新建")
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(Theme.fg4)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 6)
                            } else {
                                VStack(spacing: 4) {
                                    ForEach(dayEvents) { occ in
                                        agendaRow(occ)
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

    private func agendaRow(_ occ: ScheduleOccurrence) -> some View {
        Button {
            Haptics.tap()
            onEditOccurrence(occ)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(occ.kind == .personal ? personalBar : botBar)
                    .opacity(occ.enabled ? 1 : 0.32)
                    .frame(width: 3.5, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(occ.title)
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(occ.enabled ? Theme.fg : Theme.fg3)
                            .lineLimit(1)

                        if occ.kind == .bot, let botName = occ.botName {
                            HStack(spacing: 4) {
                                BotAvatar(
                                    client: server.client,
                                    profile: BotProfile(id: occ.botID ?? "", name: botName, instructions: nil, avatarSlot: occ.botAvatarSlot),
                                    size: 16
                                )
                                Text(botName)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.s2, in: Capsule())
                        }
                    }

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
                }

                Spacer(minLength: 8)

                if occ.kind == .bot, let botID = occ.botID {
                    MonochromeSwitch(
                        isOn: Binding(
                            get: { occ.enabled },
                            set: { val in
                                Task {
                                    do { try await workspace.toggleBotSchedule(botID: botID, scheduleID: occ.sourceID, enabled: val) }
                                    catch { actionError = error.localizedDescription }
                                }
                            }
                        )
                    )
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    // MARK: - 3日 24小时时间轴网格（实时珊瑚红当前时间线）

    private var threeDayTimeGrid: some View {
        let baseDay = ScheduleCalendarHelper.startOfDay(selectedDate)
        let columns = [baseDay, ScheduleCalendarHelper.addDays(baseDay, 1), ScheduleCalendarHelper.addDays(baseDay, 2)]
        let todayKey = ScheduleCalendarHelper.dayKey(Date())
        let hourHeight: CGFloat = 62
        let axisWidth: CGFloat = 52
        let tzOffset = TimeZone.current.secondsFromGMT() / 3600
        let tzLabel = tzOffset >= 0 ? "GMT+\(tzOffset)" : "GMT\(tzOffset)"

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(tzLabel)
                    .font(.system(size: 11))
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
                                            .font(.system(size: 11).monospacedDigit())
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

                                    let events = occurrences(on: col).filter(\.enabled)
                                    ForEach(events) { ev in
                                        let topY = CGFloat(ev.startMinutesOfDay) / 60.0 * hourHeight
                                        let blockH = max(32, CGFloat(ev.durationMinutes) / 60.0 * hourHeight - 3)
                                        let isPersonal = ev.kind == .personal

                                        Button {
                                            Haptics.tap()
                                            onEditOccurrence(ev)
                                        } label: {
                                            HStack(spacing: 0) {
                                                Rectangle()
                                                    .fill(isPersonal ? personalBar : botBar)
                                                    .frame(width: 3)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(ev.title)
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                        .foregroundStyle(Theme.fg)
                                                        .lineLimit(2)
                                                    Text(ev.timeRangeText)
                                                        .font(.system(size: 10).monospacedDigit())
                                                        .foregroundStyle(Theme.fg3)
                                                        .lineLimit(1)
                                                }
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 4)

                                                Spacer(minLength: 0)
                                            }
                                            .frame(width: max(40, colW - 6), height: blockH, alignment: .topLeading)
                                            .background(
                                                isPersonal ? personalBar.opacity(0.22) : Theme.s2.opacity(0.95),
                                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
                                        }
                                        .buttonStyle(.plain)
                                        .offset(x: x0 + 3, y: topY + 1)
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
}

// MARK: - 日程底部悬浮栏（左圆形菜单按钮 + 右双按钮毛玻璃胶囊）

struct ScheduleBottomBar: View {
    @Binding var sourceFilter: ScheduleSourceFilter
    @Binding var displayMode: ScheduleDisplayMode
    var onCreate: () -> Void

    var body: some View {
        HStack {
            Menu {
                Section("显示来源") {
                    ForEach(ScheduleSourceFilter.allCases, id: \.self) { f in
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy(duration: 0.2)) { sourceFilter = f }
                        } label: {
                            if sourceFilter == f { Label(f.rawValue, systemImage: "checkmark") }
                            else { Text(f.rawValue) }
                        }
                    }
                }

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
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 48, height: 48)
                        .glassControl(shape: .circle, elevated: false)

                    if sourceFilter != .all {
                        Circle()
                            .fill(Theme.unreadBadge)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(Theme.homeCanvas, lineWidth: 1.5))
                            .offset(x: -2, y: 2)
                    }
                }
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("日程筛选菜单")

            Spacer()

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
                    onCreate()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .frame(width: 52, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityLabel("新建日程")
            }
            .padding(.horizontal, 6)
            .frame(height: 48)
            .glassControl(shape: .capsule, elevated: false)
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

// MARK: - 新建 / 编辑日程表单（直连 Bot Schedules & Host Personal Calendar API）

struct ScheduleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: HostWorkspaceStore
    let existing: ScheduleOccurrence?

    @State private var title: String
    @State private var kind: ScheduleKind
    @State private var eventDate: Date
    @State private var durationMinutes: Int
    @State private var repeatRule: String // once | daily | weekdays | weekly
    @State private var selectedBotID: String
    @State private var note: String
    @State private var saving = false
    @State private var error: String?

    private let durationChoices = [15, 30, 45, 60, 90, 120]
    private let repeatChoices: [(String, String)] = [
        ("once", "不重复"),
        ("daily", "每天"),
        ("weekdays", "工作日"),
        ("weekly", "每周"),
    ]

    init(workspace: HostWorkspaceStore, existing: ScheduleOccurrence? = nil, defaultDate: Date = Date()) {
        self.workspace = workspace
        self.existing = existing

        let initialKind: ScheduleKind = existing?.kind ?? .bot
        let initialDate: Date = {
            let base = existing.flatMap { ScheduleCalendarHelper.date(from: $0.dateKey) } ?? defaultDate
            let h = existing?.startHour ?? 9
            let m = existing?.startMinute ?? 0
            return ScheduleCalendarHelper.calendar.date(bySettingHour: h, minute: m, second: 0, of: base) ?? base
        }()

        let initialRepeat: String = {
            if let per = existing?.rawPersonalEvent { return per.repeat_rule }
            if let bot = existing?.rawBotSchedule {
                if bot.kind == "daily" { return "daily" }
                if bot.kind == "weekly" {
                    let s = Set(bot.weekdays ?? [])
                    return s == Set([1, 2, 3, 4, 5]) ? "weekdays" : "weekly"
                }
                return "once"
            }
            return initialKind == .bot ? "daily" : "once"
        }()

        self._title = State(initialValue: existing?.title ?? "")
        self._kind = State(initialValue: initialKind)
        self._eventDate = State(initialValue: initialDate)
        self._durationMinutes = State(initialValue: existing?.durationMinutes ?? 30)
        self._repeatRule = State(initialValue: initialRepeat)
        self._selectedBotID = State(initialValue: existing?.botID ?? workspace.localBots.first?.id ?? "main")
        self._note = State(initialValue: existing?.noteOrPrompt ?? "")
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

                    // 仅新建时允许切换类型（编辑时锁定原类型，避免跨接口冲突）
                    if existing == nil {
                        HStack(spacing: 8) {
                            ForEach(ScheduleKind.allCases, id: \.self) { k in
                                let active = kind == k
                                Button {
                                    Haptics.tap()
                                    withAnimation(.snappy(duration: 0.18)) {
                                        kind = k
                                        if k == .personal && repeatRule == "daily" { repeatRule = "once" }
                                    }
                                } label: {
                                    Text(k.rawValue)
                                        .font(.system(size: 14, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(active ? Theme.accent : Theme.s2, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    TextField(kind == .bot ? "自动化任务名称" : "日程标题", text: $title)
                        .font(.system(size: 16, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if kind == .bot {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("执行 Bot")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.fg3)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(workspace.localBots) { bot in
                                        let active = selectedBotID == bot.id
                                        Button {
                                            Haptics.tap()
                                            selectedBotID = bot.id
                                        } label: {
                                            HStack(spacing: 6) {
                                                BotAvatar(client: workspace.client, profile: bot, size: 22, forceCircleBacking: active)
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

                    VStack(spacing: 0) {
                        DatePicker("日期与时间", selection: $eventDate, displayedComponents: [.date, .hourAndMinute])
                            .font(.system(size: 14.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                        if kind == .personal {
                            Divider().overlay(Theme.line).padding(.leading, 14)
                            HStack {
                                Text("时长").font(.system(size: 14.5)).foregroundStyle(Theme.fg)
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
                        }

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
                    }
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))

                    TextField(kind == .bot ? "触发时发给 Bot 的执行指令" : "地点或备注（可选）", text: $note, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...5)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let existing {
                        VStack(spacing: 10) {
                            if existing.kind == .bot, let botID = existing.botID {
                                Button {
                                    Haptics.tap()
                                    Task {
                                        do {
                                            try await workspace.runBotScheduleNow(botID: botID, scheduleID: existing.sourceID)
                                            Haptics.success()
                                            dismiss()
                                        } catch {
                                            self.error = error.localizedDescription
                                        }
                                    }
                                } label: {
                                    Text("立即运行一次")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.fg)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }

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
                }
                .padding(18)
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle(existing == nil ? "新建日程" : "调整日程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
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
            error = "请填写标题"
            return
        }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let comps = ScheduleCalendarHelper.calendar.dateComponents([.hour, .minute], from: eventDate)
        let hour = comps.hour ?? 9
        let minute = comps.minute ?? 0

        saving = true
        error = nil
        Task {
            do {
                if kind == .bot {
                    let schedKind: String
                    var weekdays: [Int]? = nil
                    var atLocal: String? = nil
                    switch repeatRule {
                    case "daily":
                        schedKind = "daily"
                    case "weekdays":
                        schedKind = "weekly"
                        weekdays = [1, 2, 3, 4, 5]
                    case "weekly":
                        schedKind = "weekly"
                        weekdays = [ScheduleCalendarHelper.goWeekday(eventDate)]
                    default:
                        schedKind = "once"
                        let f = DateFormatter()
                        f.dateFormat = "yyyy-MM-dd HH:mm"
                        atLocal = f.string(from: eventDate)
                    }
                    let draft = ScheduleDraftPayload(
                        title: cleanTitle,
                        prompt: cleanNote.isEmpty ? cleanTitle : cleanNote,
                        kind: schedKind,
                        timezone: TimeZone.current.identifier,
                        at_local: atLocal,
                        hour: hour,
                        minute: minute,
                        weekdays: weekdays,
                        enabled: existing?.enabled ?? true
                    )
                    if let existing, existing.kind == .bot, let botID = existing.botID {
                        try await workspace.updateBotSchedule(botID: botID, scheduleID: existing.sourceID, draft: draft)
                    } else {
                        try await workspace.createBotSchedule(botID: selectedBotID, draft: draft)
                    }
                } else {
                    let ev = PersonalCalendarEvent(
                        id: existing?.sourceID ?? "",
                        title: cleanTitle,
                        date: ScheduleCalendarHelper.dayKey(eventDate),
                        start_hour: hour,
                        start_minute: minute,
                        duration_minutes: durationMinutes,
                        repeat_rule: repeatRule,
                        note: cleanNote.isEmpty ? nil : cleanNote,
                        completed: existing?.rawPersonalEvent?.completed
                    )
                    if let existing, existing.kind == .personal {
                        try await workspace.updatePersonalEvent(ev)
                    } else {
                        try await workspace.createPersonalEvent(ev)
                    }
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

    private func deleteExisting(_ occ: ScheduleOccurrence) {
        Haptics.tap()
        saving = true
        Task {
            do {
                if occ.kind == .bot, let botID = occ.botID {
                    try await workspace.deleteBotSchedule(botID: botID, scheduleID: occ.sourceID)
                } else {
                    try await workspace.deletePersonalEvent(occ.sourceID)
                }
                saving = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}
