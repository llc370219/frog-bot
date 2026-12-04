import Foundation

/// 文字格式化：时长、相对时间、把工具调用翻译为可读描述。
enum Fmt {
    static func dur(_ ms: Double) -> String {
        let s = max(0, Int((ms / 1000).rounded()))
        if s < 60 { return "\(s) 秒" }
        let m = s / 60
        if m < 60 { return "\(m) 分 \(s % 60) 秒" }
        return "\(m / 60) 小时 \(m % 60) 分"
    }

    static func clock(_ ms: Double) -> String {
        let s = max(0, Int(ms / 1000))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    static func ago(_ ms: Double) -> String {
        ms < 60_000 ? "\(max(1, Int((ms / 1000).rounded()))) 秒前" : "\(Int((ms / 60_000).rounded())) 分钟前"
    }

    static func size(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1 << 20 { return "\(n / 1024) KB" }
        return String(format: "%.1f MB", Double(n) / Double(1 << 20))
    }

    static func base(_ p: String) -> String {
        p.split(separator: "/").last.map(String.init) ?? p
    }

    private static let timeOnly: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let dayTime: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "M月d日 HH:mm"; return f
    }()
    private static let monthDay: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "M月d日"; return f
    }()
    private static let yearMonthDay: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy/M/d"; return f
    }()
    private static let weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]

    static func localTime(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        return Calendar.current.isDateInToday(d) ? timeOnly.string(from: d) : dayTime.string(from: d)
    }

    /// 聊天时间分割线文案（微信/即时聊天风格）：今天 05:31、昨天 18:20、一周内 星期三 14:05、更早 11月14日 09:30。
    static func chatDividerTime(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let cal = Calendar.current
        let hhmm = timeOnly.string(from: d)
        if cal.isDateInToday(d) {
            return hhmm
        }
        if cal.isDateInYesterday(d) {
            return "昨天 \(hhmm)"
        }
        let now = Date()
        if let daysAgo = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day,
           daysAgo > 1 && daysAgo < 7 {
            let wd = cal.component(.weekday, from: d)
            if wd >= 1 && wd <= 7 { return "\(weekdays[wd - 1]) \(hhmm)" }
        }
        if cal.component(.year, from: d) == cal.component(.year, from: now) {
            return dayTime.string(from: d)
        }
        return "\(yearMonthDay.string(from: d)) \(hhmm)"
    }

    /// 首页列表时间（Grok 风格）：今天显示 08:17，昨天显示“昨天”，一周内显示“星期三”，本年显示“11月14日”。
    static func chatListTime(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let cal = Calendar.current
        if cal.isDateInToday(d) {
            return timeOnly.string(from: d)
        }
        if cal.isDateInYesterday(d) {
            return "昨天"
        }
        let now = Date()
        if let daysAgo = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: now)).day,
           daysAgo > 1 && daysAgo < 7 {
            let wd = cal.component(.weekday, from: d)
            if wd >= 1 && wd <= 7 { return weekdays[wd - 1] }
        }
        if cal.component(.year, from: d) == cal.component(.year, from: now) {
            return monthDay.string(from: d)
        }
        return yearMonthDay.string(from: d)
    }

    static func isoListTime(_ iso: String) -> String {
        let ms = Stamp.ms(iso)
        return ms > 0 ? chatListTime(ms) : ""
    }

    /// 把一次工具调用翻译成人话，例如“读取 README.md”“运行测试”
    static func describe(_ tool: String, _ args: JSON) -> (verb: String, target: String) {
        switch tool {
        case "list_memos": return ("查阅备忘录", args["query"].string ?? "")
        case "read_memo": return ("读取备忘录", args["id"].string ?? "")
        case "update_memo": return ("更新备忘录", args["title"].string ?? args["id"].string ?? "")
        case "create_memo": return ("新建备忘录", args["title"].string ?? "")
        case "list_calendar_events", "create_calendar_event", "update_calendar_event", "delete_calendar_event":
            return ("管理个人日程", args["title"].string ?? "")
        case "list_schedules", "get_schedule", "create_schedule", "update_schedule", "pause_schedule", "resume_schedule", "delete_schedule", "run_schedule_now":
            return ("管理定时任务", args["title"].string ?? "")
        case "run_agent_cli": return ("运行", args["cli"].string ?? "外部 Agent")
        case "read_file": return ("读取", base(args["path"].str))
        case "write_file": return ("写入", base(args["path"].str))
        case "edit_file": return ("修改", base(args["path"].str))
        case "list_dir":
            let p = args["path"].str
            return ("查看目录", p.isEmpty || p == "." ? "工作区" : p)
        case "grep": return ("搜索", "「\(args["pattern"].str)」")
        case "shell":
            let c = args["command"].str.trimmingCharacters(in: .whitespacesAndNewlines)
            let kinds: [(String, String)] = [
                (#"\b(go test|npm (run )?test|pytest|cargo test|jest|vitest)\b"#, "运行测试"),
                (#"\b(go build|npm run build|make|cargo build|tsc)\b"#, "构建项目"),
                (#"\b(go run|node|python3?|\./)\S*"#, "运行程序"),
                (#"\b(npm|pnpm|yarn|pip3?|go get|apt(-get)?) (i|install|add)\b"#, "安装依赖"),
                (#"^git\b"#, "Git 操作"),
                (#"\b(curl|wget)\b"#, "访问网络"),
                (#"^(ls|tree|find)\b"#, "查看文件"),
                (#"^(cat|head|tail|less|wc)\b"#, "查看内容"),
                (#"^(rm|mv|cp|mkdir)\b"#, "整理文件"),
            ]
            let verb = kinds.first(where: { c.range(of: $0.0, options: .regularExpression) != nil })?.1 ?? "执行命令"
            return (verb, c.count > 60 ? String(c.prefix(57)) + "…" : c)
        default:
            return (tool, "")
        }
    }

    static func stepText(_ s: Step) -> String {
        let d = describe(s.tool, s.args)
        return d.verb + (!d.target.isEmpty && s.tool != "shell" ? " " + d.target : "")
    }

    static func nowDoing(_ t: BotTask) -> String {
        if t.awaiting > 0 { return "等你确认一个操作" }
        if t.pausing { return "正在暂停（做完这一步就停）" }
        if let cur = t.steps.last(where: { !$0.done }) { return "正在" + stepText(cur) }
        if !t.text.isEmpty { return "正在整理结果" }
        if !t.thinking.isEmpty { return "正在思考下一步" }
        return t.steps.isEmpty ? "正在看要做什么" : "正在想下一步"
    }

    /// 聊天层的工具标签：“查看了 xx” → “正在查看 xx…”
    static func liveToolLabel(_ label: String) -> String {
        for p in ["查看了", "读取了", "搜索了", "请求", "派出了", "写入了", "停止了", "暂停了", "恢复了", "排上了"] where label.hasPrefix(p) {
            let verb = p.replacingOccurrences(of: "了", with: "")
            let rest = String(label.dropFirst(p.count))
            return "正在\(verb)\(rest)…"
        }
        return label + "…"
    }

    // MARK: - 6 模式定时任务规则格式化（对齐 Windows / macOS）

    static func describeWeekdaysZh(_ days: [Int]?) -> String {
        guard let days, !days.isEmpty else { return "" }
        let set = Set(days)
        if set == Set([1, 2, 3, 4, 5]) { return "工作日" }
        if set == Set([0, 6]) { return "周末" }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let ordered = [1, 2, 3, 4, 5, 6, 0].filter { set.contains($0) }
        return "每" + ordered.map { "周" + names[$0] }.joined(separator: "、")
    }

    static func formatScheduleRule(
        kind: String?,
        summary: String?,
        atLocal: String?,
        hour: Int?,
        minute: Int?,
        weekdays: [Int]?,
        monthDays: [Int]?,
        intervalMinutes: Int?,
        windowStart: String?,
        windowEnd: String?,
        cronExpr: String?
    ) -> String {
        if let s = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        let hhmm = String(format: "%02d:%02d", hour ?? 9, minute ?? 0)
        switch (kind ?? "").lowercased() {
        case "once":
            let at = (atLocal ?? "").prefix(16)
            return "单次 \(at.isEmpty ? hhmm : String(at))"
        case "daily":
            return "每天 \(hhmm)"
        case "weekly":
            let wd = describeWeekdaysZh(weekdays)
            return "\(wd.isEmpty ? "每周" : wd) \(hhmm)"
        case "monthly":
            let ds = (monthDays ?? []).sorted().map(String.init).joined(separator: "、")
            return "每月 \(ds.isEmpty ? "1" : ds) 日 \(hhmm)"
        case "interval":
            let mins = max(1, intervalMinutes ?? 15)
            let freq = (mins >= 60 && mins % 60 == 0) ? "每 \(mins / 60) 小时" : "每 \(mins) 分钟"
            var parts: [String] = []
            let wd = describeWeekdaysZh(weekdays)
            if !wd.isEmpty { parts.append(wd) }
            if let ws = windowStart, !ws.isEmpty, let we = windowEnd, !we.isEmpty {
                parts.append("\(ws)–\(we)")
            }
            parts.append(freq)
            return parts.joined(separator: " ")
        case "cron":
            let expr = (cronExpr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return "Cron · \(expr.isEmpty ? "* * * * *" : expr)"
        default:
            let k = kind ?? ""
            return k.isEmpty ? "定时任务" : k
        }
    }

    static func formatScheduleRule(_ s: Schedule) -> String {
        formatScheduleRule(
            kind: s.kind,
            summary: s.summary,
            atLocal: s.at_local,
            hour: s.hour,
            minute: s.minute,
            weekdays: s.weekdays,
            monthDays: s.month_days,
            intervalMinutes: s.interval_minutes,
            windowStart: s.window_start,
            windowEnd: s.window_end,
            cronExpr: s.cron_expr
        )
    }

    static func formatScheduleRule(_ s: AggregatedSchedule) -> String {
        formatScheduleRule(
            kind: s.kind,
            summary: s.summary,
            atLocal: s.at_local,
            hour: s.hour,
            minute: s.minute,
            weekdays: s.weekdays,
            monthDays: s.month_days,
            intervalMinutes: s.interval_minutes,
            windowStart: s.window_start,
            windowEnd: s.window_end,
            cronExpr: s.cron_expr
        )
    }

    enum ScheduleStatusTone { case neutral, ok, warn, danger }

    static func formatScheduleStatusZh(_ status: String?) -> (text: String, tone: ScheduleStatusTone)? {
        switch (status ?? "").lowercased() {
        case "completed", "ok", "succeeded": return ("已完成", .ok)
        case "dispatched", "claimed": return ("执行中", .ok)
        case "failed": return ("失败", .danger)
        case "needs_verify": return ("待核实", .warn)
        case "skipped_overlap": return ("重叠跳过", .neutral)
        case "skipped_misfire": return ("过点跳过", .neutral)
        case "expired": return ("已过期", .neutral)
        default: return nil
        }
    }
}
