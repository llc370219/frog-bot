import SwiftUI
import UniformTypeIdentifiers

// MARK: - Bot 专属资料库（iOS）

struct KnowledgeView: View {
    let session: BotSession

    @State private var result = KnowledgeListResult()
    @State private var loading = true
    @State private var searchText = ""
    @State private var selectedCategory = ""
    @State private var errorMessage: String? = nil

    @State private var editorState: EditorState? = nil
    @State private var showingImporter = false
    @State private var pendingDelete: KnowledgeMeta? = nil

    private struct EditorState: Identifiable {
        let id = UUID()
        var existing: KnowledgeDoc?
        var initialTitle: String = ""
        var initialCategory: String = ""
        var initialTags: String = ""
        var initialSummary: String = ""
        var initialContent: String = ""
    }

    private var importContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .utf8PlainText, .json, .commaSeparatedText]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let yaml = UTType(filenameExtension: "yaml") { types.append(yaml) }
        if let yml = UTType(filenameExtension: "yml") { types.append(yml) }
        return types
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

    private var reloadKey: String {
        "\(session.ref.key)|\(session.knowledgeRevision)|\(selectedCategory)"
    }

    var body: some View {
        List {
            // 顶部统计与分类筛选
            Section {
                HStack(spacing: 10) {
                    BotAvatar(client: session.client, profile: session.profile, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(session.profile.name) 的资料库")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.fg)
                        Text(result.total > 0
                             ? "共 \(result.total) 篇 · \(formatCharCount(result.total_chars)) · AI 按需检索调用"
                             : "存放条例、模板、SOP 等长文档，AI 按需调用")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.fg3)
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Theme.s1)

                if !result.categories.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            categoryChip(title: "全部", active: selectedCategory.isEmpty) {
                                Haptics.tap()
                                selectedCategory = ""
                            }
                            ForEach(result.categories, id: \.self) { cat in
                                categoryChip(title: cat, active: selectedCategory == cat) {
                                    Haptics.tap()
                                    selectedCategory = (selectedCategory == cat) ? "" : cat
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    .listRowBackground(Color.clear)
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Theme.danger)
                }
            }

            if loading && result.items.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 28)
                    .listRowBackground(Color.clear)
                }
            } else if result.items.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Theme.fg4)
                        Text(searchText.isEmpty && selectedCategory.isEmpty ? "资料库还是空的" : "没有找到匹配的文档")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.fg2)
                        Text(searchText.isEmpty && selectedCategory.isEmpty
                             ? "可把条例、规范、回复模板或长参考资料放进来，\n\(session.profile.name) 用到时会自动检索阅读，不占核心记忆字数。"
                             : "换个关键词试试，或清除当前分类筛选。")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.fg3)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)

                        if searchText.isEmpty && selectedCategory.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    Haptics.tap()
                                    editorState = EditorState()
                                } label: {
                                    Label("新建文档", systemImage: "plus")
                                }
                                .buttonStyle(PillButtonStyle(kind: .primary, compact: true))

                                Button {
                                    Haptics.tap()
                                    showingImporter = true
                                } label: {
                                    Label("导入文件", systemImage: "square.and.arrow.down")
                                }
                                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                            }
                            .padding(.top, 4)
                        } else {
                            Button("清除筛选") {
                                searchText = ""
                                selectedCategory = ""
                            }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(result.items) { meta in
                        NavigationLink {
                            KnowledgeDetailView(
                                session: session,
                                meta: meta,
                                suggestedCategories: mergedCategories,
                                onChanged: { Task { await reload() } }
                            )
                        } label: {
                            knowledgeRow(meta)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = meta
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                Task { await openEdit(meta: meta) }
                            } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            Button {
                                copy(meta.id)
                                Haptics.success()
                            } label: {
                                Label("复制文档 ID", systemImage: "doc.on.doc")
                            }
                            Divider()
                            Button(role: .destructive) {
                                pendingDelete = meta
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.grouped.ignoresSafeArea())
        .navigationTitle("资料库")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题、标签或正文…")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Haptics.tap()
                    showingImporter = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .accessibilityLabel("导入文本文件")

                Button {
                    Haptics.tap()
                    editorState = EditorState(initialCategory: selectedCategory)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建文档")
            }
        }
        .refreshable {
            await reload()
        }
        .task(id: reloadKey) {
            await reload()
        }
        .task(id: searchText) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await reload()
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: importContentTypes, allowsMultipleSelection: false) { res in
            handleFileImport(res)
        }
        .sheet(item: $editorState) { st in
            KnowledgeEditorSheet(
                botName: session.profile.name,
                existing: st.existing,
                initialTitle: st.initialTitle,
                initialCategory: st.initialCategory,
                initialTags: st.initialTags,
                initialSummary: st.initialSummary,
                initialContent: st.initialContent,
                suggestedCategories: mergedCategories
            ) { draft in
                if let existing = st.existing {
                    _ = try await session.updateKnowledge(existing.id, draft)
                } else {
                    _ = try await session.createKnowledge(draft)
                }
                await reload()
            }
        }
        .alert(
            "删除这篇文档？",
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
                Task { await deleteDoc(target) }
            }
        } message: { item in
            Text("将永久删除《\(item.title)》，\(session.profile.name) 之后无法再查阅此文档。")
        }
    }

    private func categoryChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Theme.accent : Theme.s2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func knowledgeRow(_ meta: KnowledgeMeta) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(meta.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)

                if meta.isBotAuthored {
                    Text("AI")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Theme.accentSoft, in: Capsule())
                }

                Spacer(minLength: 4)

                if !meta.category.isEmpty {
                    Text(meta.category)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.fg3)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.s2, in: Capsule())
                }
            }

            if !meta.displayPreview.isEmpty {
                Text(meta.displayPreview)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg3)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                if !meta.tags.isEmpty {
                    Text(meta.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg4)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(meta.chars)字")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.fg4)
                if !meta.updated_at.isEmpty {
                    Text("· \(Fmt.isoListTime(meta.updated_at))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg4)
                }
            }
        }
        .padding(.vertical, 3)
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            let res = try await session.listKnowledge(query: searchText, category: selectedCategory)
            result = res
            errorMessage = nil
        } catch {
            if !error.isCancellation {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openEdit(meta: KnowledgeMeta) async {
        do {
            let doc = try await session.getKnowledge(meta.id)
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

    private func deleteDoc(_ meta: KnowledgeMeta) async {
        do {
            try await session.deleteKnowledge(meta.id)
            Haptics.success()
            await reload()
        } catch {
            errorMessage = error.localizedDescription
            Haptics.error()
        }
    }

    private func handleFileImport(_ res: Result<[URL], Error>) {
        switch res {
        case .failure(let err):
            errorMessage = err.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                if data.count > 1_500_000 {
                    errorMessage = "文件超过 1.5 MB，请拆分后再导入"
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
    }

    private func formatCharCount(_ n: Int) -> String {
        if n >= 10000 {
            return String(format: "%.1f万字", Double(n) / 10000.0)
        }
        return "\(n)字"
    }
}

// MARK: - 资料库文档详情页

struct KnowledgeDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let session: BotSession
    let meta: KnowledgeMeta
    let suggestedCategories: [String]
    let onChanged: () -> Void

    @State private var doc: KnowledgeDoc? = nil
    @State private var loading = true
    @State private var errorMessage: String? = nil
    @State private var showingEditor = false
    @State private var confirmDelete = false
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loading && doc == nil {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.top, 80)
                } else if let errorMessage, doc == nil {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.danger)
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Theme.fg3)
                        Button("重试") { Task { await load() } }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                } else if let doc {
                    Text(doc.title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(Theme.fg)
                        .textSelection(.enabled)

                    HStack(spacing: 8) {
                        if !doc.category.isEmpty {
                            Chip(text: doc.category, tint: Theme.fg2, fill: Theme.s2)
                        }
                        if doc.isBotAuthored {
                            Chip(text: "AI 维护", tint: Theme.fg2, fill: Theme.accentSoft)
                        }
                        Text("\(doc.chars)字")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Theme.fg3)
                        if !doc.updated_at.isEmpty {
                            Text("· \(Fmt.isoListTime(doc.updated_at))")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.fg3)
                        }
                        Spacer(minLength: 0)
                    }

                    if !doc.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(doc.tags, id: \.self) { t in
                                    Text("#\(t)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.fg3)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Theme.s2, in: Capsule())
                                }
                            }
                        }
                    }

                    if !doc.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("目录摘要（AI 索引可见）")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Theme.fg4)
                            Text(doc.summary)
                                .font(.system(size: 13.5))
                                .foregroundStyle(Theme.fg2)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Divider()

                    if doc.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("（文档正文为空，点右上角编辑）")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.fg4)
                    } else {
                        MarkdownView(text: doc.content, fontSize: 15.5)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: Theme.contentWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.homeCanvas.ignoresSafeArea())
        .navigationTitle(doc?.title ?? meta.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let doc {
                    Button {
                        copy(doc.content)
                        Haptics.success()
                        copied = true
                        Task {
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("复制全文")

                    Button {
                        Haptics.tap()
                        showingEditor = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("编辑文档")

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("删除文档")
                }
            }
        }
        .task(id: "\(meta.id)|\(session.knowledgeRevision)") {
            await load()
        }
        .sheet(isPresented: $showingEditor) {
            if let doc {
                KnowledgeEditorSheet(
                    botName: session.profile.name,
                    existing: doc,
                    suggestedCategories: suggestedCategories
                ) { draft in
                    let updated = try await session.updateKnowledge(doc.id, draft)
                    self.doc = updated
                    onChanged()
                }
            }
        }
        .alert("删除这篇文档？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    do {
                        try await session.deleteKnowledge(meta.id)
                        Haptics.success()
                        onChanged()
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                        Haptics.error()
                    }
                }
            }
        } message: {
            Text("将永久删除《\(doc?.title ?? meta.title)》。")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            doc = try await session.getKnowledge(meta.id)
            errorMessage = nil
        } catch {
            if !error.isCancellation {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 新建 / 编辑资料库文档表单

struct KnowledgeEditorSheet: View {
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
        NavigationStack {
            Form {
                Section {
                    TextField("文档标题（如：差旅报销条例 / 邮件模板）", text: $title)
                    TextField("分类（可选，如：条例 / 模板 / SOP）", text: $category)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedCategories, id: \.self) { cat in
                                Button {
                                    Haptics.tap()
                                    category = (category == cat) ? "" : cat
                                } label: {
                                    Text(cat)
                                        .font(.system(size: 12, weight: category == cat ? .semibold : .medium))
                                        .foregroundStyle(category == cat ? Theme.onAccent : Theme.fg2)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(category == cat ? Theme.accent : Theme.s2, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    TextField("标签（逗号分隔，可选）", text: $tagsText)
                    TextField("目录摘要（可选，留空自动提取首段）", text: $summary)
                } header: {
                    Text("专属资料库 · \(botName)")
                }

                Section {
                    TextEditor(text: $content)
                        .font(.system(size: 15))
                        .frame(minHeight: 240)
                } header: {
                    HStack {
                        Text("正文内容（支持 Markdown）")
                        Spacer()
                        Text("\(content.count) 字")
                            .monospacedDigit()
                            .foregroundStyle(Theme.fg3)
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(Theme.danger)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(existing == nil ? "新建文档" : "编辑文档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("保存") {
                            Task { await save() }
                        }
                        .disabled(!canSave)
                    }
                }
            }
        }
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
            Haptics.success()
            dismiss()
        } catch {
            self.error = error.localizedDescription
            Haptics.error()
            saving = false
        }
    }
}
