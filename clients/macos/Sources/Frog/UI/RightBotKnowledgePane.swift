import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Bot 模式专属资料库面板（右侧检查栏「资料库」Tab）

@MainActor
struct RightBotKnowledgePane: View {
    @Environment(AppModel.self) private var model
    let server: ServerEntry?
    let refreshNonce: UUID
    let createTrigger: Int
    @Binding var isLoading: Bool

    @State private var result = KnowledgeListResult()
    @State private var searchText = ""
    @State private var selectedCategory = ""
    @State private var viewingDoc: KnowledgeDoc? = nil
    @State private var loadingDocID: String? = nil
    @State private var errorMessage: String? = nil

    @State private var editorState: EditorState? = nil
    @State private var pendingDelete: KnowledgeMeta? = nil
    @State private var copiedToast = false

    private struct EditorState: Identifiable {
        let id = UUID()
        var existing: KnowledgeDoc?
        var initialTitle: String = ""
        var initialCategory: String = ""
        var initialTags: String = ""
        var initialSummary: String = ""
        var initialContent: String = ""
    }

    private var activeSession: BotSession? {
        guard let ref = model.selection else { return nil }
        return model.session(ref)
    }

    private var reloadKey: String {
        let refKey = model.selection?.key ?? "none"
        let rev = activeSession?.knowledgeRevision ?? 0
        return "\(refKey)|\(rev)|\(refreshNonce.uuidString)|\(selectedCategory)"
    }

    var body: some View {
        Group {
            if let session = activeSession {
                Group {
                    if let doc = viewingDoc {
                        docDetailView(session: session, doc: doc)
                    } else {
                        docListView(session: session)
                    }
                }
                .task(id: reloadKey) {
                    await reload(session: session)
                }
                .task(id: searchText) {
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    guard !Task.isCancelled else { return }
                    await reload(session: session)
                }
                .onChange(of: model.selection) { _, _ in
                    viewingDoc = nil
                    selectedCategory = ""
                    searchText = ""
                    errorMessage = nil
                    result = KnowledgeListResult()
                }
                .onChange(of: createTrigger) { _, _ in
                    editorState = EditorState(initialCategory: selectedCategory)
                }
                .sheet(item: $editorState) { st in
                    MacKnowledgeEditorSheet(
                        botName: session.profile.name,
                        existing: st.existing,
                        initialTitle: st.initialTitle,
                        initialCategory: st.initialCategory,
                        initialTags: st.initialTags,
                        initialSummary: st.initialSummary,
                        initialContent: st.initialContent,
                        suggestedCategories: mergedCategories
                    ) { draft in
                        let saved: KnowledgeDoc
                        if let existing = st.existing {
                            saved = try await session.updateKnowledge(existing.id, draft)
                        } else {
                            saved = try await session.createKnowledge(draft)
                        }
                        if viewingDoc?.id == saved.id || st.existing == nil {
                            viewingDoc = saved
                        }
                        await reload(session: session)
                    }
                }
                .alert(
                    "删除资料库文档？",
                    isPresented: Binding(
                        get: { pendingDelete != nil },
                        set: { if !$0 { pendingDelete = nil } }
                    ),
                    presenting: pendingDelete
                ) { item in
                    Button("取消", role: .cancel) { pendingDelete = nil }
                    Button("删除", role: .destructive) {
                        let target = item
                        pendingDelete = nil
                        Task { await performDelete(session: session, meta: target) }
                    }
                } message: { item in
                    Text("将从「\(session.profile.name)」的资料库永久删除《\(item.title)》，Bot 之后无法再调用此文档。")
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(Theme.fg4)
                    Text("在左侧选择一个 Bot 查看其专属资料库")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg4)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.inspectorCanvas)
    }

    private var mergedCategories: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for c in ["条例", "模板", "规范", "SOP", "资料"] + result.categories {
            let trimmed = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted {
                out.append(trimmed)
            }
        }
        return out
    }

    // MARK: - 文档列表视图

    @ViewBuilder
    private func docListView(session: BotSession) -> some View {
        VStack(spacing: 0) {
            // Bot 上下文 + 搜索 + 分类筛选
            VStack(spacing: 7) {
                HStack(spacing: 7) {
                    BotAvatar(client: session.client, profile: session.profile, size: 20)
                    Text(session.profile.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)
                    if !session.isLocalDevice {
                        Text(session.deviceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                    }
                    Spacer(minLength: 4)
                    Text(result.total > 0 ? "\(result.total) 篇 · \(formatCharCount(result.total_chars))" : "0 篇")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(result.total == 0 ? Theme.fg4 : Theme.fg2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.s2, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))

                    Button {
                        importLocalTextFile()
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("从本地导入 Markdown / 文本文件")
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.fg4)
                    TextField("搜索标题、标签或正文…", text: $searchText)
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

                if !result.categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            AppleFilterChip(title: "全部", active: selectedCategory.isEmpty) {
                                selectedCategory = ""
                            }
                            ForEach(result.categories, id: \.self) { cat in
                                AppleFilterChip(title: cat, active: selectedCategory == cat) {
                                    selectedCategory = (selectedCategory == cat) ? "" : cat
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button { self.errorMessage = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9.5))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(Theme.danger)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.dangerSoft)
            }

            if result.items.isEmpty && !isLoading {
                emptyStateView
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(result.items) { meta in
                            KnowledgeDocRowCard(
                                meta: meta,
                                isLoading: loadingDocID == meta.id,
                                onOpen: {
                                    Task { await openDoc(session: session, meta: meta) }
                                },
                                onEdit: {
                                    Task { await openDocForEdit(session: session, meta: meta) }
                                },
                                onCopyID: {
                                    copy(meta.id)
                                },
                                onDelete: {
                                    pendingDelete = meta
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Image(systemName: "books.vertical")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.fg4)
            if searchText.isEmpty && selectedCategory.isEmpty {
                Text("还没有资料库文档")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                Text("存放条例、模板、SOP 与长参考文档。\nAI 平时只看目录，用到时按需查阅，不占用核心记忆。")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.fg4)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                HStack(spacing: 8) {
                    Button {
                        editorState = EditorState()
                    } label: {
                        Label("新建文档", systemImage: "plus")
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))

                    Button {
                        importLocalTextFile()
                    } label: {
                        Label("导入文件", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                }
                .padding(.top, 2)
            } else {
                Text("没有找到匹配的资料")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.fg2)
                Button("清除筛选") {
                    searchText = ""
                    selectedCategory = ""
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 文档详情内嵌预览（支持一键编辑 / 复制 / 删除）

    @ViewBuilder
    private func docDetailView(session: BotSession, doc: KnowledgeDoc) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        viewingDoc = nil
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("资料库")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.fg2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Theme.s2.opacity(0.8), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button {
                    copy(doc.content)
                    copiedToast = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        copiedToast = false
                    }
                } label: {
                    Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(copiedToast ? Theme.ok : Theme.fg3)
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .help("复制全文")

                Button {
                    editorState = EditorState(
                        existing: doc,
                        initialTitle: doc.title,
                        initialCategory: doc.category,
                        initialTags: doc.tags.joined(separator: ", "),
                        initialSummary: doc.summary,
                        initialContent: doc.content
                    )
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .help("编辑文档")

                Button {
                    pendingDelete = KnowledgeMeta(
                        id: doc.id,
                        title: doc.title,
                        category: doc.category,
                        tags: doc.tags,
                        summary: doc.summary,
                        excerpt: doc.excerpt,
                        chars: doc.chars,
                        updated_by: doc.updated_by,
                        created_at: doc.created_at,
                        updated_at: doc.updated_at
                    )
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .help("删除文档")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(doc.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .textSelection(.enabled)

                    // 元数据行
                    HStack(spacing: 6) {
                        if !doc.category.isEmpty {
                            Text(doc.category)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.s2, in: Capsule())
                                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
                        }
                        if doc.isBotAuthored {
                            Text("AI 维护")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accentSoft, in: Capsule())
                        }
                        Text("\(formatCharCount(doc.chars))")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(Theme.fg4)
                        if !doc.updated_at.isEmpty {
                            Text("· \(Fmt.isoListTime(doc.updated_at))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.fg4)
                        }
                        Spacer(minLength: 0)
                    }

                    if !doc.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 4) {
                                ForEach(doc.tags, id: \.self) { t in
                                    Text("#\(t)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Theme.fg3)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Theme.s2.opacity(0.75), in: Capsule())
                                }
                            }
                        }
                    }

                    if !doc.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("目录摘要（AI 索引可见）")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.fg4)
                            Text(doc.summary)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg2)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.s2.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    Rectangle().fill(Theme.line).frame(height: 0.5)

                    if doc.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("（文档正文为空，点右上角铅笔图标开始编辑）")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg4)
                            .padding(.vertical, 8)
                    } else {
                        MarkdownView(text: doc.content, fontSize: 12.5)
                    }
                }
                .padding(12)
            }
        }
    }

    // MARK: - 网络与文件导入

    private func reload(session: BotSession) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let res = try await session.listKnowledge(query: searchText, category: selectedCategory)
            result = res
            errorMessage = nil
            // 若当前正在看某篇文档且文档已被更新，顺手刷新正文
            if let cur = viewingDoc {
                if res.items.contains(where: { $0.id == cur.id }) || !searchText.isEmpty || !selectedCategory.isEmpty {
                    if let fresh = try? await session.getKnowledge(cur.id) {
                        viewingDoc = fresh
                    }
                } else {
                    viewingDoc = nil
                }
            }
        } catch {
            if !error.isCancellation {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openDoc(session: BotSession, meta: KnowledgeMeta) async {
        loadingDocID = meta.id
        defer { loadingDocID = nil }
        do {
            let doc = try await session.getKnowledge(meta.id)
            errorMessage = nil
            withAnimation(.easeInOut(duration: 0.14)) {
                viewingDoc = doc
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openDocForEdit(session: BotSession, meta: KnowledgeMeta) async {
        loadingDocID = meta.id
        defer { loadingDocID = nil }
        do {
            let doc = try await session.getKnowledge(meta.id)
            errorMessage = nil
            editorState = EditorState(
                existing: doc,
                initialTitle: doc.title,
                initialCategory: doc.category,
                initialTags: doc.tags.joined(separator: ", "),
                initialSummary: doc.summary,
                initialContent: doc.content
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performDelete(session: BotSession, meta: KnowledgeMeta) async {
        do {
            try await session.deleteKnowledge(meta.id)
            if viewingDoc?.id == meta.id {
                viewingDoc = nil
            }
            await reload(session: session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importLocalTextFile() {
        let panel = NSOpenPanel()
        panel.title = "导入文本或 Markdown 文档到资料库"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var types: [UTType] = [.plainText, .utf8PlainText, .json, .commaSeparatedText]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let yaml = UTType(filenameExtension: "yaml") { types.append(yaml) }
        if let yml = UTType(filenameExtension: "yml") { types.append(yml) }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            if data.count > 1_500_000 {
                errorMessage = "文件过大（超过 1.5 MB），请拆分后再导入资料库"
                return
            }
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                errorMessage = "无法按 UTF-8 文本读取该文件"
                return
            }
            let title = url.deletingPathExtension().lastPathComponent
            editorState = EditorState(
                initialTitle: title,
                initialCategory: selectedCategory.isEmpty ? "资料" : selectedCategory,
                initialContent: text
            )
            errorMessage = nil
        } catch {
            errorMessage = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func formatCharCount(_ n: Int) -> String {
        if n >= 10000 {
            return String(format: "%.1f万字", Double(n) / 10000.0)
        }
        return "\(n)字"
    }
}

// MARK: - 资料库文档卡片行

@MainActor
private struct KnowledgeDocRowCard: View {
    let meta: KnowledgeMeta
    let isLoading: Bool
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onCopyID: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(meta.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                        .lineLimit(1)

                    if meta.isBotAuthored {
                        Text("AI")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.fg2)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Theme.accentSoft, in: Capsule())
                    }

                    Spacer(minLength: 4)

                    if isLoading {
                        ProgressView().controlSize(.mini)
                    } else if !meta.category.isEmpty {
                        Text(meta.category)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.fg3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Theme.s2, in: Capsule())
                    }
                }

                if !meta.displayPreview.isEmpty {
                    Text(meta.displayPreview)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: 6) {
                    if !meta.tags.isEmpty {
                        Text(meta.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.fg4)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("\(meta.chars)字")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Theme.fg4)
                    if !meta.updated_at.isEmpty {
                        Text("· \(Fmt.isoListTime(meta.updated_at))")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.fg4)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? Theme.s2 : Theme.s1.opacity(0.88))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(hovering ? Theme.line2 : Theme.line, lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("查看详情") { onOpen() }
            Button("编辑") { onEdit() }
            Button("复制文档 ID") { onCopyID() }
            Divider()
            Button("删除", role: .destructive) { onDelete() }
        }
    }
}

// MARK: - 新建 / 编辑资料库文档弹窗

@MainActor
struct MacKnowledgeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let botName: String
    let existing: KnowledgeDoc?
    let suggestedCategories: [String]
    let onSave: (KnowledgeDraftPayload) async throws -> Void

    @State private var title: String
    @State private var category: String
    @State private var tagsText: String
    @State private var summary: String
    @State private var content: String
    @State private var saving = false
    @State private var error: String?

    init(
        botName: String,
        existing: KnowledgeDoc?,
        initialTitle: String = "",
        initialCategory: String = "",
        initialTags: String = "",
        initialSummary: String = "",
        initialContent: String = "",
        suggestedCategories: [String],
        onSave: @escaping (KnowledgeDraftPayload) async throws -> Void
    ) {
        self.botName = botName
        self.existing = existing
        self.suggestedCategories = suggestedCategories
        self.onSave = onSave
        _title = State(initialValue: existing?.title ?? initialTitle)
        _category = State(initialValue: existing?.category ?? initialCategory)
        _tagsText = State(initialValue: existing.map { $0.tags.joined(separator: ", ") } ?? initialTags)
        _summary = State(initialValue: existing?.summary ?? initialSummary)
        _content = State(initialValue: existing?.content ?? initialContent)
    }

    private var canSave: Bool {
        !saving && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            // 标题栏
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(existing == nil ? "新建资料库文档" : "编辑资料库文档")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.fg)
                    Text("专属资料库 · \(botName)（AI 按需查阅，不占核心记忆字数）")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg3)
                }
                Spacer()
                Text("\(content.count) 字")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.fg3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.s2, in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle().fill(Theme.line).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 标题
                    VStack(alignment: .leading, spacing: 5) {
                        Text("标题")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                        TextField("例如：差旅报销条例 / 客户邮件回复模板 / 发布 SOP", text: $title)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                    }

                    // 分类 + 标签
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("分类（可选）")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                            TextField("条例 / 模板 / 规范…", text: $category)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            Text("标签（逗号分隔，可选）")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.fg2)
                            TextField("财务, 报销, 2026", text: $tagsText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                        }
                    }

                    // 快捷分类胶囊
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedCategories, id: \.self) { cat in
                                AppleFilterChip(title: cat, active: category == cat) {
                                    category = (category == cat) ? "" : cat
                                }
                            }
                        }
                    }

                    // 摘要
                    VStack(alignment: .leading, spacing: 5) {
                        Text("目录摘要（可选，留空自动提取正文首段给 AI 索引）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                        TextField("一句话说明这篇文档包含什么，帮助 AI 决定何时读取…", text: $summary)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                    }

                    // 正文 Markdown
                    VStack(alignment: .leading, spacing: 5) {
                        Text("正文内容（支持 Markdown）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.fg2)
                        TextEditor(text: $content)
                            .font(.system(size: 13))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .frame(minHeight: 260)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
                    }

                    if let error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(18)
            }

            Rectangle().fill(Theme.line).frame(height: 0.5)

            HStack {
                Button("取消") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    Task { await save() }
                } label: {
                    HStack(spacing: 6) {
                        if saving { ProgressView().controlSize(.small) }
                        Text(existing == nil ? "保存到资料库" : "保存修改")
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(!canSave)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 620, height: 580)
        .background(Theme.canvas)
    }

    private func parseTags(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func save() async {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            error = "请输入文档标题"
            return
        }
        saving = true
        error = nil
        do {
            let payload = KnowledgeDraftPayload(
                title: trimmedTitle,
                content: content,
                category: category.trimmingCharacters(in: .whitespacesAndNewlines),
                tags: parseTags(tagsText),
                summary: summary.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            try await onSave(payload)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            saving = false
        }
    }
}
