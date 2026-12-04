import AppKit
import SwiftUI

// MARK: - Bot 模式右侧栏下半区：宿主机全局 AI 备忘录（对齐 Windows MemoPanel.tsx）
// 用户在右下角随时记录，所有 Bot 均可主动读取（list_memos / read_memo）；
// 每条备忘录由用户独立决定 AI 权限：只读（read）或可读写（readwrite）。

@MainActor
struct RightMemoPanel: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?

    @State private var searchText = ""
    /// nil = 列表视图；"__new__" = 尚未保存的新备忘录；其余为备忘录 ID
    @State private var openID: String? = nil
    @State private var editorInstanceID = UUID()
    @State private var error: String?

    private static let newSentinel = "__new__"

    private var workspace: MacHostWorkspaceStore? {
        server.map { model.workspace(for: $0) }
    }

    private var activeMemoRevision: Int {
        guard let ref = model.selection else { return 0 }
        return model.session(ref)?.memoRevision ?? 0
    }

    private var isOnline: Bool {
        server?.isOnline == true
    }

    private func filteredMemos(in ws: MacHostWorkspaceStore) -> [Memo] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return ws.memos }
        return ws.memos.filter {
            $0.title.lowercased().contains(q) || $0.content.lowercased().contains(q)
        }
    }

    private func openEditor(_ id: String?) {
        openID = id
        editorInstanceID = UUID()
    }

    var body: some View {
        let refreshKey = "\(server?.id.uuidString ?? "")|\(isOnline ? 1 : 0)|\(activeMemoRevision)"
        Group {
            if let server, let ws = workspace {
                if let currentID = openID {
                    let memo = currentID == Self.newSentinel ? nil : ws.memos.first(where: { $0.id == currentID })
                    MacMemoEditorPane(
                        workspace: ws,
                        memo: memo,
                        onSaved: { saved in
                            if openID == Self.newSentinel {
                                openID = saved.id
                            }
                        },
                        onDeleted: { _ in
                            openEditor(nil)
                        },
                        onBack: {
                            openEditor(nil)
                        }
                    )
                    .id(editorInstanceID)
                } else {
                    memoListView(server: server, workspace: ws)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "note.text")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("连接主机后使用 AI 备忘录")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.inspectorCanvas)
            }
        }
        .task(id: refreshKey) {
            if let ws = workspace, isOnline {
                await ws.refreshMemos()
            }
        }
        .onChange(of: server?.id) { _, _ in
            openEditor(nil)
            error = nil
        }
    }

    // MARK: 列表视图

    private func memoListView(server: ServerEntry, workspace ws: MacHostWorkspaceStore) -> some View {
        let items = filteredMemos(in: ws)
        return VStack(spacing: 0) {
            // 顶栏
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)

                Text("备忘录")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.fg)

                Text("\(ws.memos.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.fg4)

                if ws.loadingMemos {
                    ProgressView().controlSize(.mini)
                }

                Spacer(minLength: 4)

                Button {
                    Task { await ws.refreshMemos() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .disabled(!isOnline || ws.loadingMemos)
                .help("刷新备忘录")

                Button {
                    openEditor(Self.newSentinel)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .disabled(!isOnline)
                .help("新建备忘录")
            }
            .padding(.horizontal, 10)
            .frame(height: 36)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            // 搜索框
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg4)
                TextField("搜索备忘录…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
            .frame(height: 26)
            .background(Theme.s2.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if let error {
                HStack(spacing: 6) {
                    Text(error).font(.system(size: 11)).lineLimit(2)
                    Spacer()
                    Button { self.error = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9.5))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.dangerSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
            }

            // 列表主体
            ScrollView {
                LazyVStack(spacing: 3) {
                    if !isOnline {
                        Text("主机离线，无法读取备忘录")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                            .padding(.top, 32)
                    } else if items.isEmpty {
                        VStack(spacing: 8) {
                            Text(searchText.isEmpty ? "还没有备忘录" : "没有匹配的备忘录")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.fg3)
                            if searchText.isEmpty {
                                Text("记下的内容所有 Bot 都能主动读取")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.fg4)
                                Button("新建备忘录") {
                                    openEditor(Self.newSentinel)
                                }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    } else {
                        ForEach(items) { memo in
                            MacMemoRowView(
                                memo: memo,
                                onOpen: { openEditor(memo.id) },
                                onToggleAccess: { toggleAccess(memo, in: ws) }
                            )
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    private func toggleAccess(_ memo: Memo, in ws: MacHostWorkspaceStore) {
        let nextAccess: MemoAccess = memo.accessLevel == .readwrite ? .read : .readwrite
        var optimistic = memo
        optimistic.access = nextAccess.rawValue
        ws.upsertMemoLocal(optimistic)
        Task {
            do {
                _ = try await ws.updateMemo(
                    id: memo.id,
                    draft: MemoDraft(
                        title: memo.title,
                        content: memo.content,
                        access: nextAccess.rawValue,
                        pinned: memo.isPinned
                    )
                )
                error = nil
            } catch {
                ws.upsertMemoLocal(memo)
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - 单条备忘录列表行

@MainActor
private struct MacMemoRowView: View {
    let memo: Memo
    let onOpen: () -> Void
    let onToggleAccess: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if memo.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.fg3)
                }

                Text(memo.title.isEmpty ? "未命名备忘录" : memo.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    onToggleAccess()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: memo.accessLevel == .readwrite ? "pencil" : "lock")
                            .font(.system(size: 9, weight: .medium))
                        Text(memo.accessLevel.label)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(memo.accessLevel == .readwrite ? Theme.fg : Theme.fg3)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(
                        Capsule().fill(memo.accessLevel == .readwrite ? Theme.segmentActive : Theme.s2)
                    )
                    .overlay(
                        Capsule().strokeBorder(Theme.line, lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .help(memo.accessLevel == .readwrite ? "AI 可读写（点击改为只读）" : "AI 只读（点击改为可读写）")
            }

            HStack(spacing: 6) {
                let ts = Fmt.isoListTime(memo.updated_at ?? "")
                if !ts.isEmpty {
                    Text(ts)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                }

                Text(memo.previewText.isEmpty ? "无内容" : memo.previewText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if memo.isBotUpdated {
                    Text("AI")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Theme.ok)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Theme.ok.opacity(0.14), in: Capsule())
                        .help("最近由 \(memo.updated_by ?? "Bot") 修改")
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Theme.hover : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { onOpen() }
    }
}

// MARK: - 备忘录内联编辑器（防抖自动保存 + 实时 AI 同步 + 快捷键支持）

@MainActor
private struct MacMemoEditorPane: View {
    let workspace: MacHostWorkspaceStore
    let memo: Memo?
    let onSaved: (Memo) -> Void
    let onDeleted: (String) -> Void
    let onBack: () -> Void

    private enum SaveStatus { case idle, dirty, saving, saved, error }

    @State private var currentID: String?
    @State private var title: String
    @State private var content: String
    @State private var access: MemoAccess
    @State private var pinned: Bool
    @State private var saveStatus: SaveStatus = .idle
    @State private var error: String?
    @State private var isDirty = false
    @State private var debounceTask: Task<Void, Never>?
    @State private var savingInFlight = false
    @State private var pendingFlushAfterFlight = false
    @FocusState private var titleFocused: Bool

    init(
        workspace: MacHostWorkspaceStore,
        memo: Memo?,
        onSaved: @escaping (Memo) -> Void,
        onDeleted: @escaping (String) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.workspace = workspace
        self.memo = memo
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        self.onBack = onBack
        self._currentID = State(initialValue: memo?.id)
        self._title = State(initialValue: memo?.title ?? "")
        self._content = State(initialValue: memo?.content ?? "")
        self._access = State(initialValue: memo?.accessLevel ?? .read)
        self._pinned = State(initialValue: memo?.isPinned ?? false)
    }

    private var statusText: String {
        switch saveStatus {
        case .idle: return ""
        case .dirty: return "编辑中"
        case .saving: return "保存中…"
        case .saved: return "已保存"
        case .error: return "保存失败"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 顶部工具栏
            HStack(spacing: 6) {
                Button {
                    Task {
                        await flushNow()
                        onBack()
                    }
                } label: {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24))
                .keyboardShortcut(.escape, modifiers: [])
                .help("返回列表（Esc）")

                AppleSegmentedControl(
                    options: MemoAccess.allCases,
                    selection: Binding(
                        get: { access },
                        set: { next in
                            access = next
                            markDirty(immediate: true)
                        }
                    ),
                    compact: true,
                    icon: { $0 == .readwrite ? "pencil" : "lock" },
                    title: { $0.label }
                )
                .help("AI 对这条备忘录的权限")

                Spacer(minLength: 4)

                if !statusText.isEmpty {
                    Text(statusText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(saveStatus == .error ? Theme.danger : Theme.fg4)
                }

                Button {
                    pinned.toggle()
                    markDirty(immediate: true)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24, tint: pinned ? Theme.fg : Theme.fg3))
                .help(pinned ? "取消置顶" : "置顶（置顶内容会直接提供给 AI）")

                Button {
                    confirmDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(IconButtonStyle(size: 24, tint: Theme.fg3))
                .help("删除备忘录")

                // 隐藏 ⌘S 快捷键按钮
                Button("") {
                    Task { await flushNow() }
                }
                .keyboardShortcut("s", modifiers: [.command])
                .opacity(0)
                .frame(width: 0, height: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            if let error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.dangerSoft)
            }

            // 编辑区域
            VStack(alignment: .leading, spacing: 4) {
                TextField("标题（留空则取首行）", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .focused($titleFocused)
                    .onChange(of: title) { _, _ in
                        markDirty(immediate: false)
                    }

                HStack(spacing: 4) {
                    let ts = Fmt.isoListTime(memo?.updated_at ?? "")
                    let byText = (memo?.isBotUpdated == true) ? " · 最近由 \(memo?.updated_by ?? "AI") 修改" : ""
                    Text("\(ts.isEmpty ? "" : "\(ts) · ")\(content.count) 字 · \(access.fullLabel)\(byText)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $content)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg)
                        .scrollContentBackground(.hidden)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onChange(of: content) { _, _ in
                            markDirty(immediate: false)
                        }

                    if content.isEmpty {
                        Text("写点什么…所有 Bot 都能在需要时读取这里的内容")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg4)
                            .padding(.top, 1)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.top, 3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.inspectorCanvas)
        .onAppear {
            if memo == nil { titleFocused = true }
        }
        .onChange(of: memo?.updated_at) { _, _ in
            // AI（或其他客户端）修改了这条备忘录：仅在本地没有未保存改动时同步
            guard let memo, !isDirty, !savingInFlight else { return }
            if title != memo.title { title = memo.title }
            if content != memo.content { content = memo.content }
            if access != memo.accessLevel { access = memo.accessLevel }
            if pinned != memo.isPinned { pinned = memo.isPinned }
        }
        .onDisappear {
            debounceTask?.cancel()
            if isDirty {
                let snapID = currentID
                let snapDraft = MemoDraft(title: title, content: content, access: access.rawValue, pinned: pinned)
                let ws = workspace
                Task { @MainActor in
                    if snapID == nil && snapDraft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && snapDraft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return
                    }
                    if let snapID {
                        _ = try? await ws.updateMemo(id: snapID, draft: snapDraft)
                    } else {
                        _ = try? await ws.createMemo(snapDraft)
                    }
                }
            }
        }
    }

    private func markDirty(immediate: Bool) {
        isDirty = true
        saveStatus = .dirty
        debounceTask?.cancel()
        debounceTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 700_000_000)
                if Task.isCancelled { return }
            }
            await flushNow()
        }
    }

    private func flushNow() async {
        debounceTask?.cancel()
        debounceTask = nil
        if savingInFlight {
            pendingFlushAfterFlight = true
            return
        }
        guard isDirty else { return }

        let draft = MemoDraft(title: title, content: content, access: access.rawValue, pinned: pinned)
        if currentID == nil,
           draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isDirty = false
            saveStatus = .idle
            return
        }

        isDirty = false
        savingInFlight = true
        saveStatus = .saving
        do {
            let saved: Memo
            if let id = currentID {
                saved = try await workspace.updateMemo(id: id, draft: draft)
            } else {
                saved = try await workspace.createMemo(draft)
                currentID = saved.id
            }
            onSaved(saved)
            error = nil
            saveStatus = isDirty ? .dirty : .saved
        } catch {
            isDirty = true
            self.error = error.localizedDescription
            saveStatus = .error
        }
        savingInFlight = false

        if pendingFlushAfterFlight {
            pendingFlushAfterFlight = false
            if isDirty { await flushNow() }
        }
    }

    private func confirmDelete() {
        guard let id = currentID else {
            isDirty = false
            onBack()
            return
        }
        let alert = NSAlert()
        alert.messageText = "删除备忘录「\(title.isEmpty ? "未命名备忘录" : title)」？"
        alert.informativeText = "删除后无法恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        isDirty = false
        debounceTask?.cancel()
        Task {
            do {
                try await workspace.deleteMemo(id: id)
                onDeleted(id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
