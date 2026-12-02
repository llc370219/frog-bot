import AppKit
import SwiftUI

/// macOS 项目文件夹选择器：
/// 支持对接宿主机 `/api/agy/fs/dirs` 逐级可视化浏览目录、一键关联自动发现的 Git 仓库、
/// 原地新建子文件夹、新建托管目录、本机宿主机直接调用 Finder (`NSOpenPanel`) 选择，以及旧版主机手输路径兜底。
@MainActor
struct MacNewProjectSheet: View {
    enum Mode: String, CaseIterable, Hashable {
        case browse = "选择已有目录"
        case managed = "新建托管目录"
    }

    @Environment(\.dismiss) private var dismiss
    let store: AgyStore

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
    @State private var hoveredEntryID: String? = nil
    @State private var loadSeq = 0

    // 手动输入 & 新建托管目录
    @State private var manualPath = ""
    @State private var manualName = ""
    @State private var managedName = ""

    // 原地新建子文件夹（内联输入框）
    @State private var showingNewSubDirBar = false
    @State private var newSubDirName = ""

    private var isLocalHost: Bool {
        store.server.config.isLocalHost || store.server.config.isLoopbackEndpoint
    }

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
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.line)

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
        .background(Theme.canvas)
        .frame(width: 640, height: mode == .browse && !manualMode ? 560 : 340)
        .task {
            if browseResult == nil && !manualMode {
                await loadDir("", discover: true)
            }
        }
    }

    // MARK: - 顶部标题与工具栏

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("关联项目文件夹")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.fg)

                Chip(
                    text: store.server.name,
                    systemImage: isLocalHost ? "laptopcomputer" : "server.rack"
                )

                Spacer(minLength: 8)

                if mode == .browse {
                    if isLocalHost {
                        Button {
                            openFinderPanel()
                        } label: {
                            Label("Finder 选择…", systemImage: "folder")
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                        .disabled(submitting)
                        .help("打开 macOS 系统文件夹选择器")
                    }

                    if !manualMode {
                        Button {
                            showHidden.toggle()
                            Task { await loadDir(currentPath) }
                        } label: {
                            Image(systemName: showHidden ? "eye.fill" : "eye.slash")
                        }
                        .buttonStyle(IconButtonStyle(size: 24, tint: showHidden ? Theme.fg : Theme.fg3))
                        .disabled(loading || submitting)
                        .help(showHidden ? "隐藏点开头文件夹" : "显示隐藏文件夹")

                        if let p = browseResult?.path, !p.isEmpty, browseResult?.can_select == true {
                            Button {
                                newSubDirName = ""
                                showingNewSubDirBar.toggle()
                            } label: {
                                Image(systemName: "folder.badge.plus")
                            }
                            .buttonStyle(IconButtonStyle(size: 24, tint: showingNewSubDirBar ? Theme.fg : Theme.fg3))
                            .disabled(submitting)
                            .help("在当前目录新建子文件夹")
                        }
                    }

                    Button {
                        if !manualMode, let p = browseResult?.path, manualPath.isEmpty {
                            manualPath = p
                        }
                        manualMode.toggle()
                        showingNewSubDirBar = false
                        error = nil
                    } label: {
                        Label(manualMode ? "目录浏览" : "手动路径", systemImage: manualMode ? "folder" : "keyboard")
                    }
                    .buttonStyle(PillButtonStyle(kind: .quiet, compact: true))
                    .disabled(submitting)
                }
            }

            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    // MARK: - 远程 / 本机目录浏览器

    private var browserBody: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                if let shortcuts = browseResult?.shortcuts, !shortcuts.isEmpty {
                    shortcutsBar(shortcuts)
                }

                if let res = browseResult, !res.path.isEmpty {
                    breadcrumbBar(res)
                }

                searchBar

                if showingNewSubDirBar, let parent = browseResult?.path, !parent.isEmpty {
                    newSubDirInlineBar(parent: parent)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 8)

            if let error {
                errorBanner(error)
            }

            Divider().overlay(Theme.line)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !filteredDiscovered.isEmpty {
                        discoveredSection
                    }

                    if loading && browseResult == nil {
                        HStack { Spacer(); ProgressView(); Spacer() }
                            .padding(.vertical, 72)
                    } else if filteredEntries.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: filterText.isEmpty ? "folder" : "magnifyingglass")
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(Theme.fg4)
                            Text(filterText.isEmpty ? "当前目录下没有子文件夹" : "没有匹配的文件夹")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.fg3)
                            if filterText.isEmpty, browseResult?.can_select == true {
                                Text("可以直接点击右下角按钮关联当前文件夹")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.fg4)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 52)
                    } else {
                        if !filteredDiscovered.isEmpty {
                            Text("当前目录")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.fg3)
                                .padding(.horizontal, 18)
                                .padding(.top, 8)
                                .padding(.bottom, 6)
                        }
                        ForEach(filteredEntries) { entry in
                            folderRow(entry)
                            Divider().overlay(Theme.line).padding(.horizontal, 18)
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            .overlay(alignment: .topTrailing) {
                if loading && browseResult != nil {
                    ProgressView()
                        .controlSize(.small)
                        .padding(10)
                }
            }

            Divider().overlay(Theme.line)
            bottomBar
        }
    }

    private func shortcutsBar(_ shortcuts: [AgyDirShortcut]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(shortcuts) { sc in
                    let active = browseResult?.path == sc.path
                    Button {
                        filterText = ""
                        showingNewSubDirBar = false
                        Task { await loadDir(sc.path) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: shortcutIcon(sc.kind))
                                .font(.system(size: 10.5, weight: .medium))
                            Text(sc.name)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(active ? Theme.onAccent : Theme.fg2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(active ? Theme.accent : Theme.s2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func breadcrumbBar(_ res: AgyDirBrowseResult) -> some View {
        let crumbs = pathBreadcrumbs(res.path)
        return HStack(spacing: 6) {
            if !res.parent.isEmpty {
                Button {
                    filterText = ""
                    showingNewSubDirBar = false
                    Task { await loadDir(res.parent) }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg2)
                        .frame(width: 24, height: 24)
                        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("上一级目录")
            }

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(Array(crumbs.enumerated()), id: \.offset) { idx, item in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Theme.fg4)
                            }
                            let isLast = idx == crumbs.count - 1
                            Button {
                                guard !isLast else { return }
                                filterText = ""
                                showingNewSubDirBar = false
                                Task { await loadDir(item.path) }
                            } label: {
                                Text(item.label)
                                    .font(.system(size: 12, weight: isLast ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(isLast ? Theme.fg : Theme.fg3)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(isLast ? Theme.s2 : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                }
                .onChange(of: res.path) { _, _ in
                    if !crumbs.isEmpty {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(crumbs.count - 1, anchor: .trailing)
                        }
                    }
                }
            }

            Button {
                Task { await loadDir(currentPath, discover: discoveredRepos.isEmpty) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(IconButtonStyle(size: 24, tint: Theme.fg3))
            .disabled(loading)
            .help("刷新当前目录")
        }
        .padding(.horizontal, 18)
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Theme.fg4)
            TextField("筛选当前目录下的文件夹或发现的 Git 仓库…", text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.fg4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 18)
    }

    private func newSubDirInlineBar(parent: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.fg3)
            TextField("在「\(currentFolderDisplayName)」下新建文件夹名…", text: $newSubDirName)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit { createSubFolder() }
            Button("取消") {
                showingNewSubDirBar = false
                newSubDirName = ""
            }
            .buttonStyle(PillButtonStyle(kind: .quiet, compact: true))
            Button("创建") {
                createSubFolder()
            }
            .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
            .disabled(submitting || newSubDirName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.7))
        .padding(.horizontal, 18)
    }

    private var discoveredSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showDiscovered.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Text("发现的 Git 仓库 (\(filteredDiscovered.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.fg3)
                    Spacer()
                    Image(systemName: showDiscovered ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.fg4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showDiscovered {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filteredDiscovered) { repo in
                            discoveredRepoCard(repo)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func discoveredRepoCard(_ repo: AgyDirShortcut) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.fg)
                Text(repo.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
            }

            Text(shortDisplayPath(repo.path))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.fg4)
                .lineLimit(1)
                .truncationMode(.middle)

            HStack(spacing: 6) {
                Button("打开") {
                    filterText = ""
                    Task { await loadDir(repo.path) }
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))

                Spacer(minLength: 4)

                if repo.already_linked {
                    Text("已关联")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.fg4)
                } else {
                    Button("关联") {
                        linkProject(name: repo.name, path: repo.path)
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary, compact: true))
                    .disabled(submitting)
                }
            }
        }
        .padding(10)
        .frame(width: 184, alignment: .leading)
        .background(Theme.s2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.6))
    }

    private func folderRow(_ entry: AgyDirEntry) -> some View {
        let hovered = hoveredEntryID == entry.id
        return HStack(spacing: 10) {
            Button {
                filterText = ""
                showingNewSubDirBar = false
                Task { await loadDir(entry.path) }
            } label: {
                HStack(spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: entry.hidden ? "folder" : "folder.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(entry.hidden ? Theme.fg3 : Theme.fg)
                            .frame(width: 28, height: 28)
                            .background(Theme.s2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                        if entry.is_git {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(Theme.onAccent)
                                .frame(width: 13, height: 13)
                                .background(Theme.accent, in: Circle())
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(.system(size: 13.5, weight: entry.is_git ? .semibold : .regular))
                                .foregroundStyle(entry.hidden ? Theme.fg2 : Theme.fg)
                                .lineLimit(1)
                            if entry.is_git {
                                Text("Git")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.fg3)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.s2, in: Capsule())
                            }
                        }
                        if entry.already_linked {
                            Text("已关联到项目列表")
                                .font(.system(size: 11))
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
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.fg4)
            } else {
                Button("选定") {
                    linkProject(name: entry.name, path: entry.path)
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                .disabled(submitting)
            }

            Button {
                filterText = ""
                showingNewSubDirBar = false
                Task { await loadDir(entry.path) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.fg4)
                    .frame(width: 20, height: 24)
            }
            .buttonStyle(.plain)
            .help("进入此文件夹")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(hovered ? Theme.hover : Color.clear)
        .onHover { over in
            hoveredEntryID = over ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if let res = browseResult, !res.path.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.fg3)
                    Text(res.path)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.fg3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if res.is_git {
                        Chip(text: "Git", systemImage: "arrow.triangle.branch")
                    }
                }
            }

            Spacer(minLength: 8)

            Button("取消") { dismiss() }
                .buttonStyle(PillButtonStyle(kind: .secondary))
                .keyboardShortcut(.cancelAction)
                .disabled(submitting)

            if let res = browseResult, res.can_select, !res.path.isEmpty {
                Button {
                    linkProject(name: "", path: res.path)
                } label: {
                    HStack(spacing: 5) {
                        if submitting { ProgressView().controlSize(.mini) }
                        Text(res.already_linked ? "当前目录已关联" : "选择「\(currentFolderDisplayName)」")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(submitting || res.already_linked)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - 手动输入路径兜底

    private var manualPathForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            if legacyFallbackNotice {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Theme.fg3)
                    Text("当前连接的宿主机版本暂不支持远程浏览目录，升级宿主机后即可直接点选文件夹。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.fg3)
                }
                .padding(10)
                .background(Theme.s2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let error {
                errorBanner(error)
            }

            Form {
                HStack(spacing: 8) {
                    TextField("宿主机绝对路径", text: $manualPath, prompt: Text("例如 ~/Projects/my-app 或 /Users/ll/frog-bot"))
                        .font(.system(size: 13, design: .monospaced))
                        .onSubmit {
                            if !manualPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                linkProject(name: manualName, path: manualPath)
                            }
                        }
                    if isLocalHost {
                        Button("浏览…") { openFinderPanel() }
                            .buttonStyle(PillButtonStyle(kind: .secondary, compact: true))
                    }
                }
                TextField("显示名称（可选）", text: $manualName, prompt: Text("留空自动使用目录名"))
            }
            .formStyle(.columns)

            Spacer()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                    .disabled(submitting)
                Button(submitting ? "处理中…" : "关联此路径") {
                    linkProject(name: manualName, path: manualPath)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(submitting || manualPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
    }

    // MARK: - 新建托管目录

    private var managedProjectForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error {
                errorBanner(error)
            }

            Form {
                TextField("新项目文件夹名", text: $managedName, prompt: Text("例如 my-webapp"))
                    .onSubmit {
                        if !managedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            linkProject(name: managedName, path: "")
                        }
                    }
            }
            .formStyle(.columns)

            let root = browseResult?.projects_root ?? store.status?.projects_root ?? ""
            if !root.isEmpty {
                let preview = managedName.trimmingCharacters(in: .whitespacesAndNewlines)
                Text("将创建于：\(root)/\(preview.isEmpty ? "<名称>" : preview)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.fg4)
            }

            Spacer()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                    .keyboardShortcut(.cancelAction)
                    .disabled(submitting)
                Button(submitting ? "创建中…" : "创建并关联") {
                    linkProject(name: managedName, path: "")
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(submitting || managedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
    }

    // MARK: - 辅助组件与操作

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.danger)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Theme.dangerSoft)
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

    private func openFinderPanel() {
        let panel = NSOpenPanel()
        panel.title = "选择本机项目文件夹"
        panel.prompt = manualMode ? "填入路径" : "选择并关联"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let cur = browseResult?.path, !cur.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: cur, isDirectory: true)
        }
        if panel.runModal() == .OK, let url = panel.url {
            if manualMode {
                manualPath = url.path
            } else {
                linkProject(name: "", path: url.path)
            }
        }
    }

    private func loadDir(_ path: String, discover: Bool = false) async {
        loadSeq += 1
        let seq = loadSeq
        loading = true
        error = nil
        do {
            let res = try await store.browseDirs(path: path, showHidden: showHidden, discover: discover)
            guard seq == loadSeq else { return }
            browseResult = res
            currentPath = res.path
            if !res.discovered.isEmpty {
                discoveredRepos = res.discovered
            }
        } catch let apiErr as APIError where apiErr.status == 404 {
            guard seq == loadSeq else { return }
            legacyFallbackNotice = true
            manualMode = true
            error = nil
        } catch where error.isCancellation {
            return
        } catch {
            guard seq == loadSeq else { return }
            self.error = error.localizedDescription
        }
        if seq == loadSeq {
            loading = false
        }
    }

    private func createSubFolder() {
        let name = newSubDirName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let parent = browseResult?.path, !parent.isEmpty else { return }
        submitting = true
        error = nil
        Task {
            do {
                let created = try await store.createSubDir(parent: parent, name: name)
                newSubDirName = ""
                showingNewSubDirBar = false
                submitting = false
                await loadDir(created.path)
            } catch {
                self.error = error.localizedDescription
                submitting = false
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
                _ = try await store.createProject(name: trimmedName, path: trimmedPath)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            submitting = false
        }
    }
}
