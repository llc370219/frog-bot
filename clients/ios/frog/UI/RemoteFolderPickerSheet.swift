import SwiftUI

/// 远程宿主机项目文件夹选择器：支持可视化逐级浏览宿主机目录、一键关联发现的 Git 仓库、原地新建文件夹、新建托管目录，以及旧版主机手输路径兜底。
@MainActor
struct RemoteFolderPickerSheet: View {
    enum Mode: String, CaseIterable, Hashable {
        case browse = "选择已有目录"
        case managed = "新建托管目录"
    }

    @Environment(\.dismiss) private var dismiss
    let workspace: HostWorkspaceStore
    var onLinked: ((AgyProject) -> Void)? = nil

    @State private var mode: Mode = .browse
    @State private var currentPath = ""
    @State private var browseResult: AgyDirBrowseResult? = nil
    @State private var discoveredRepos: [AgyDirShortcut] = []
    @State private var showDiscovered = true
    @State private var showHidden = false
    @State private var manualMode = false
    @State private var legacyFallbackNotice = false
    @State private var filterText = ""
    @State private var loading = false
    @State private var submitting = false
    @State private var error: String? = nil

    // 手动输入 & 新建托管目录
    @State private var manualPath = ""
    @State private var manualName = ""
    @State private var managedName = ""

    // 原地新建子文件夹
    @State private var showingNewSubDirAlert = false
    @State private var newSubDirName = ""

    private var agy: AgyStore { workspace.agy }

    private var filteredEntries: [AgyDirEntry] {
        let entries = browseResult?.entries ?? []
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(q) }
    }

    private var filteredDiscovered: [AgyDirShortcut] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return discoveredRepos }
        return discoveredRepos.filter {
            $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q)
        }
    }

    private var currentFolderDisplayName: String {
        guard let path = browseResult?.path, !path.isEmpty else { return "此目录" }
        if path == "/" { return "/" }
        let trimmed = path.hasSuffix("/") || path.hasSuffix("\\") ? String(path.dropLast()) : path
        let name = (trimmed as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                if mode == .browse {
                    if manualMode {
                        manualPathForm
                    } else {
                        browserBody
                    }
                } else {
                    managedProjectForm
                }
            }
            .background(Theme.homeCanvas.ignoresSafeArea())
            .navigationTitle("关联项目文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(submitting)
                }
                if mode == .browse {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if !manualMode {
                                Button {
                                    Haptics.tap()
                                    showHidden.toggle()
                                    Task { await loadDir(currentPath) }
                                } label: {
                                    Label(
                                        showHidden ? "隐藏点开头文件夹" : "显示隐藏文件夹",
                                        systemImage: showHidden ? "eye.slash" : "eye"
                                    )
                                }

                                if let path = browseResult?.path, !path.isEmpty, browseResult?.can_select == true {
                                    Button {
                                        Haptics.tap()
                                        newSubDirName = ""
                                        showingNewSubDirAlert = true
                                    } label: {
                                        Label("在此新建文件夹", systemImage: "folder.badge.plus")
                                    }
                                }

                                Divider()
                            }

                            Button {
                                Haptics.tap()
                                if !manualMode, let p = browseResult?.path, manualPath.isEmpty {
                                    manualPath = p
                                }
                                manualMode.toggle()
                                error = nil
                            } label: {
                                Label(
                                    manualMode ? "返回目录浏览" : "手动输入路径",
                                    systemImage: manualMode ? "folder" : "keyboard"
                                )
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.fg)
                        }
                        .disabled(submitting)
                    }
                }
            }
            .alert("在此新建文件夹", isPresented: $showingNewSubDirAlert) {
                TextField("文件夹名称", text: $newSubDirName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) { newSubDirName = "" }
                Button("创建") {
                    createSubFolder()
                }
            } message: {
                if let p = browseResult?.path, !p.isEmpty {
                    Text("将创建于 \(p)")
                }
            }
            .task {
                if browseResult == nil && !manualMode {
                    await loadDir("", discover: true)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - 远程目录浏览器

    private var browserBody: some View {
        VStack(spacing: 0) {
            if let shortcuts = browseResult?.shortcuts, !shortcuts.isEmpty {
                shortcutsBar(shortcuts)
            }

            if let res = browseResult, !res.path.isEmpty {
                breadcrumbBar(res)
            }

            searchBar

            if let error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.dangerSoft)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !filteredDiscovered.isEmpty {
                        discoveredSection
                    }

                    if loading && browseResult == nil {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding(.top, 72)
                    } else if filteredEntries.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: filterText.isEmpty ? "folder" : "magnifyingglass")
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(Theme.fg4)
                            Text(filterText.isEmpty ? "当前目录下没有子文件夹" : "没有匹配的文件夹")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                            if filterText.isEmpty, browseResult?.can_select == true {
                                Text("可以直接点底部按钮关联当前文件夹")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.fg4)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 56)
                        .padding(.bottom, 32)
                    } else {
                        if !filteredDiscovered.isEmpty {
                            sectionTitle("当前目录")
                        }
                        rowDivider
                        ForEach(filteredEntries) { entry in
                            folderRow(entry)
                            rowDivider
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .topTrailing) {
                if loading && browseResult != nil {
                    ProgressView()
                        .scaleEffect(0.8)
                        .padding(12)
                }
            }

            if let res = browseResult, res.can_select, !res.path.isEmpty {
                bottomSelectBar(res)
            }
        }
    }

    private func shortcutsBar(_ shortcuts: [AgyDirShortcut]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(shortcuts) { sc in
                    let active = browseResult?.path == sc.path
                    Button {
                        Haptics.tap()
                        filterText = ""
                        Task { await loadDir(sc.path) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: shortcutIcon(sc.kind))
                                .font(.system(size: 11, weight: .medium))
                            Text(sc.name)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(active ? Theme.accent : Theme.s2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private func breadcrumbBar(_ res: AgyDirBrowseResult) -> some View {
        let crumbs = pathBreadcrumbs(res.path)
        return HStack(spacing: 6) {
            if !res.parent.isEmpty {
                Button {
                    Haptics.tap()
                    filterText = ""
                    Task { await loadDir(res.parent) }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                        .frame(width: 28, height: 28)
                        .background(Theme.s2, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一级目录")
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, item in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            let isLast = idx == crumbs.count - 1
                            Button {
                                guard !isLast else { return }
                                Haptics.tap()
                                filterText = ""
                                Task { await loadDir(item.path) }
                            } label: {
                                Text(item.label)
                                    .font(.system(size: 12.5, weight: isLast ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(isLast ? Theme.fg : Theme.fg3)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(isLast ? Theme.s2 : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                    .padding(.trailing, 8)
                }
                .onChange(of: res.path) { _, _ in
                    if !crumbs.isEmpty {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(crumbs.count - 1, anchor: .trailing)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.fg4)
            TextField("筛选当前目录下的文件夹…", text: $filterText)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.fg4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var discoveredSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showDiscovered.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Text("发现的 Git 仓库 (\(filteredDiscovered.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    Image(systemName: showDiscovered ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showDiscovered {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(filteredDiscovered) { repo in
                            discoveredRepoCard(repo)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func discoveredRepoCard(_ repo: AgyDirShortcut) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.fg)
                Text(repo.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }

            Text(shortDisplayPath(repo.path))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.fg4)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                Button {
                    Haptics.tap()
                    filterText = ""
                    Task { await loadDir(repo.path) }
                } label: {
                    Text("打开")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.fg2)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Theme.s3, in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                if repo.already_linked {
                    Text("已关联")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.fg4)
                } else {
                    Button {
                        Haptics.tap()
                        linkProject(name: repo.name, path: repo.path)
                    } label: {
                        Text("关联")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(submitting)
                }
            }
        }
        .padding(11)
        .frame(width: 176, alignment: .leading)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }

    private func folderRow(_ entry: AgyDirEntry) -> some View {
        HStack(spacing: 11) {
            Button {
                Haptics.tap()
                filterText = ""
                Task { await loadDir(entry.path) }
            } label: {
                HStack(spacing: 11) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: entry.hidden ? "folder" : "folder.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(entry.hidden ? Theme.fg3 : Theme.fg)
                            .frame(width: 32, height: 32)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                        if entry.is_git {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(Theme.onAccent)
                                .frame(width: 14, height: 14)
                                .background(Theme.accent, in: Circle())
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(.system(size: 15, weight: entry.is_git ? .semibold : .regular))
                                .foregroundStyle(entry.hidden ? Theme.fg2 : Theme.fg)
                                .lineLimit(1)

                            if entry.is_git {
                                Text("Git")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.fg3)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1)
                                    .background(Theme.s2, in: Capsule())
                            }
                        }

                        if entry.already_linked {
                            Text("已关联到项目列表")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.fg4)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if entry.already_linked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.fg4)
            } else {
                Button {
                    Haptics.tap()
                    linkProject(name: entry.name, path: entry.path)
                } label: {
                    Text("选定")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.fg)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Theme.s3, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(submitting)
            }

            Button {
                Haptics.tap()
                filterText = ""
                Task { await loadDir(entry.path) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.fg4)
                    .frame(width: 20, height: 28)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9.5)
    }

    private func bottomSelectBar(_ res: AgyDirBrowseResult) -> some View {
        VStack(spacing: 10) {
            Divider().overlay(Theme.line)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg3)
                    Text(res.path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if res.is_git {
                        Chip(text: "Git 仓库", systemImage: "arrow.triangle.branch")
                    }
                }

                Button {
                    Haptics.tap()
                    linkProject(name: "", path: res.path)
                } label: {
                    HStack(spacing: 6) {
                        if submitting {
                            ProgressView().tint(Theme.onAccent).scaleEffect(0.85)
                        }
                        Text(res.already_linked ? "当前目录已关联" : "选择「\(currentFolderDisplayName)」")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(submitting || res.already_linked)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(Theme.homeCanvas)
    }

    // MARK: - 手动输入路径兜底

    private var manualPathForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if legacyFallbackNotice {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(Theme.fg3)
                        Text("当前连接的宿主机版本暂不支持远程浏览目录，升级宿主机后即可直接点选文件夹。")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.fg3)
                    }
                    .padding(12)
                    .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let error {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("宿主机目录路径")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    TextField("例如 ~/Projects/my-app 或 /Users/ll/frog-bot", text: $manualPath)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("显示名称（可选）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    TextField("留空自动使用文件夹名", text: $manualName)
                        .font(.system(size: 14.5))
                        .padding(12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    Haptics.tap()
                    linkProject(name: manualName, path: manualPath)
                } label: {
                    HStack(spacing: 6) {
                        if submitting { ProgressView().tint(Theme.onAccent).scaleEffect(0.85) }
                        Text("关联此路径")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(submitting || manualPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 新建托管目录

    private var managedProjectForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.danger)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("新项目文件夹名")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    TextField("例如 my-app", text: $managedName)
                        .font(.system(size: 15))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                let root = browseResult?.projects_root ?? agy.status?.projects_root ?? ""
                if !root.isEmpty {
                    let preview = managedName.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text("将创建于：\(root)/\(preview.isEmpty ? "<名称>" : preview)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.fg4)
                }

                Button {
                    Haptics.tap()
                    linkProject(name: managedName, path: "")
                } label: {
                    HStack(spacing: 6) {
                        if submitting { ProgressView().tint(Theme.onAccent).scaleEffect(0.85) }
                        Text("创建并关联")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(submitting || managedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Helpers & Actions

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.fg3)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 6)
    }

    private func shortcutIcon(_ kind: String) -> String {
        switch kind {
        case "home": return "house.fill"
        case "workspace": return "tray.full.fill"
        case "drive": return "internaldrive"
        default: return "folder.fill"
        }
    }

    private func shortDisplayPath(_ path: String) -> String {
        if let home = browseResult?.home, !home.isEmpty, path.hasPrefix(home) {
            let suffix = String(path.dropFirst(home.count))
            return suffix.isEmpty ? "~" : "~" + suffix
        }
        return path
    }

    private struct PathCrumb {
        let label: String
        let path: String
    }

    private func pathBreadcrumbs(_ raw: String) -> [PathCrumb] {
        // 兼容 Unix (/Users/ll/...) 与 Windows (C:\Users\...) 路径拆分
        if raw.contains("\\") {
            let parts = raw.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
            var out: [PathCrumb] = []
            var acc = ""
            for (i, part) in parts.enumerated() {
                if i == 0 && part.hasSuffix(":") {
                    acc = part + "\\"
                    out.append(PathCrumb(label: part, path: acc))
                } else {
                    acc = acc.hasSuffix("\\") ? (acc + part) : (acc + "\\" + part)
                    out.append(PathCrumb(label: part, path: acc))
                }
            }
            return out
        }

        var out: [PathCrumb] = [PathCrumb(label: "/", path: "/")]
        let parts = raw.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var acc = ""
        for part in parts {
            acc += "/" + part
            out.append(PathCrumb(label: part, path: acc))
        }
        return out
    }

    private func loadDir(_ path: String, discover: Bool = false) async {
        loading = true
        error = nil
        do {
            let res = try await agy.browseDirs(path: path, showHidden: showHidden, discover: discover)
            browseResult = res
            currentPath = res.path
            if !res.discovered.isEmpty {
                discoveredRepos = res.discovered
            }
        } catch let apiErr as APIError where apiErr.status == 404 {
            legacyFallbackNotice = true
            manualMode = true
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func createSubFolder() {
        let name = newSubDirName.trimmingCharacters(in: .whitespacesAndNewlines)
        newSubDirName = ""
        guard !name.isEmpty, let parent = browseResult?.path, !parent.isEmpty else { return }
        Task {
            do {
                let created = try await agy.createSubDir(parent: parent, name: name)
                Haptics.success()
                await loadDir(created.path)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func linkProject(name: String, path: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty || !trimmedPath.isEmpty else { return }
        submitting = true
        error = nil
        Task {
            do {
                let created = try await agy.createProject(name: trimmedName, path: trimmedPath)
                Haptics.success()
                onLinked?(created)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            submitting = false
        }
    }
}
