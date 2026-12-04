import AppKit
import SwiftUI

// MARK: - Bot 模式右侧栏上半区：日程 / 定时 / 连接 / 资料（四 Tab 切换，对齐 Windows RightBotPanel.tsx）

@MainActor
struct RightBotInspectorPanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?

    @State private var scheduleCreateTrigger = 0
    @State private var knowledgeCreateTrigger = 0
    @State private var knowledgeRefreshNonce = UUID()
    @State private var knowledgeLoading = false

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private var activeScheduleRevision: Int {
        guard let ref = model.selection else { return 0 }
        return model.session(ref)?.scheduleRevision ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Rectangle().fill(Theme.line).frame(height: 0.5)

            Group {
                switch model.rightBotTab {
                case .schedule:
                    RightSchedulePanel(
                        server: server,
                        createTrigger: scheduleCreateTrigger
                    )
                case .automations:
                    RightBotAutomationsPane(
                        server: server,
                        activeBotID: model.selection?.bot,
                        refreshKey: activeScheduleRevision
                    )
                case .connectors:
                    RightBotConnectorsPane(server: server)
                case .knowledge:
                    RightBotKnowledgePane(
                        server: server,
                        refreshNonce: knowledgeRefreshNonce,
                        createTrigger: knowledgeCreateTrigger,
                        isLoading: $knowledgeLoading
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.inspectorCanvas)
        .task(id: server?.id) {
            if let ws = workspace {
                await ws.refreshWorkspace()
            }
        }
    }

    // MARK: 顶栏（对齐 40pt 高度与 Windows 4 标签分段胶囊）

    private var topHeader: some View {
        @Bindable var model = model
        return ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                AppleSegmentedControl(
                    options: RightBotTab.allCases,
                    selection: $model.rightBotTab,
                    compact: true,
                    title: { $0.rawValue }
                )

                Spacer(minLength: 4)

                if let server, let ws = workspace {
                    switch model.rightBotTab {
                    case .schedule:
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
                        .help("刷新个人日程")

                    case .automations, .connectors:
                        EmptyView()

                    case .knowledge:
                        Button {
                            knowledgeRefreshNonce = UUID()
                        } label: {
                            if knowledgeLoading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .help("刷新当前 Bot 资料库")

                        Button {
                            knowledgeCreateTrigger &+= 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline || model.selection == nil)
                        .help("新建资料库文档")
                    }
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: Theme.topBarHeight)
    }
}

// MARK: - Tab 2：Bot 自动化定时任务面板（6 种触发模式，与个人日程完全解耦，对齐 Windows RightBotAutomationsPane）

private enum MacAutomationScope: String, CaseIterable, Hashable {
    case bot = "当前 Bot"
    case all = "全部"
}

private enum MacScheduleTriggerKind: String, CaseIterable, Hashable {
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

private enum MacAutomationEditorTarget: Identifiable {
    case create
    case edit(AggregatedSchedule)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let s): return "\(s.bot_id):\(s.id)"
        }
    }
}

@MainActor
struct RightBotAutomationsPane: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    let activeBotID: String?
    let refreshKey: Int

    @State private var scope: MacAutomationScope = .bot
    @State private var runningID: String? = nil
    @State private var editing: MacAutomationEditorTarget? = nil
    @State private var actionError: String? = nil

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private func visibleSchedules(in ws: MacHostWorkspaceStore) -> [AggregatedSchedule] {
        if scope == .all || activeBotID == nil { return ws.botSchedules }
        return ws.botSchedules.filter { $0.bot_id == activeBotID }
    }

    var body: some View {
        let taskKey = "\(server?.id.uuidString ?? "")|\(server?.isOnline == true ? 1 : 0)|\(refreshKey)"
        Group {
            if let server, let ws = workspace {
                let items = visibleSchedules(in: ws)
                let enabledCount = items.filter(\.enabled).count

                VStack(spacing: 0) {
                    // 子工具栏
                    HStack(spacing: 6) {
                        AppleSegmentedControl(
                            options: MacAutomationScope.allCases,
                            selection: $scope,
                            compact: true,
                            title: { $0.rawValue }
                        )

                        Spacer(minLength: 4)

                        Text("\(enabledCount)/\(items.count) 启用")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.fg4)

                        Button {
                            Task { await ws.refreshSchedules() }
                        } label: {
                            if ws.loadingSchedules {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .help("刷新定时任务")

                        Button {
                            editing = .create
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline || ws.localBots.isEmpty)
                        .help("新建 Bot 定时任务")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)

                    Rectangle().fill(Theme.line).frame(height: 0.5)

                    if let err = actionError ?? ws.lastError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                    }

                    ScrollView {
                        LazyVStack(spacing: 7) {
                            if ws.loadingSchedules && ws.botSchedules.isEmpty {
                                ProgressView().controlSize(.small).padding(.top, 28)
                            } else if items.isEmpty {
                                VStack(spacing: 9) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 22, weight: .light))
                                        .foregroundStyle(Theme.fg4)
                                    Text("暂无 Bot 定时任务")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(Theme.fg3)
                                    Text("支持固定时刻、每日 / 每周 / 每月、每 N 分钟（可限时段）以及 5 段 Cron 表达式触发")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.fg4)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 14)
                                    Button {
                                        editing = .create
                                    } label: {
                                        Label("新建定时任务", systemImage: "plus")
                                    }
                                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                                    .disabled(!server.isOnline || ws.localBots.isEmpty)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                            } else {
                                ForEach(items, id: \.id) { item in
                                    BotAutomationTaskCard(
                                        item: item,
                                        showBotBadge: scope == .all,
                                        isRunning: runningID == item.id,
                                        onTap: { editing = .edit(item) },
                                        onRunNow: {
                                            runningID = item.id
                                            Task {
                                                do {
                                                    try await ws.runBotScheduleNow(botID: item.bot_id, scheduleID: item.id)
                                                    actionError = nil
                                                } catch {
                                                    actionError = error.localizedDescription
                                                }
                                                runningID = nil
                                            }
                                        },
                                        onToggle: { on in
                                            Task {
                                                do {
                                                    try await ws.toggleBotSchedule(botID: item.bot_id, scheduleID: item.id, enabled: on)
                                                    actionError = nil
                                                } catch {
                                                    actionError = error.localizedDescription
                                                }
                                            }
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                    }
                }
                .sheet(item: $editing) { target in
                    MacBotTaskEditorSheet(
                        workspace: ws,
                        defaultBotID: activeBotID ?? ws.localBots.first?.id ?? "main",
                        editing: target
                    )
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后管理 Bot 定时任务")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
        .task(id: taskKey) {
            if let ws = workspace, server?.isOnline == true {
                await ws.refreshSchedules()
            }
        }
    }
}

@MainActor
private struct BotAutomationTaskCard: View {
    let item: AggregatedSchedule
    let showBotBadge: Bool
    let isRunning: Bool
    let onTap: () -> Void
    let onRunNow: () -> Void
    let onToggle: (Bool) -> Void

    @State private var hovering = false

    private var nextShort: String {
        guard let next = item.next_run_local, next.count >= 16 else { return item.next_run_local ?? "" }
        let start = next.index(next.startIndex, offsetBy: 5)
        let end = next.index(next.startIndex, offsetBy: 16)
        return String(next[start..<end])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if showBotBadge {
                    Text(item.bot_name)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg3)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Theme.s2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                }

                Button(action: onRunNow) {
                    if isRunning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9.5))
                    }
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .disabled(isRunning)
                .help("立即执行一次")

                MonochromeSwitch(isOn: Binding(get: { item.enabled }, set: { onToggle($0) }))
            }

            HStack(spacing: 5) {
                Text(Fmt.formatScheduleRule(item))
                    .font(item.kind == "cron" ? .system(size: 11, design: .monospaced) : .system(size: 11))
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Theme.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .lineLimit(1)

                if let st = Fmt.formatScheduleStatusZh(item.last_status) {
                    let (fg, bg): (Color, Color) = {
                        switch st.tone {
                        case .ok: return (Theme.ok, Theme.ok.opacity(0.14))
                        case .warn: return (Theme.warn, Theme.warnSoft)
                        case .danger: return (Theme.danger, Theme.dangerSoft)
                        case .neutral: return (Theme.fg3, Theme.s2)
                        }
                    }()
                    Text(st.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(fg)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(bg, in: Capsule())
                }
            }

            HStack(spacing: 8) {
                Text(item.prompt ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg4)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if item.enabled && !nextShort.isEmpty {
                    Text("下次 \(nextShort)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                } else if !item.enabled {
                    Text("已暂停")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg4)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hovering ? Theme.hover : Theme.s2.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 0.5)
        )
        .opacity(item.enabled ? 1 : 0.58)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onTap() }
    }
}

// MARK: - 6 模式 Bot 定时任务新建 / 编辑弹窗（对齐 Windows BotTaskEditorModal）

@MainActor
private struct MacBotTaskEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workspace: MacHostWorkspaceStore
    let defaultBotID: String
    let editing: MacAutomationEditorTarget

    private enum IntervalUnit: String, CaseIterable, Hashable {
        case min = "分钟"
        case hour = "小时"
    }

    private enum OverlapPolicy: String, CaseIterable, Hashable {
        case skip = "skip"
        case queue = "queue"
        var label: String { self == .queue ? "排队执行" : "跳过本轮" }
    }

    private static let weekdayButtons: [(value: Int, label: String)] = [
        (1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (0, "日")
    ]

    private static let cronPresets: [(label: String, expr: String)] = [
        ("工作日白天每 5 分钟", "*/5 9-18 * * 1-5"),
        ("每 2 小时整点", "0 */2 * * *"),
        ("工作日 9 点与 18 点", "0 9,18 * * 1-5"),
        ("每月 1 日和 15 日 10 点", "0 10 1,15 * *"),
    ]

    @State private var title: String
    @State private var botID: String
    @State private var kind: MacScheduleTriggerKind
    @State private var onceDate: Date
    @State private var triggerTime: Date
    @State private var weekdays: Set<Int>
    @State private var monthDays: Set<Int>
    @State private var intervalValue: Int
    @State private var intervalUnit: IntervalUnit
    @State private var useWindow: Bool
    @State private var windowStartTime: Date
    @State private var windowEndTime: Date
    @State private var cronExpr: String
    @State private var prompt: String
    @State private var overlap: OverlapPolicy
    @State private var saving = false
    @State private var error: String?

    init(workspace: MacHostWorkspaceStore, defaultBotID: String, editing: MacAutomationEditorTarget) {
        self.workspace = workspace
        self.defaultBotID = defaultBotID
        self.editing = editing

        let item: AggregatedSchedule?
        if case .edit(let s) = editing { item = s } else { item = nil }

        let initialKind = MacScheduleTriggerKind(rawValue: (item?.kind ?? "daily").lowercased()) ?? .daily
        let cal = MacCalendarHelper.calendar

        let baseDay: Date = {
            if let at = item?.at_local, at.count >= 10, let d = MacCalendarHelper.date(from: String(at.prefix(10))) {
                return d
            }
            return Date()
        }()

        let (hh, mm): (Int, Int) = {
            if initialKind == .once, let at = item?.at_local, at.count >= 16 {
                let parts = at.dropFirst(11).prefix(5).split(separator: ":")
                if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) {
                    return (h, m)
                }
            }
            return (item?.hour ?? 9, item?.minute ?? 0)
        }()

        let tDate = cal.date(bySettingHour: hh, minute: mm, second: 0, of: baseDay) ?? baseDay

        func parseHHMM(_ raw: String?, fallbackH: Int, fallbackM: Int) -> Date {
            let parts = (raw ?? "").split(separator: ":").compactMap { Int($0) }
            let h = parts.count == 2 ? parts[0] : fallbackH
            let m = parts.count == 2 ? parts[1] : fallbackM
            return cal.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
        }

        let rawMins = item?.interval_minutes ?? 15
        let isHourUnit = rawMins >= 60 && rawMins % 60 == 0

        _title = State(initialValue: item?.title ?? "")
        _botID = State(initialValue: item?.bot_id ?? defaultBotID)
        _kind = State(initialValue: initialKind)
        _onceDate = State(initialValue: baseDay)
        _triggerTime = State(initialValue: tDate)
        _weekdays = State(initialValue: {
            if let wd = item?.weekdays, !wd.isEmpty { return Set(wd) }
            return initialKind == .weekly ? Set([1, 2, 3, 4, 5]) : []
        }())
        _monthDays = State(initialValue: {
            if let md = item?.month_days, !md.isEmpty { return Set(md) }
            return Set([1])
        }())
        _intervalValue = State(initialValue: isHourUnit ? rawMins / 60 : rawMins)
        _intervalUnit = State(initialValue: isHourUnit ? .hour : .min)
        _useWindow = State(initialValue: !(item?.window_start ?? "").isEmpty && !(item?.window_end ?? "").isEmpty)
        _windowStartTime = State(initialValue: parseHHMM(item?.window_start, fallbackH: 9, fallbackM: 0))
        _windowEndTime = State(initialValue: parseHHMM(item?.window_end, fallbackH: 18, fallbackM: 0))
        _cronExpr = State(initialValue: item?.cron_expr ?? "*/5 9-18 * * 1-5")
        _prompt = State(initialValue: item?.prompt ?? "")
        _overlap = State(initialValue: item?.overlap == "queue" ? .queue : .skip)
    }

    private var isEdit: Bool {
        if case .edit = editing { return true }
        return false
    }

    private func formatHHMM(_ date: Date) -> String {
        let comps = MacCalendarHelper.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 9, comps.minute ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isEdit ? "编辑 Bot 定时任务" : "新建 Bot 定时任务")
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

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 任务名称 + 执行 Bot
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("任务名称").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                            TextField("例如：服务器巡检、每日新闻早报", text: $title)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("执行 Bot").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                            Picker("", selection: $botID) {
                                ForEach(workspace.localBots) { b in
                                    Text(b.name).tag(b.id)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 140)
                            .disabled(isEdit)
                        }
                    }

                    // 6 模式触发方式选择器
                    VStack(alignment: .leading, spacing: 5) {
                        Text("触发方式（到点自动唤醒 Bot，无持续时长）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg3)

                        Picker("", selection: $kind) {
                            ForEach(MacScheduleTriggerKind.allCases, id: \.self) { k in
                                Text(k.label).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: kind) { _, next in
                            if next == .weekly && weekdays.isEmpty {
                                weekdays = Set([1, 2, 3, 4, 5])
                            }
                        }
                    }

                    // 各触发模式专属配置卡片
                    VStack(alignment: .leading, spacing: 10) {
                        switch kind {
                        case .once:
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("触发日期").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                    DatePicker("", selection: $onceDate, displayedComponents: .date).labelsHidden()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("触发时刻").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                    DatePicker("", selection: $triggerTime, displayedComponents: .hourAndMinute).labelsHidden()
                                }
                            }

                        case .daily:
                            VStack(alignment: .leading, spacing: 4) {
                                Text("每天触发时刻").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                DatePicker("", selection: $triggerTime, displayedComponents: .hourAndMinute).labelsHidden()
                            }

                        case .weekly:
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("选择星期").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                    Spacer()
                                    Button("工作日") { weekdays = Set([1, 2, 3, 4, 5]) }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                    Button("周末") { weekdays = Set([0, 6]) }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                }
                                weekdayGrid
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("触发时刻").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                DatePicker("", selection: $triggerTime, displayedComponents: .hourAndMinute).labelsHidden()
                            }

                        case .monthly:
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("每月日期（可多选）").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                    Spacer()
                                    Button("月初 1 号") { monthDays = Set([1]) }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                    Button("1 / 15 号") { monthDays = Set([1, 15]) }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                }
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
                                    ForEach(1...31, id: \.self) { day in
                                        let on = monthDays.contains(day)
                                        Button("\(day)") {
                                            if on { monthDays.remove(day) } else { monthDays.insert(day) }
                                        }
                                        .buttonStyle(PillButtonStyle(kind: on ? .primary : .quiet, compact: true))
                                    }
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("触发时刻").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                DatePicker("", selection: $triggerTime, displayedComponents: .hourAndMinute).labelsHidden()
                            }

                        case .interval:
                            VStack(alignment: .leading, spacing: 8) {
                                Text("触发间隔").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                HStack(spacing: 8) {
                                    Text("每隔").font(.system(size: 12.5)).foregroundStyle(Theme.fg3)
                                    TextField("", value: $intervalValue, format: .number)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 64)
                                    Picker("", selection: $intervalUnit) {
                                        ForEach(IntervalUnit.allCases, id: \.self) { u in Text(u.rawValue).tag(u) }
                                    }
                                    .labelsHidden()
                                    .frame(width: 78)
                                    Text("触发一次").font(.system(size: 12.5)).foregroundStyle(Theme.fg3)
                                }

                                HStack(spacing: 5) {
                                    ForEach([(5, IntervalUnit.min, "5 分钟"), (15, .min, "15 分钟"), (30, .min, "30 分钟"), (1, .hour, "1 小时"), (2, .hour, "2 小时")], id: \.2) { p in
                                        Button(p.2) {
                                            intervalValue = p.0
                                            intervalUnit = p.1
                                        }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                    }
                                }
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("限定生效时间段（例如 09:00–18:00）")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.fg2)
                                    Spacer()
                                    MonochromeSwitch(isOn: $useWindow)
                                }
                                if useWindow {
                                    HStack(spacing: 8) {
                                        DatePicker("", selection: $windowStartTime, displayedComponents: .hourAndMinute).labelsHidden()
                                        Text("至").foregroundStyle(Theme.fg3)
                                        DatePicker("", selection: $windowEndTime, displayedComponents: .hourAndMinute).labelsHidden()
                                    }
                                }
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("限定星期（留空表示每天）").font(.system(size: 11.5)).foregroundStyle(Theme.fg3)
                                    Spacer()
                                    Button("每天") { weekdays = [] }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                    Button("工作日") { weekdays = Set([1, 2, 3, 4, 5]) }
                                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                }
                                weekdayGrid
                            }

                        case .cron:
                            VStack(alignment: .leading, spacing: 6) {
                                Text("5 段 Cron 表达式（分 时 日 月 周）")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.fg3)
                                TextField("*/5 9-18 * * 1-5", text: $cronExpr)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .monospaced))
                                Text("格式：分(0-59) 时(0-23) 日(1-31) 月(1-12) 周(0-6，0/7=周日)，支持 * / - ,")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.fg4)

                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], alignment: .leading, spacing: 6) {
                                    ForEach(Self.cronPresets, id: \.expr) { p in
                                        Button(p.label) { cronExpr = p.expr }
                                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                                            .help(p.expr)
                                    }
                                }
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.s2.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))

                    // 执行指令
                    VStack(alignment: .leading, spacing: 4) {
                        Text("执行指令 (Prompt)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.fg3)
                        TextField("到点后让 Bot 自动执行什么任务…", text: $prompt, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(3...5)
                    }

                    // 重叠策略
                    HStack {
                        Text("上一轮未完成时").font(.system(size: 12)).foregroundStyle(Theme.fg3)
                        Spacer()
                        AppleSegmentedControl(
                            options: OverlapPolicy.allCases,
                            selection: $overlap,
                            compact: true,
                            title: { $0.label }
                        )
                    }
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 8) {
                if case .edit(let item) = editing {
                    Button("删除", role: .destructive) {
                        Task {
                            saving = true
                            do {
                                try await workspace.deleteBotSchedule(botID: item.bot_id, scheduleID: item.id)
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                                saving = false
                            }
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: .danger, compact: true))
                    .disabled(saving)

                    Button {
                        Task {
                            saving = true
                            do {
                                try await workspace.runBotScheduleNow(botID: item.bot_id, scheduleID: item.id)
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                                saving = false
                            }
                        }
                    } label: {
                        Label("立即运行", systemImage: "play.fill")
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    .disabled(saving)
                }

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle(kind: .quiet, compact: true))

                Button(saving ? "保存中…" : "保存任务") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 500, height: 540)
    }

    private var weekdayGrid: some View {
        HStack(spacing: 5) {
            ForEach(Self.weekdayButtons, id: \.value) { w in
                let on = weekdays.contains(w.value)
                Button("周\(w.label)") {
                    if on { weekdays.remove(w.value) } else { weekdays.insert(w.value) }
                }
                .buttonStyle(PillButtonStyle(kind: on ? .primary : .secondary, compact: true))
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let cal = MacCalendarHelper.calendar
        let comps = cal.dateComponents([.hour, .minute], from: triggerTime)
        let hh = comps.hour ?? 9
        let mm = comps.minute ?? 0

        let existingEnabled: Bool
        let existingTZ: String
        if case .edit(let item) = editing {
            existingEnabled = item.enabled
            existingTZ = item.timezone ?? TimeZone.current.identifier
        } else {
            existingEnabled = true
            existingTZ = TimeZone.current.identifier
        }

        var payload = ScheduleDraftPayload(
            title: cleanTitle,
            prompt: cleanPrompt.isEmpty ? cleanTitle : cleanPrompt,
            kind: kind.rawValue,
            timezone: existingTZ,
            overlap: overlap.rawValue,
            enabled: existingEnabled
        )

        switch kind {
        case .once:
            payload.at_local = "\(MacCalendarHelper.dayKey(onceDate)) \(String(format: "%02d:%02d", hh, mm))"
        case .daily:
            payload.hour = hh
            payload.minute = mm
        case .weekly:
            if weekdays.isEmpty {
                error = "请至少选择一个星期"
                return
            }
            payload.hour = hh
            payload.minute = mm
            payload.weekdays = weekdays.sorted()
        case .monthly:
            if monthDays.isEmpty {
                error = "请至少选择一个日期（1–31）"
                return
            }
            payload.hour = hh
            payload.minute = mm
            payload.month_days = monthDays.sorted()
        case .interval:
            let mins = intervalUnit == .hour ? intervalValue * 60 : intervalValue
            if mins < 1 || mins > 1440 {
                error = "间隔需在 1 分钟到 24 小时之间"
                return
            }
            payload.interval_minutes = mins
            if useWindow {
                payload.window_start = formatHHMM(windowStartTime)
                payload.window_end = formatHHMM(windowEndTime)
            }
            if !weekdays.isEmpty && weekdays.count < 7 {
                payload.weekdays = weekdays.sorted()
            }
        case .cron:
            let expr = cronExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            if expr.isEmpty {
                error = "请输入 5 段 Cron 表达式"
                return
            }
            payload.cron_expr = expr
        }

        saving = true
        error = nil
        Task {
            do {
                if case .edit(let item) = editing {
                    try await workspace.updateBotSchedule(botID: item.bot_id, scheduleID: item.id, draft: payload)
                } else {
                    try await workspace.createBotSchedule(botID: botID, draft: payload)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

// MARK: - Bot 模式连接器面板（UI 框架与占位列表，待后续接入后端能力）

private enum MacConnectorCategory: String, CaseIterable, Hashable {
    case all = "全部"
    case messaging = "通讯"
    case productivity = "效率"
    case developer = "工具"
}

private struct MacConnectorPlaceholder: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let symbol: String
    let category: MacConnectorCategory
}

@MainActor
struct RightBotConnectorsPane: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?

    @State private var searchText = ""
    @State private var category: MacConnectorCategory = .all

    private static let catalog: [MacConnectorPlaceholder] = [
        MacConnectorPlaceholder(
            id: "imap-mail",
            name: "邮箱（IMAP / SMTP）",
            subtitle: "监听收件箱重要邮件、自动摘要与草拟回复",
            symbol: "envelope",
            category: .messaging
        ),
        MacConnectorPlaceholder(
            id: "im-channels",
            name: "消息渠道（Telegram / 飞书 / Slack）",
            subtitle: "通过常用聊天工具远程触达 Bot 与接收推送",
            symbol: "paperplane",
            category: .messaging
        ),
        MacConnectorPlaceholder(
            id: "calendar-sync",
            name: "外部日历（CalDAV / Google）",
            subtitle: "双向同步外部日程与会议提醒",
            symbol: "calendar.badge.clock",
            category: .productivity
        ),
        MacConnectorPlaceholder(
            id: "notion-docs",
            name: "知识库（Notion / Obsidian）",
            subtitle: "检索与整理笔记、文档与项目知识库",
            symbol: "book.closed",
            category: .productivity
        ),
        MacConnectorPlaceholder(
            id: "github-repo",
            name: "GitHub / Git 平台",
            subtitle: "订阅 Issue、PR 状态与代码评审通知",
            symbol: "chevron.left.forwardslash.chevron.right",
            category: .developer
        ),
        MacConnectorPlaceholder(
            id: "mcp-server",
            name: "自定义 MCP 服务",
            subtitle: "按 Bot 挂载外部 MCP 工具与数据源",
            symbol: "puzzlepiece.extension",
            category: .developer
        ),
        MacConnectorPlaceholder(
            id: "webhook-trigger",
            name: "Webhook 触发器",
            subtitle: "接收外部事件回调或向第三方服务发送请求",
            symbol: "bolt.horizontal",
            category: .developer
        ),
    ]

    private struct ActiveBotContext {
        let profile: BotProfile
        let deviceName: String
        let isLocal: Bool
    }

    private func activeBot(in server: ServerEntry) -> ActiveBotContext? {
        guard let ref = model.selection, ref.server == server.id else { return nil }
        for g in server.devices where g.id == ref.device {
            if let b = g.bots.first(where: { $0.id == ref.bot }) {
                return ActiveBotContext(
                    profile: b,
                    deviceName: g.id == "local" ? server.name : g.name,
                    isLocal: g.id == "local"
                )
            }
        }
        if let sess = model.session(ref) {
            return ActiveBotContext(
                profile: sess.profile,
                deviceName: sess.deviceName,
                isLocal: sess.isLocalDevice
            )
        }
        return nil
    }

    private var filteredConnectors: [MacConnectorPlaceholder] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.catalog.filter { item in
            let matchCat = category == .all || item.category == category
            guard matchCat else { return false }
            guard !q.isEmpty else { return true }
            return item.name.lowercased().contains(q)
                || item.subtitle.lowercased().contains(q)
                || item.category.rawValue.lowercased().contains(q)
        }
    }

    var body: some View {
        Group {
            if let server {
                let bot = activeBot(in: server)
                VStack(spacing: 0) {
                    contextHeader(server: server, bot: bot)
                    Rectangle().fill(Theme.line).frame(height: 0.5)
                    connectorsList
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "powerplug")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后管理 Bot 连接器")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    private func contextHeader(server: ServerEntry, bot: ActiveBotContext?) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                if let bot {
                    BotAvatar(client: server.client, profile: bot.profile, size: 20)
                    Text(bot.profile.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if !bot.isLocal {
                        Text(bot.deviceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                    }
                } else {
                    Image(systemName: "powerplug")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg3)
                    Text("Bot 连接器")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("0 已连接")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.s2, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg4)
                TextField("搜索连接器…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.fg4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Theme.s2.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(MacConnectorCategory.allCases, id: \.self) { cat in
                        AppleFilterChip(
                            title: cat.rawValue,
                            active: category == cat
                        ) {
                            withAnimation(.snappy(duration: 0.16)) {
                                category = cat
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var connectorsList: some View {
        let items = filteredConnectors
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if items.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .light))
                            .foregroundStyle(Theme.fg4)
                        Text("没有匹配的连接器")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    HStack {
                        Text("可用连接器")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.fg3)
                        Spacer()
                        Text("\(items.count)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                    }
                    .padding(.horizontal, 4)

                    ForEach(items) { item in
                        ConnectorPlaceholderCard(item: item)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.dashed")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg4)
                        Text("更多外部服务与自定义连接器接入即将开放")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.fg4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.s2.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 0.6, dash: [4, 3]))
                    )
                    .padding(.top, 2)
                }
            }
            .padding(10)
        }
    }
}

@MainActor
private struct ConnectorPlaceholderCard: View {
    let item: MacConnectorPlaceholder
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: item.symbol)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.fg2)
                .frame(width: 28, height: 28)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg4)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Text("即将支持")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Theme.fg4)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 2.5)
                .background(Theme.s2, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovering ? Theme.hover : Theme.s2.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.line, lineWidth: 0.5)
        )
        .onHover { hovering = $0 }
    }
}
