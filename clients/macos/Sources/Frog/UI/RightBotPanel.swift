import AppKit
import SwiftUI

// MARK: - Bot 模式右侧栏上半区：日程 / 连接器 / 资料库（三 Tab 切换，对齐 RightCodingPanel 视觉）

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

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Rectangle().fill(Theme.line).frame(height: 0.5)

            Group {
                switch model.rightBotTab {
                case .schedule:
                    RightSchedulePanel(
                        server: server,
                        showHeader: false,
                        createTrigger: scheduleCreateTrigger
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

    // MARK: 顶栏（对齐 40pt 高度与 Coding 模式分段胶囊）

    private var topHeader: some View {
        @Bindable var model = model
        return ZStack {
            WindowDragArea()

            HStack(spacing: 6) {
                AppleSegmentedControl(
                    options: RightBotTab.allCases,
                    selection: $model.rightBotTab,
                    compact: true,
                    icon: {
                        switch $0 {
                        case .schedule: return "calendar"
                        case .connectors: return "powerplug"
                        case .knowledge: return "books.vertical"
                        }
                    },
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
                        .help("刷新日程")

                        Button {
                            scheduleCreateTrigger &+= 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(IconButtonStyle(size: 24))
                        .disabled(!server.isOnline)
                        .help("新建日程或 Bot 自动化")

                    case .connectors:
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
