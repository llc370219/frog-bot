import SwiftUI

// MARK: - 备忘录筛选条件

enum MemoListFilter: String, CaseIterable, Hashable {
    case all = "全部备忘录"
    case pinned = "仅看置顶"
    case readwrite = "AI 可读写"
    case readOnly = "AI 只读"
}

// MARK: - 首页「备忘录」Tab（替代原独立项目分组 Tab；宿主机全局笔记，所有 Bot 可主动读取）

struct MemosTabFeed: View {
    let server: ServerEntry
    let workspace: HostWorkspaceStore
    let searchText: String
    let filter: MemoListFilter
    let memoRevision: Int
    @Binding var path: [Nav]
    var onCreateMemo: () -> Void

    @State private var actionError: String?
    @State private var deletingMemo: Memo? = nil

    private var filteredMemos: [Memo] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return workspace.memos.filter { m in
            switch filter {
            case .all: break
            case .pinned:
                if !m.isPinned { return false }
            case .readwrite:
                if m.accessLevel != .readwrite { return false }
            case .readOnly:
                if m.accessLevel != .read { return false }
            }
            guard !q.isEmpty else { return true }
            return m.title.lowercased().contains(q) || m.content.lowercased().contains(q)
        }
    }

    private var pinnedMemos: [Memo] {
        filteredMemos.filter(\.isPinned)
    }

    private var regularMemos: [Memo] {
        filteredMemos.filter { !$0.isPinned }
    }

    var body: some View {
        let refreshKey = "\(server.id.uuidString)|\(server.isOnline ? 1 : 0)|\(memoRevision)"
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let err = actionError {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                }

                let list = filteredMemos
                if workspace.loadingMemos && workspace.memos.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }.padding(.top, 80)
                } else if list.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: searchText.isEmpty ? "note.text" : "magnifyingglass")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Theme.fg4)
                        Text(workspace.memos.isEmpty ? "还没有备忘录" : "没有匹配的备忘录")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                        if workspace.memos.isEmpty {
                            Text("记下的内容所有 Bot 都能主动读取，并可按条设置 AI 只读或可读写")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.fg4)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                            Button("新建备忘录") {
                                Haptics.tap()
                                onCreateMemo()
                            }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 92)
                } else if filter == .all && searchText.isEmpty && !pinnedMemos.isEmpty {
                    sectionTitle("置顶")
                    rowDivider
                    ForEach(pinnedMemos) { m in
                        memoRow(m)
                        rowDivider
                    }
                    if !regularMemos.isEmpty {
                        sectionTitle("备忘录")
                            .padding(.top, 14)
                        rowDivider
                        ForEach(regularMemos) { m in
                            memoRow(m)
                            rowDivider
                        }
                    }
                } else {
                    rowDivider
                    ForEach(list) { m in
                        memoRow(m)
                        rowDivider
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await workspace.refreshMemos()
        }
        .task(id: refreshKey) {
            if server.isOnline {
                await workspace.refreshMemos()
            }
        }
        .confirmationDialog(
            "删除备忘录「\(deletingMemo?.title.isEmpty == false ? deletingMemo!.title : "未命名备忘录")」？",
            isPresented: Binding(get: { deletingMemo != nil }, set: { if !$0 { deletingMemo = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let m = deletingMemo { deleteMemo(m) }
                deletingMemo = nil
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.fg3)
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 0.5)
            .padding(.horizontal, 18)
    }

    private func memoRow(_ memo: Memo) -> some View {
        let isRW = memo.accessLevel == .readwrite
        let timeStr = Fmt.isoListTime(memo.updated_at ?? "")

        return Button {
            Haptics.tap()
            path.append(.memoEditor(server: server.id, memoID: memo.id))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    if memo.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.fg3)
                    }

                    Text(memo.title.isEmpty ? "未命名备忘录" : memo.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    Button {
                        Haptics.tap()
                        toggleAccess(memo)
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: isRW ? "pencil" : "lock")
                                .font(.system(size: 10, weight: .semibold))
                            Text(memo.accessLevel.label)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(isRW ? Theme.onAccent : Theme.fg3)
                        .padding(.horizontal, 8)
                        .frame(height: 23)
                        .background(isRW ? Theme.accent : Theme.s2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: isRW ? 0 : 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isRW ? "AI 可读写，点击改为只读" : "AI 只读，点击改为可读写")
                }

                HStack(spacing: 8) {
                    if !timeStr.isEmpty {
                        Text(timeStr)
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                    }

                    Text(memo.previewText.isEmpty ? "无内容" : memo.previewText)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if memo.isBotUpdated {
                        Text("AI")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Theme.ok)
                            .padding(.horizontal, 6.5)
                            .frame(height: 19)
                            .background(Theme.ok.opacity(0.14), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            Button {
                Haptics.tap()
                togglePin(memo)
            } label: {
                Label(memo.isPinned ? "取消置顶" : "置顶备忘录", systemImage: memo.isPinned ? "pin.slash" : "pin")
            }

            Button {
                Haptics.tap()
                toggleAccess(memo)
            } label: {
                Label(
                    isRW ? "设为 AI 只读" : "设为 AI 可读写",
                    systemImage: isRW ? "lock" : "pencil"
                )
            }

            Divider()

            Button(role: .destructive) {
                deletingMemo = memo
            } label: {
                Label("删除备忘录", systemImage: "trash")
            }
        }
    }

    private func toggleAccess(_ memo: Memo) {
        let next: MemoAccess = memo.accessLevel == .readwrite ? .read : .readwrite
        var optimistic = memo
        optimistic.access = next.rawValue
        workspace.upsertMemoLocal(optimistic)
        Task {
            do {
                _ = try await workspace.updateMemo(
                    id: memo.id,
                    draft: MemoDraft(
                        title: memo.title,
                        content: memo.content,
                        access: next.rawValue,
                        pinned: memo.isPinned
                    )
                )
                actionError = nil
            } catch {
                workspace.upsertMemoLocal(memo)
                actionError = error.localizedDescription
            }
        }
    }

    private func togglePin(_ memo: Memo) {
        let nextPinned = !memo.isPinned
        var optimistic = memo
        optimistic.pinned = nextPinned
        workspace.upsertMemoLocal(optimistic)
        Task {
            do {
                _ = try await workspace.updateMemo(
                    id: memo.id,
                    draft: MemoDraft(
                        title: memo.title,
                        content: memo.content,
                        access: memo.accessLevel.rawValue,
                        pinned: nextPinned
                    )
                )
                actionError = nil
            } catch {
                workspace.upsertMemoLocal(memo)
                actionError = error.localizedDescription
            }
        }
    }

    private func deleteMemo(_ memo: Memo) {
        Task {
            do {
                try await workspace.deleteMemo(id: memo.id)
                actionError = nil
            } catch {
                actionError = error.localizedDescription
            }
        }
    }
}

// MARK: - 备忘录全屏编辑器（自动防抖保存 + 逐条 AI 读写控制 + 实时 AI 修改同步）

struct MemoEditorView: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry
    let initialMemoID: String?
    @Binding var path: [Nav]

    private enum SaveStatus { case idle, dirty, saving, saved, error }

    @State private var currentID: String?
    @State private var title: String = ""
    @State private var content: String = ""
    @State private var access: MemoAccess = .read
    @State private var pinned: Bool = false
    @State private var loaded = false
    @State private var isDirty = false
    @State private var saveStatus: SaveStatus = .idle
    @State private var error: String?
    @State private var debounceTask: Task<Void, Never>?
    @State private var savingInFlight = false
    @State private var pendingFlushAfterFlight = false
    @State private var confirmDelete = false
    @FocusState private var titleFocused: Bool

    private var workspace: HostWorkspaceStore { model.workspace(for: server) }

    private var liveMemo: Memo? {
        guard let id = currentID else { return nil }
        return workspace.memos.first(where: { $0.id == id })
    }

    private var serverMemoRevision: Int {
        model.sessions(of: server).reduce(0) { $0 + $1.memoRevision }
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
        ZStack {
            Theme.homeCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if let error {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                        .background(Theme.dangerSoft)
                }

                VStack(alignment: .leading, spacing: 6) {
                    TextField("标题（留空则取首行）", text: $title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(Theme.fg)
                        .focused($titleFocused)
                        .onChange(of: title) { _, _ in
                            if loaded { markDirty(immediate: false) }
                        }

                    HStack(spacing: 6) {
                        let ts = Fmt.isoListTime(liveMemo?.updated_at ?? "")
                        let byText = (liveMemo?.isBotUpdated == true) ? " · 由 \(liveMemo?.updated_by ?? "AI") 修改" : ""
                        Text("\(ts.isEmpty ? "" : "\(ts) · ")\(content.count) 字 · \(access.fullLabel)\(byText)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !statusText.isEmpty {
                            Text(statusText)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(saveStatus == .error ? Theme.danger : Theme.fg3)
                        }
                    }

                    Divider()
                        .overlay(Theme.line)
                        .padding(.vertical, 4)

                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $content)
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.fg)
                            .scrollContentBackground(.hidden)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onChange(of: content) { _, _ in
                                if loaded { markDirty(immediate: false) }
                            }

                        if content.isEmpty {
                            Text("写点什么…所有 Bot 都能在需要时读取这里的内容")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.fg4)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePop()
        .onAppear {
            if !loaded {
                currentID = initialMemoID
                if let id = initialMemoID, let m = workspace.memos.first(where: { $0.id == id }) {
                    title = m.title
                    content = m.content
                    access = m.accessLevel
                    pinned = m.isPinned
                } else {
                    titleFocused = true
                }
                loaded = true
            }
        }
        .task(id: serverMemoRevision) {
            if server.isOnline {
                await workspace.refreshMemos()
            }
        }
        .onChange(of: liveMemo?.updated_at) { _, _ in
            guard let m = liveMemo, !isDirty, !savingInFlight else { return }
            loaded = false
            title = m.title
            content = m.content
            access = m.accessLevel
            pinned = m.isPinned
            loaded = true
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
        .confirmationDialog("删除备忘录「\(title.isEmpty ? "未命名备忘录" : title)」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteNow() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                Task {
                    await flushNow()
                    if !path.isEmpty { path.removeLast() }
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())

            Spacer(minLength: 4)

            // AI 权限切换胶囊（只读 / 读写）
            HStack(spacing: 3) {
                ForEach(MemoAccess.allCases, id: \.self) { opt in
                    let active = access == opt
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy(duration: 0.18)) { access = opt }
                        markDirty(immediate: true)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: opt == .readwrite ? "pencil" : "lock")
                                .font(.system(size: 11, weight: .semibold))
                            Text(opt.label)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Theme.onAccent : Theme.fg3)
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(active ? Theme.accent : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .frame(height: 40)
            .glassControl(shape: .capsule, elevated: false)

            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                pinned.toggle()
                markDirty(immediate: true)
            } label: {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(pinned ? Theme.fg : Theme.fg3)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: pinned)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel(pinned ? "取消置顶" : "置顶备忘录")

            Button {
                Haptics.tap()
                if currentID == nil {
                    isDirty = false
                    if !path.isEmpty { path.removeLast() }
                } else {
                    confirmDelete = true
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(Theme.fg3)
                    .frame(width: 44, height: 44)
                    .glassControl(shape: .circle, elevated: false)
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("删除备忘录")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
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
            if let id = currentID {
                _ = try await workspace.updateMemo(id: id, draft: draft)
            } else {
                let created = try await workspace.createMemo(draft)
                currentID = created.id
            }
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

    private func deleteNow() {
        guard let id = currentID else { return }
        isDirty = false
        debounceTask?.cancel()
        Task {
            do {
                try await workspace.deleteMemo(id: id)
                if !path.isEmpty { path.removeLast() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
