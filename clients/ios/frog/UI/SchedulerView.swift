import SwiftUI

/// 自动调度器：当前 Bot 的 6 模式定时任务（支持新建、编辑、暂停/恢复、立即运行、删除）。
struct SchedulerView: View {
    let session: BotSession

    @State private var plans: [Schedule]?
    @State private var loadError: String?
    @State private var feedback: (text: String, error: Bool)?
    @State private var busy = false
    @State private var deleting: Schedule?
    @State private var showingAdd = false
    @State private var editingPlan: Schedule?

    var body: some View {
        List {
            if let loadError {
                Section {
                    Text(loadError).foregroundStyle(Theme.danger)
                    Button("重试") { Task { await load() } }
                }
            }
            if let feedback {
                Section { Text(feedback.text).foregroundStyle(feedback.error ? Theme.danger : Theme.statusOnline) }
            }
            if let plans {
                Section {
                    if plans.isEmpty {
                        ContentUnavailableView("还没有定时任务", systemImage: "calendar.badge.clock")
                    }
                    ForEach(plans) { p in
                        PlanRow(plan: p, busy: busy, onEdit: { editingPlan = p }) { act(p, $0) }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { deleting = p } label: { Label("删除", systemImage: "trash") }
                                Button { act(p, "run") } label: { Label("立即执行", systemImage: "bolt.fill") }
                                    .tint(Theme.accent)
                            }
                    }
                } footer: {
                    Text("支持单次、每天、每周、每月、间隔窗口和 Cron 六种触发模式。点击任务可编辑，左滑可立即执行或删除。")
                }
            } else if loadError == nil {
                HStack { ProgressView(); Text("正在读取…").foregroundStyle(Theme.fg3) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("自动调度器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task(id: "\(session.ref.key)-\(session.scheduleRevision)") { await load() }
        .sheet(isPresented: $showingAdd) {
            BotAutomationEditorSheet(backend: .session(session), existing: nil) {
                Task { await load() }
            }
        }
        .sheet(item: $editingPlan) { plan in
            BotAutomationEditorSheet(
                backend: .session(session),
                existing: BotAutomationEditable(from: plan, botID: session.ref.bot)
            ) {
                Task { await load() }
            }
        }
        .confirmationDialog("删除定时任务「\(deleting?.title ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let p = deleting { act(p, "delete") }
                deleting = nil
            }
        }
    }

    private func load() async {
        do {
            plans = try await session.schedules()
            loadError = nil
        } catch {
            loadError = "读不到定时计划：\(error.localizedDescription)"
        }
    }

    private func act(_ p: Schedule, _ action: String) {
        let done = ["pause": "已暂停", "resume": "已恢复", "run": "已提交到任务队列", "delete": "已删除"][action] ?? "完成"
        busy = true
        feedback = nil
        Haptics.tap()
        Task {
            do {
                try await session.schedule(p.id, action)
                feedback = ("「\(p.title)」\(done)", false)
            } catch {
                feedback = ("操作失败：\(error.localizedDescription)", true)
            }
            await load()
            busy = false
        }
    }
}

private struct PlanRow: View {
    let plan: Schedule
    let busy: Bool
    let onEdit: () -> Void
    let act: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                onEdit()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(plan.enabled ? Theme.fg : Theme.fg3)

                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            MonochromeSwitch(
                isOn: Binding(
                    get: { plan.enabled },
                    set: { on in act(on ? "resume" : "pause") }
                )
            )
            .disabled(busy)
        }
    }

    private var detail: String {
        var parts: [String] = [Fmt.formatScheduleRule(plan)]
        if (plan.overlap ?? "skip") == "queue" {
            parts.append("排队")
        }
        if !plan.enabled {
            parts.append("已暂停")
        } else if let next = plan.next_run_local, !next.isEmpty {
            parts.append("下次：\(next)")
        }
        if let st = Fmt.formatScheduleStatusZh(plan.last_status) {
            parts.append("上次：\(st.text)")
        }
        return parts.joined(separator: " · ")
    }
}
