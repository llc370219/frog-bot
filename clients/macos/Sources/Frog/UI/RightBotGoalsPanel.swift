import AppKit
import SwiftUI

// MARK: - Bot 模式右侧栏下半区：目标与规划（独立常驻编辑面板，直连 FOCUS.md 接口）

@MainActor
struct RightBotGoalsPanel: View {
    @Environment(AppModel.self) private var model

    @State private var loadedRef: BotRef?
    @State private var focusText = ""
    @State private var focusOriginal = ""
    @State private var maxChars = 600
    @State private var loading = false
    @State private var saving = false
    @State private var savedNotice = false
    @State private var error: String?

    private var activeSession: BotSession? {
        guard let ref = model.selection else { return nil }
        return model.session(ref)
    }

    private var trimmedDraft: String {
        focusText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedOriginal: String {
        focusOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var focusCount: Int { trimmedDraft.count }
    private var isDirty: Bool { trimmedDraft != trimmedOriginal }

    var body: some View {
        let session = activeSession
        let taskKey = "\(session?.ref.key ?? "")|\(session?.server.isOnline == true ? "1" : "0")"
        VStack(spacing: 0) {
            header(session: session)
            Rectangle().fill(Theme.line).frame(height: 0.5)

            if let session {
                editorBody(session: session)
            } else {
                emptyState
            }
        }
        .background(Theme.inspectorCanvas)
        .task(id: taskKey) {
            await handleSelectionChange(session)
        }
        .onChange(of: session?.busy) { wasBusy, isBusy in
            // Bot 完成一轮回复后（可能调用了 focus_manage），在用户没有未保存草稿时自动刷新
            if wasBusy == true && isBusy == false, let session, !isDirty, !saving {
                Task { await loadFocus(for: session, silent: true) }
            }
        }
        .onChange(of: focusText) { _, _ in
            if savedNotice && isDirty {
                savedNotice = false
            }
        }
    }

    // MARK: 顶栏

    private func header(session: BotSession?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checklist")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.fg2)

            Text("目标与规划")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.fg)

            if let session {
                Text(session.profile.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Theme.s2, in: Capsule())
            }

            Spacer(minLength: 4)

            if let session {
                Text("\(focusCount)/\(maxChars)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(focusCount > maxChars ? Theme.danger : Theme.fg4)

                Button {
                    Task { await loadFocus(for: session, silent: false) }
                } label: {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .disabled(loading || saving)
                .help("刷新目标与规划")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    // MARK: 编辑主体

    private func editorBody(session: BotSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                    Text(error)
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button { self.error = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9.5))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $focusText)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if focusText.isEmpty && !loading {
                    Text("记录这个 Bot 的长期目标、阶段规划与优先级…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .allowsHitTesting(false)
                }
            }
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(focusCount > maxChars ? Theme.danger.opacity(0.6) : Theme.line, lineWidth: 0.6)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                if savedNotice {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                        Text("已保存")
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.ok)
                } else if isDirty {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.warnDot).frame(width: 5, height: 5)
                        Text("有未保存修改")
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.fg3)
                } else {
                    Text("Bot 会维护这里的目标与规划清单，你随时可改")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                if !focusOriginal.isEmpty {
                    Button("清空") {
                        saveFocusNow(session: session, clear: true)
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    .disabled(saving || loading)
                }

                Button(saving ? "保存中…" : "保存") {
                    saveFocusNow(session: session, clear: false)
                }
                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                .disabled(saving || loading || !isDirty || focusCount > maxChars)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.fg4)
            Text("选择左侧 Bot 查看与编辑目标与规划")
                .font(.system(size: 12))
                .foregroundStyle(Theme.fg4)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 数据读写

    private func handleSelectionChange(_ session: BotSession?) async {
        guard let session else {
            loadedRef = nil
            focusText = ""
            focusOriginal = ""
            maxChars = 600
            error = nil
            savedNotice = false
            return
        }
        if loadedRef != session.ref {
            loadedRef = session.ref
            focusText = ""
            focusOriginal = ""
            maxChars = 600
            error = nil
            savedNotice = false
        }
        guard session.server.isOnline else { return }
        await loadFocus(for: session, silent: false)
    }

    private func loadFocus(for session: BotSession, silent: Bool) async {
        let targetRef = session.ref
        if !silent {
            loading = true
            error = nil
        }
        defer {
            if !silent { loading = false }
        }
        do {
            let mv = try await session.loadMemory()
            guard loadedRef == targetRef else { return }
            let fc = mv.focus?.content ?? ""
            if let limit = mv.focus?.usage?.max_chars, limit > 0 {
                maxChars = limit
            }
            if !silent || !isDirty {
                focusText = fc
                focusOriginal = fc
            }
        } catch {
            if !silent && loadedRef == targetRef {
                self.error = error.localizedDescription
            }
        }
    }

    private func saveFocusNow(session: BotSession, clear: Bool) {
        let targetRef = session.ref
        saving = true
        error = nil
        savedNotice = false
        let next = clear ? "" : trimmedDraft
        Task {
            do {
                let res = try await session.saveFocus(next, action: clear ? "clear" : "set")
                guard loadedRef == targetRef else {
                    saving = false
                    return
                }
                focusText = res.content
                focusOriginal = res.content
                if res.usage.max_chars > 0 {
                    maxChars = res.usage.max_chars
                }
                savedNotice = true
            } catch {
                if loadedRef == targetRef {
                    self.error = error.localizedDescription
                }
            }
            saving = false
        }
    }
}
