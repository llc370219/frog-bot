import AppKit
import SwiftUI

// MARK: - 日程枚举与模型（与 iOS ScheduleTabView 保持完全一致的数据语义）

enum MacScheduleKind: String, CaseIterable, Hashable {
    case bot = "Bot 自动化"
    case personal = "个人日程"
}

enum MacScheduleSourceFilter: String, CaseIterable, Hashable {
    case all = "全部"
    case bot = "Bot"
    case personal = "个人"
}

struct MacScheduleOccurrence: Identifiable, Hashable {
    let id: String
    let sourceID: String
    let kind: MacScheduleKind
    let dateKey: String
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
        if durationMinutes < 60 { return "\(durationMinutes)m" }
        let h = durationMinutes / 60
        let m = durationMinutes % 60
        return m == 0 ? "\(h)h" : "\(h)h\(m)m"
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

    static func dayKey(_ date: Date) -> String { dayKeyFormatter.string(from: date) }
    static func date(from key: String) -> Date? { dayKeyFormatter.date(from: key) }
    static func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func addDays(_ date: Date, _ days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: startOfDay(date)) ?? date
    }

    static func weekStart(containing date: Date) -> Date {
        let d = startOfDay(date)
        let weekday = calendar.component(.weekday, from: d)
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
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let w = calendar.component(.weekday, from: date)
        return names[(w - 1) % 7]
    }

    static func fullWeekday(_ date: Date) -> String {
        "周" + shortWeekday(date)
    }

    static func daySectionLabel(_ date: Date) -> String {
        let today = startOfDay(Date())
        let target = startOfDay(date)
        let diff = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        let m = calendar.component(.month, from: target)
        let d = calendar.component(.day, from: target)
        if diff == 0 { return "今天 · \(m)月\(d)日" }
        if diff == 1 { return "明天 · \(m)月\(d)日" }
        if diff == -1 { return "昨天 · \(m)月\(d)日" }
        return "\(fullWeekday(target)) · \(m)月\(d)日"
    }

    /// 0=Sun..6=Sat（与 Go 后端一致）
    static func goWeekday(_ date: Date) -> Int {
        calendar.component(.weekday, from: date) - 1
    }

    static func matchesBotSchedule(_ s: AggregatedSchedule, on date: Date) -> Bool {
        let targetKey = dayKey(date)
        switch s.kind {
        case "daily":
            return true
        case "weekly":
            return (s.weekdays ?? []).contains(goWeekday(date))
        case "once":
            if let at = s.at_local, at.count >= 10 { return String(at.prefix(10)) == targetKey }
            if let next = s.next_run_local, next.count >= 10 { return String(next.prefix(10)) == targetKey }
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
        case "daily": return true
        case "weekdays": return (1...5).contains(goWeekday(date))
        case "weekly": return goWeekday(date) == goWeekday(origin)
        default: return false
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
        default: return "不重复"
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

// MARK: - Bot 模式右侧栏上半区：日程信息面板

@MainActor
struct RightSchedulePanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    var showHeader: Bool = true
    var createTrigger: Int = 0

    @State private var sourceFilter: MacScheduleSourceFilter = .all
    @State private var selectedDate = Date()
    @State private var editingOccurrence: MacScheduleOccurrence? = nil
    @State private var creatingForDate: Date? = nil
    @State private var actionError: String?

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private var weekDays: [Date] {
        let mon = MacCalendarHelper.weekStart(containing: selectedDate)
        return (0..<7).map { MacCalendarHelper.addDays(mon, $0) }
    }

    private func occurrences(on date: Date, in ws: MacHostWorkspaceStore) -> [MacScheduleOccurrence] {
        let key = MacCalendarHelper.dayKey(date)
        var out: [MacScheduleOccurrence] = []

        if sourceFilter == .all || sourceFilter == .bot {
            for s in ws.botSchedules where MacCalendarHelper.matchesBotSchedule(s, on: date) {
                var h = s.hour ?? 9
                var m = s.minute ?? 0
                if s.kind == "once", let at = s.at_local, at.count >= 16 {
                    let parts = at.dropFirst(11).prefix(5).split(separator: ":")
                    if parts.count == 2, let hh = Int(parts[0]), let mm = Int(parts[1]) {
                        h = hh; m = mm
                    }
                }
                out.append(MacScheduleOccurrence(
                    id: "bot:\(s.bot_id):\(s.id)@\(key)",
                    sourceID: s.id,
                    kind: .bot,
                    dateKey: key,
                    title: s.title,
                    startHour: h,
                    startMinute: m,
                    durationMinutes: 30,
                    repeatLabel: MacCalendarHelper.repeatLabel(for: s),
                    enabled: s.enabled,
                    botID: s.bot_id,
                    botName: s.bot_name,
                    botAvatarSlot: s.bot_avatar_slot,
                    noteOrPrompt: s.prompt ?? "",
                    rawBotSchedule: s,
                    rawPersonalEvent: nil
                ))
            }
        }

        if sourceFilter == .all || sourceFilter == .personal {
            for ev in ws.personalEvents where MacCalendarHelper.matchesPersonalEvent(ev, on: date) {
                out.append(MacScheduleOccurrence(
                    id: "per:\(ev.id)@\(key)",
                    sourceID: ev.id,
                    kind: .personal,
                    dateKey: key,
                    title: ev.title,
                    startHour: ev.start_hour,
                    startMinute: ev.start_minute,
                    durationMinutes: max(15, ev.duration_minutes),
                    repeatLabel: MacCalendarHelper.repeatLabel(for: ev.repeat_rule),
                    enabled: true,
                    botID: nil,
                    botName: nil,
                    botAvatarSlot: nil,
                    noteOrPrompt: ev.note ?? "",
                    rawBotSchedule: nil,
                    rawPersonalEvent: ev
                ))
            }
        }

        return out.sorted {
            if $0.startMinutesOfDay != $1.startMinutesOfDay { return $0.startMinutesOfDay < $1.startMinutesOfDay }
            return $0.title < $1.title
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showHeader {
                topHeader
                Rectangle().fill(Theme.line).frame(height: 0.5)
            }

            if let server, let ws = workspace {
                VStack(spacing: 0) {
                    filterAndWeekControls
                    weekStrip(workspace: ws)
                    Rectangle().fill(Theme.line).frame(height: 0.5)

                    if let err = actionError ?? ws.lastError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    agendaList(server: server, workspace: ws)
                }
                .task(id: server.id) {
                    await ws.refreshSchedules()
                }
                .onChange(of: createTrigger) { _, newVal in
                    if newVal > 0 {
                        creatingForDate = selectedDate
                    }
                }
                .sheet(item: $editingOccurrence) { occ in
                    MacScheduleEditorSheet(workspace: ws, existing: occ)
                }
                .sheet(isPresented: Binding(
                    get: { creatingForDate != nil },
                    set: { if !$0 { creatingForDate = nil } }
                )) {
                    MacScheduleEditorSheet(workspace: ws, existing: nil, defaultDate: creatingForDate ?? selectedDate)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后显示日程安排")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    // MARK: 顶栏（对齐 46pt 高度）

    private var topHeader: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg2)

                Text("日程")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg)

                Text("· \(MacCalendarHelper.monthTitle(selectedDate))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg3)

                Spacer(minLength: 4)

                if let ws = workspace {
                    Button {
                        Task { await ws.refreshSchedules() }
                    } label: {
                        if ws.loadingSchedules {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .help("刷新日程")

                    Button {
                        creatingForDate = selectedDate
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(IconButtonStyle(size: 24))
                    .disabled(server?.isOnline != true)
                    .help("新建日程或 Bot 自动化")
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: Theme.topBarHeight)
    }

    // MARK: 来源筛选 + 周切换（苹果美学液态分段胶囊）

    private var filterAndWeekControls: some View {
        let isTodaySelected = MacCalendarHelper.dayKey(selectedDate) == MacCalendarHelper.dayKey(Date())
        return HStack(spacing: 6) {
            AppleSegmentedControl(
                options: MacScheduleSourceFilter.allCases,
                selection: $sourceFilter,
                compact: true,
                title: { $0.rawValue }
            )

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        selectedDate = MacCalendarHelper.addDays(selectedDate, -7)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("上一周")

                Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

                Button {
                    withAnimation(.snappy(duration: 0.18)) { selectedDate = Date() }
                } label: {
                    Text("今天")
                        .font(.system(size: 10.5, weight: isTodaySelected ? .semibold : .medium))
                        .foregroundStyle(isTodaySelected ? Theme.fg : Theme.fg3)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                }
                .buttonStyle(.plain)
                .help("回到今天")

                Rectangle().fill(Theme.line).frame(width: 0.5, height: 11)

                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        selectedDate = MacCalendarHelper.addDays(selectedDate, 7)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("下一周")
            }
            .background(Theme.segmentTrack, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: 7 日周条

    private func weekStrip(workspace: MacHostWorkspaceStore) -> some View {
        let todayKey = MacCalendarHelper.dayKey(Date())
        let selectedKey = MacCalendarHelper.dayKey(selectedDate)

        return HStack(spacing: 2) {
            ForEach(weekDays, id: \.self) { day in
                let dKey = MacCalendarHelper.dayKey(day)
                let isSelected = dKey == selectedKey
                let isToday = dKey == todayKey
                let dayNum = MacCalendarHelper.calendar.component(.day, from: day)
                let hasEvents = !occurrences(on: day, in: workspace).isEmpty

                Button {
                    withAnimation(.snappy(duration: 0.16)) { selectedDate = day }
                } label: {
                    VStack(spacing: 4) {
                        Text(MacCalendarHelper.shortWeekday(day))
                            .font(.system(size: 10.5, weight: isToday || isSelected ? .semibold : .regular))
                            .foregroundStyle(isToday || isSelected ? Theme.fg : Theme.fg4)

                        Text("\(dayNum)")
                            .font(.system(size: 12.5, weight: isToday || isSelected ? .semibold : .medium).monospacedDigit())
                            .foregroundStyle(isToday ? .white : isSelected ? Theme.onAccent : Theme.fg2)
                            .frame(width: 24, height: 24)
                            .background {
                                if isToday {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.notionRed)
                                } else if isSelected {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent)
                                }
                            }

                        Circle()
                            .fill(hasEvents ? Theme.fg3 : Color.clear)
                            .frame(width: 3.5, height: 3.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 7)
    }

    // MARK: 议程列表

    private func agendaList(server: ServerEntry, workspace: MacHostWorkspaceStore) -> some View {
        let selStart = MacCalendarHelper.startOfDay(selectedDate)
        let daysToShow = (0..<7).map { MacCalendarHelper.addDays(selStart, $0) }
        let todayKey = MacCalendarHelper.dayKey(Date())

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(daysToShow, id: \.self) { day in
                    let dayEvents = occurrences(on: day, in: workspace)
                    let isSelectedDay = MacCalendarHelper.dayKey(day) == MacCalendarHelper.dayKey(selectedDate)
                    let isToday = MacCalendarHelper.dayKey(day) == todayKey

                    if !dayEvents.isEmpty || isSelectedDay {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(MacCalendarHelper.daySectionLabel(day))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(isToday ? Theme.fg : Theme.fg3)
                                Spacer()
                                if isSelectedDay {
                                    Button {
                                        creatingForDate = day
                                    } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(Theme.fg4)
                                    }
                                    .buttonStyle(.plain)
                                    .help("为这一天新建日程")
                                }
                            }
                            .padding(.horizontal, 12)

                            if dayEvents.isEmpty {
                                Text("暂无日程安排")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.fg4)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                            } else {
                                VStack(spacing: 4) {
                                    ForEach(dayEvents) { occ in
                                        agendaRow(occ, server: server, workspace: workspace)
                                    }
                                }
                                .padding(.horizontal, 8)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
        }
    }

    private func agendaRow(_ occ: MacScheduleOccurrence, server: ServerEntry, workspace: MacHostWorkspaceStore) -> some View {
        ScheduleAgendaItemRow(
            occ: occ,
            server: server,
            onTap: { editingOccurrence = occ },
            onToggleBot: { val in
                guard let botID = occ.botID else { return }
                Task {
                    do { try await workspace.toggleBotSchedule(botID: botID, scheduleID: occ.sourceID, enabled: val) }
                    catch { actionError = error.localizedDescription }
                }
            }
        )
    }
}

@MainActor
private struct ScheduleAgendaItemRow: View {
    let occ: MacScheduleOccurrence
    let server: ServerEntry
    let onTap: () -> Void
    let onToggleBot: (Bool) -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(occ.kind == .personal ? Theme.personalBlue : Theme.accent)
                    .opacity(occ.enabled ? 1 : 0.3)
                    .frame(width: 3, height: 32)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        Text(occ.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(occ.enabled ? Theme.fg : Theme.fg3)
                            .lineLimit(1)

                        if occ.kind == .bot, let botName = occ.botName {
                            HStack(spacing: 3) {
                                BotAvatar(
                                    client: server.client,
                                    profile: BotProfile(id: occ.botID ?? "", name: botName, instructions: nil, avatarSlot: occ.botAvatarSlot),
                                    size: 13
                                )
                                Text(botName)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Theme.fg3)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                        }
                    }

                    HStack(spacing: 5) {
                        Text("\(occ.timeRangeText) · \(occ.durationText)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.fg3)

                        if occ.repeatLabel != "不重复" {
                            Text("· \(occ.repeatLabel)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.fg4)
                        }
                    }
                }

                Spacer(minLength: 4)

                if occ.kind == .bot {
                    MonochromeSwitch(
                        isOn: Binding(get: { occ.enabled }, set: onToggleBot)
                    )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? Theme.hover : Theme.s2.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - macOS 原生日程新建 / 编辑弹窗

@MainActor
struct MacScheduleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: MacHostWorkspaceStore
    let existing: MacScheduleOccurrence?

    @State private var title: String
    @State private var kind: MacScheduleKind
    @State private var eventDate: Date
    @State private var durationMinutes: Int
    @State private var repeatRule: String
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

    init(workspace: MacHostWorkspaceStore, existing: MacScheduleOccurrence? = nil, defaultDate: Date = Date()) {
        self.workspace = workspace
        self.existing = existing

        let initialKind: MacScheduleKind = existing?.kind ?? .bot
        let initialDate: Date = {
            let base = existing.flatMap { MacCalendarHelper.date(from: $0.dateKey) } ?? defaultDate
            let h = existing?.startHour ?? 9
            let m = existing?.startMinute ?? 0
            return MacCalendarHelper.calendar.date(bySettingHour: h, minute: m, second: 0, of: base) ?? base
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
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "新建日程" : "编辑日程")
                .font(.system(size: 15, weight: .semibold))

            if existing == nil {
                Picker("", selection: $kind) {
                    ForEach(MacScheduleKind.allCases, id: \.self) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Form {
                TextField(kind == .bot ? "任务名称" : "日程标题", text: $title)

                if kind == .bot && !workspace.localBots.isEmpty {
                    Picker("执行 Bot", selection: $selectedBotID) {
                        ForEach(workspace.localBots) { bot in
                            Text(bot.name).tag(bot.id)
                        }
                    }
                    .disabled(existing != nil)
                }

                DatePicker("时间", selection: $eventDate, displayedComponents: [.date, .hourAndMinute])

                if kind == .personal {
                    Picker("时长", selection: $durationMinutes) {
                        ForEach(durationChoices, id: \.self) { d in
                            Text(d < 60 ? "\(d) 分钟" : "\(d / 60) 小时" + (d % 60 == 0 ? "" : " \(d % 60) 分")).tag(d)
                        }
                    }
                }

                Picker("重复", selection: $repeatRule) {
                    ForEach(repeatChoices, id: \.0) { item in
                        Text(item.1).tag(item.0)
                    }
                }

                TextField(kind == .bot ? "执行指令" : "备注", text: $note, axis: .vertical)
                    .lineLimit(2...4)
            }
            .formStyle(.columns)

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(Theme.danger)
            }

            HStack(spacing: 8) {
                if let existing {
                    Button("删除", role: .destructive) { deleteExisting(existing) }
                        .buttonStyle(PillButtonStyle(kind: .danger, compact: true))
                        .disabled(saving)

                    if existing.kind == .bot, let botID = existing.botID {
                        Button("立即运行") {
                            Task {
                                do {
                                    try await workspace.runBotScheduleNow(botID: botID, scheduleID: existing.sourceID)
                                    dismiss()
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        .disabled(saving)
                    }
                }

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))

                Button(saving ? "保存中…" : "保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { error = "请填写标题"; return }
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let comps = MacCalendarHelper.calendar.dateComponents([.hour, .minute], from: eventDate)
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
                    case "daily": schedKind = "daily"
                    case "weekdays": schedKind = "weekly"; weekdays = [1, 2, 3, 4, 5]
                    case "weekly": schedKind = "weekly"; weekdays = [MacCalendarHelper.goWeekday(eventDate)]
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
                        date: MacCalendarHelper.dayKey(eventDate),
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
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }

    private func deleteExisting(_ occ: MacScheduleOccurrence) {
        saving = true
        Task {
            do {
                if occ.kind == .bot, let botID = occ.botID {
                    try await workspace.deleteBotSchedule(botID: botID, scheduleID: occ.sourceID)
                } else {
                    try await workspace.deletePersonalEvent(occ.sourceID)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }
}
