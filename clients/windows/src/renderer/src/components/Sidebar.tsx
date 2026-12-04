import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  Check,
  ChevronDown,
  ChevronRight,
  ChevronsUpDown,
  Folder,
  GitBranch,
  KeyRound,
  Network,
  Pencil,
  Pin,
  Plus,
  Radar,
  RefreshCw,
  Search,
  Settings,
  SlidersHorizontal,
  Trash2,
  X
} from 'lucide-react'
import {
  botRefKey,
  type AgyProject,
  type AgySessionSummary,
  type BotProfile,
  type BotRef,
  type UsageSummaryItem
} from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import {
  agentDisplayName,
  formatChatListTime,
  formatIsoListTime,
  ORDERED_AGENT_IDS,
  stripMarkdown
} from '../core/format'
import {
  AgentIcon,
  BotAvatar,
  MonochromeSwitch,
  QuotaRing,
  Spinner,
  StatusDot,
  TitlebarNavControls,
  WorkspaceModeSwitcher
} from './UIPrimitives'

type BotFilter = 'all' | 'unread' | 'working'
type CodingStatusFilter = 'all' | 'busy' | 'pending'

function filterUsableQuotas(items: UsageSummaryItem[]): UsageSummaryItem[] {
  return items.filter((item) => {
    if (item.kind === 'budget' || item.kind === 'channel') return false
    if (item.used_text.includes('未安装') || item.used_text === '已就绪') return false
    if (item.detail.includes('未检测到') || item.detail.includes('5h 调用')) return false
    return true
  })
}

export function Sidebar() {
  const {
    servers,
    activeServer,
    prefs,
    workspaceMode,
    selection,
    codingSelection,
    unread,
    scanningLocal,
    localScanMessage,
    canGoBack,
    canGoForward,
    sessionsVersion,
    getBotSession,
    setWorkspaceMode,
    setActiveServerId,
    selectBot,
    selectCoding,
    goBack,
    goForward,
    updatePrefs,
    togglePinBot,
    setModal,
    scanLocalNow,
    dismissLocalScanMessage,
    refreshServer,
    refreshCodingStore,
    refreshUsageSummary
  } = useApp()

  void sessionsVersion

  const [query, setQuery] = useState('')
  const [botFilter, setBotFilter] = useState<BotFilter>('all')
  const [codingAgentFilter, setCodingAgentFilter] = useState<string>('all')
  const [codingStatusFilter, setCodingStatusFilter] = useState<CodingStatusFilter>('all')
  const [filterOpen, setFilterOpen] = useState(false)
  const [hostMenuOpen, setHostMenuOpen] = useState(false)
  const [pinnedCollapsed, setPinnedCollapsed] = useState(false)
  const [recentCollapsed, setRecentCollapsed] = useState(false)
  const [contextMenu, setContextMenu] = useState<
    | null
    | { kind: 'bot'; x: number; y: number; ref: BotRef }
    | { kind: 'codingSession'; x: number; y: number; serverId: string; sessionId: string }
  >(null)

  const filterBtnRef = useRef<HTMLButtonElement>(null)
  const hostBtnRef = useRef<HTMLButtonElement>(null)

  useEffect(() => {
    const closeAll = () => {
      setContextMenu(null)
    }
    window.addEventListener('click', closeAll)
    return () => window.removeEventListener('click', closeAll)
  }, [])

  const hasActiveFilter =
    workspaceMode === 'bot'
      ? botFilter !== 'all'
      : codingAgentFilter !== 'all' || codingStatusFilter !== 'all'

  // Quick-add (+) action
  const handleQuickAdd = async () => {
    if (workspaceMode === 'bot') {
      const target =
        activeServer?.status.kind === 'online'
          ? activeServer
          : servers.find((s) => s.status.kind === 'online')
      if (target) setModal({ kind: 'newBot', serverId: target.config.id, device: 'local' })
      else setModal({ kind: 'addServer' })
      return
    }
    if (!activeServer || activeServer.status.kind !== 'online') return
    if (activeServer.projects.length === 0) {
      setModal({ kind: 'newProject', serverId: activeServer.config.id })
      return
    }
    const targetProj = activeServer.projects[0]
    try {
      const res = await api.createAgySession(
        activeServer.config.id,
        targetProj.id,
        activeServer.agyStatus?.default_agent,
        activeServer.agyStatus?.default_mode,
        activeServer.agyStatus?.default_model
      )
      await refreshCodingStore(activeServer.config.id)
      if (res.session) {
        selectCoding({
          server: activeServer.config.id,
          projectID: res.session.project_id || targetProj.id,
          sessionID: res.session.id,
          title: res.session.title || '新对话'
        })
      }
    } catch {
      // ignore
    }
  }

  // Bot list rows for active server
  const botEntries = useMemo(() => {
    if (!activeServer) return []
    const q = query.trim().toLowerCase()
    const pinnedSet = new Set(prefs.pinnedBots)

    const out: {
      ref: BotRef
      key: string
      bot: BotProfile
      deviceName: string
      deviceOnline: boolean
      isPeer: boolean
      pinned: boolean
      unreadCount: number
      isWorking: boolean
      pendingApprovals: number
      subtitle: string
      subtitleKind: 'normal' | 'warn' | 'streaming'
      lastTime: number
    }[] = []

    for (const dev of activeServer.devices) {
      for (const bot of dev.bots) {
        const ref: BotRef = { server: activeServer.config.id, device: dev.id, bot: bot.id }
        const key = botRefKey(ref)
        const snap = getBotSession(ref).getSnapshot()
        const unreadCount = unread[key] ?? 0
        const isWorking = snap.busy || snap.workingCount > 0
        const pendingApprovals = snap.pendingApprovals

        if (botFilter === 'unread' && unreadCount === 0) continue
        if (botFilter === 'working' && !isWorking && pendingApprovals === 0) continue

        // Search match
        if (q) {
          const recentMsgText = snap.items
            .slice(-5)
            .map((it) => (it.kind === 'msg' ? snap.msgs[it.id]?.text ?? '' : ''))
            .join(' ')
          const haystack = `${bot.name} ${bot.instructions ?? ''} ${recentMsgText}`.toLowerCase()
          if (!haystack.includes(q)) continue
        }

        // Subtitle priority matching macOS
        let subtitle = ''
        let subtitleKind: 'normal' | 'warn' | 'streaming' = 'normal'
        if (pendingApprovals > 0) {
          subtitle = `${pendingApprovals} 个操作等你确认`
          subtitleKind = 'warn'
        } else if (snap.busy) {
          subtitle = '正在回复…'
          subtitleKind = 'streaming'
        } else if (snap.workingCount > 0) {
          const lead = Object.values(snap.tasks).find((t) => t.status === 'running' || t.status === 'queued')
          subtitle = `正在执行：${lead?.title ?? '后台任务'}`
        } else if (!dev.online) {
          subtitle = '设备离线'
        } else {
          // Last message
          let lastText = ''
          for (let i = snap.items.length - 1; i >= 0; i--) {
            const it = snap.items[i]
            if (it.kind === 'msg') {
              const m = snap.msgs[it.id]
              if (m) {
                lastText = m.text.trim() ? stripMarkdown(m.text) : m.files.length > 0 ? '[附件]' : ''
                break
              }
            }
          }
          subtitle = lastText || bot.instructions || (snap.ready ? '开始新对话…' : '正在同步…')
        }

        out.push({
          ref,
          key,
          bot,
          deviceName: dev.name,
          deviceOnline: dev.online,
          isPeer: dev.id !== 'local',
          pinned: pinnedSet.has(key),
          unreadCount,
          isWorking,
          pendingApprovals,
          subtitle,
          subtitleKind,
          lastTime: snap.lastActivity
        })
      }
    }

    out.sort((a, b) => {
      if (b.lastTime !== a.lastTime) return b.lastTime - a.lastTime
      return a.bot.name.localeCompare(b.bot.name, 'zh-CN')
    })

    return out
  }, [activeServer, botFilter, getBotSession, prefs.pinnedBots, query, unread])

  const pinnedBots = useMemo(() => botEntries.filter((e) => e.pinned), [botEntries])
  const recentBots = useMemo(
    () => (prefs.groupedByPinned ? botEntries.filter((e) => !e.pinned) : botEntries),
    [botEntries, prefs.groupedByPinned]
  )

  const renderBotRow = (e: (typeof botEntries)[number]) => {
    const isSelected = selection && botRefKey(selection) === e.key
    return (
      <button
        key={e.key}
        type="button"
        className={`bot-row ${isSelected ? 'is-selected' : ''}`}
        onClick={() => selectBot(e.ref, 'chat')}
        onContextMenu={(ev) => {
          ev.preventDefault()
          setContextMenu({ kind: 'bot', x: ev.clientX, y: ev.clientY, ref: e.ref })
        }}
      >
        <div className="bot-row-avatar-wrap">
          <BotAvatar profile={e.bot} size={42} dimmed={!e.deviceOnline} />
          {e.pendingApprovals > 0 ? (
            <span className="bot-row-badge-dot approval" title="待确认">
              !
            </span>
          ) : e.isWorking ? (
            <span className="bot-row-badge-dot working" title="进行中" />
          ) : null}
        </div>
        <div className="bot-row-body">
          <div className="bot-row-top">
            <span className="bot-row-name">{e.bot.name}</span>
            {e.isPeer ? (
              <span className="chip" style={{ height: 17, fontSize: 10, padding: '0 5px' }}>
                {e.deviceName}
              </span>
            ) : null}
            {e.lastTime > 0 ? <span className="bot-row-time">{formatChatListTime(e.lastTime)}</span> : null}
          </div>
          <div className="bot-row-bottom">
            <span
              className={`bot-row-sub ${
                e.subtitleKind === 'warn' ? 'is-warn' : e.subtitleKind === 'streaming' ? 'is-streaming' : ''
              }`}
            >
              {e.subtitle}
            </span>
            {e.unreadCount > 0 ? (
              <span className="unread-pill">{e.unreadCount > 99 ? '99+' : e.unreadCount}</span>
            ) : null}
          </div>
        </div>
      </button>
    )
  }

  return (
    <aside className="sidebar" style={{ width: prefs.leftWidth }}>
      <header className="topbar">
        <TitlebarNavControls
          leftOpen={prefs.leftSidebarVisible}
          canGoBack={canGoBack}
          canGoForward={canGoForward}
          onToggleLeft={() => updatePrefs({ leftSidebarVisible: false })}
          onBack={goBack}
          onForward={goForward}
        />
        <div className="topbar-spacer" />
        <WorkspaceModeSwitcher mode={workspaceMode} onChange={setWorkspaceMode} />
      </header>

      <div className="sidebar-search-strip">
        <div className="search-box">
          <Search size={15} />
          <input
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder={workspaceMode === 'bot' ? '搜索' : '搜索项目、Agent 或对话'}
          />
          {query ? (
            <button type="button" className="icon-btn" style={{ width: 22, height: 22 }} onClick={() => setQuery('')}>
              <X size={14} />
            </button>
          ) : null}
        </div>

        <button
          ref={filterBtnRef}
          type="button"
          className="icon-btn"
          style={{ position: 'relative' }}
          title="筛选与剩余额度"
          onClick={() => {
            setFilterOpen((v) => !v)
            if (!filterOpen && activeServer?.status.kind === 'online') {
              void refreshUsageSummary(activeServer.config.id)
            }
          }}
        >
          <SlidersHorizontal size={16} />
          {hasActiveFilter ? (
            <span
              style={{
                position: 'absolute',
                top: 4,
                right: 4,
                width: 7,
                height: 7,
                borderRadius: 99,
                background: 'var(--unread)'
              }}
            />
          ) : null}
        </button>

        <button
          type="button"
          className="icon-btn circle"
          title={workspaceMode === 'bot' ? '新建 Bot (Ctrl+N)' : '新建 Coding 会话'}
          disabled={workspaceMode === 'coding' && activeServer?.status.kind !== 'online'}
          onClick={() => void handleQuickAdd()}
        >
          <Plus size={16} />
        </button>
      </div>

      {localScanMessage ? (
        <div style={{ padding: '0 10px 6px' }}>
          <div className="banner info" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
            <span style={{ fontSize: 11.5 }}>{localScanMessage}</span>
            <button type="button" className="icon-btn" style={{ width: 18, height: 18 }} onClick={dismissLocalScanMessage}>
              <X size={12} />
            </button>
          </div>
        </div>
      ) : null}

      <div className="sidebar-scroll">
        {/* Connection status banners */}
        {activeServer?.status.kind === 'needsLogin' ? (
          <button
            type="button"
            className="banner warn"
            style={{ width: '100%', border: 0, textAlign: 'left' }}
            onClick={() => setModal({ kind: 'login', serverId: activeServer.config.id })}
          >
            <span>「{activeServer.config.name}」登录已过期，点击重登</span>
          </button>
        ) : null}

        {activeServer?.status.kind === 'offline' ? (
          <div className="banner danger" style={{ flexDirection: 'column', alignItems: 'stretch', gap: 6 }}>
            <div style={{ fontWeight: 600 }}>暂时连不上「{activeServer.config.name}」</div>
            <div style={{ fontSize: 11.5, opacity: 0.9, wordBreak: 'break-word' }}>{activeServer.status.error}</div>
            <div>
              <button
                type="button"
                className="pill-btn compact secondary"
                onClick={() => void refreshServer(activeServer.config.id)}
              >
                重试
              </button>
            </div>
          </div>
        ) : null}

        {activeServer?.status.kind === 'connecting' && activeServer.devices.length === 0 ? (
          <div style={{ padding: 28, display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 8, color: 'var(--fg3)' }}>
            <Spinner size={16} />
            <span style={{ fontSize: 12 }}>正在连接「{activeServer.config.name}」…</span>
          </div>
        ) : null}

        {workspaceMode === 'bot' ? (
          <>
            {prefs.groupedByPinned && pinnedBots.length > 0 ? (
              <>
                <button type="button" className="section-header" onClick={() => setPinnedCollapsed((v) => !v)}>
                  {pinnedCollapsed ? <ChevronRight size={12} /> : <ChevronDown size={12} />}
                  置顶 ({pinnedBots.length})
                </button>
                {!pinnedCollapsed ? pinnedBots.map(renderBotRow) : null}
              </>
            ) : null}

            {recentBots.length > 0 ? (
              <>
                {prefs.groupedByPinned && pinnedBots.length > 0 ? (
                  <button type="button" className="section-header" onClick={() => setRecentCollapsed((v) => !v)}>
                    {recentCollapsed ? <ChevronRight size={12} /> : <ChevronDown size={12} />}
                    {botFilter === 'unread' ? '未读' : botFilter === 'working' ? '运行中' : '最近'} ({recentBots.length})
                  </button>
                ) : null}
                {!recentCollapsed ? recentBots.map(renderBotRow) : null}
              </>
            ) : null}

            {activeServer?.status.kind === 'online' && botEntries.length === 0 ? (
              <div style={{ padding: '24px 12px', textAlign: 'center', color: 'var(--fg4)', fontSize: 12.5 }}>
                {query || botFilter !== 'all' ? '没有匹配的 Bot' : '暂无 Bot，点击右上角 + 创建'}
              </div>
            ) : null}
          </>
        ) : activeServer ? (
          <CodingSidebarTree
            server={activeServer}
            query={query}
            agentFilter={codingAgentFilter}
            statusFilter={codingStatusFilter}
            selectedSessionKey={codingSelection ? `${codingSelection.server}|${codingSelection.sessionID}` : ''}
            onSelectSession={(s) =>
              selectCoding({
                server: activeServer.config.id,
                projectID: s.project_id,
                sessionID: s.id,
                title: s.title || '新对话'
              })
            }
            onCreateSession={async (projectId, agent) => {
              try {
                const res = await api.createAgySession(
                  activeServer.config.id,
                  projectId,
                  agent ?? activeServer.agyStatus?.default_agent,
                  activeServer.agyStatus?.default_mode,
                  activeServer.agyStatus?.default_model
                )
                await refreshCodingStore(activeServer.config.id)
                if (res.session) {
                  selectCoding({
                    server: activeServer.config.id,
                    projectID: res.session.project_id || projectId,
                    sessionID: res.session.id,
                    title: res.session.title || '新对话'
                  })
                }
              } catch {
                // ignore
              }
            }}
            onContextMenuSession={(x, y, sessionId) =>
              setContextMenu({ kind: 'codingSession', x, y, serverId: activeServer.config.id, sessionId })
            }
          />
        ) : null}
      </div>

      {/* Sidebar Footer: Host Switcher + Settings */}
      <footer className="sidebar-footer">
        <button
          ref={hostBtnRef}
          type="button"
          className="host-switcher-btn"
          onClick={() => setHostMenuOpen((v) => !v)}
        >
          {activeServer ? <StatusDot status={activeServer.status} /> : <span className="status-dot offline" />}
          <span className="host-switcher-name">{activeServer?.config.name ?? '未选择主机'}</span>
          {scanningLocal ? <Spinner size={12} /> : <ChevronsUpDown size={13} style={{ color: 'var(--fg3)', flex: 'none' }} />}
        </button>

        <button
          type="button"
          className="icon-btn"
          style={{ width: 36, height: 36, background: 'var(--s2)', border: '1px solid var(--line)', borderRadius: 6 }}
          title="设置 (Ctrl+,)"
          onClick={() => setModal({ kind: 'settings' })}
        >
          <Settings size={16} />
        </button>
      </footer>

      {/* Filter & Quota Popover */}
      {filterOpen && filterBtnRef.current ? (
        <SidebarOptionsPopover
          anchorRect={filterBtnRef.current.getBoundingClientRect()}
          mode={workspaceMode}
          botFilter={botFilter}
          onBotFilter={setBotFilter}
          groupedByPinned={prefs.groupedByPinned}
          onGroupedByPinned={(v) => updatePrefs({ groupedByPinned: v })}
          codingAgentFilter={codingAgentFilter}
          onCodingAgentFilter={setCodingAgentFilter}
          codingStatusFilter={codingStatusFilter}
          onCodingStatusFilter={setCodingStatusFilter}
          server={activeServer}
          onRefreshQuota={() => activeServer && void refreshUsageSummary(activeServer.config.id)}
          onClose={() => setFilterOpen(false)}
        />
      ) : null}

      {/* Host Switcher Popover */}
      {hostMenuOpen && hostBtnRef.current ? (
        <HostSwitcherPopover
          anchorRect={hostBtnRef.current.getBoundingClientRect()}
          servers={servers}
          activeServer={activeServer}
          onSelectServer={(id) => {
            setActiveServerId(id)
            setHostMenuOpen(false)
          }}
          onScanLocal={() => {
            setHostMenuOpen(false)
            void scanLocalNow(false)
          }}
          onAddServer={() => {
            setHostMenuOpen(false)
            setModal({ kind: 'addServer' })
          }}
          onRefreshActive={() => {
            setHostMenuOpen(false)
            if (activeServer) void refreshServer(activeServer.config.id)
          }}
          onRelogin={() => {
            setHostMenuOpen(false)
            if (activeServer) setModal({ kind: 'login', serverId: activeServer.config.id })
          }}
          onCLIAuth={() => {
            setHostMenuOpen(false)
            if (activeServer) setModal({ kind: 'cliAuth', serverId: activeServer.config.id })
          }}
          onProxyGateway={() => {
            setHostMenuOpen(false)
            if (activeServer) setModal({ kind: 'proxyGateway', serverId: activeServer.config.id })
          }}
          onServerSettings={() => {
            setHostMenuOpen(false)
            if (activeServer) setModal({ kind: 'settings', serverId: activeServer.config.id })
          }}
          onClose={() => setHostMenuOpen(false)}
        />
      ) : null}

      {/* Context Menu */}
      {contextMenu ? (
        <div
          className="popover-panel menu-list"
          style={{ left: Math.min(contextMenu.x, window.innerWidth - 200), top: Math.min(contextMenu.y, window.innerHeight - 140) }}
          onClick={(e) => e.stopPropagation()}
        >
          {contextMenu.kind === 'bot' ? (
            <>
              <button
                type="button"
                className="menu-item"
                onClick={() => {
                  togglePinBot(contextMenu.ref)
                  setContextMenu(null)
                }}
              >
                <Pin size={13} />
                {prefs.pinnedBots.includes(botRefKey(contextMenu.ref)) ? '取消置顶' : '置顶对话'}
              </button>
              <button
                type="button"
                className="menu-item"
                onClick={() => {
                  setModal({ kind: 'editBot', ref: contextMenu.ref })
                  setContextMenu(null)
                }}
              >
                <Pencil size={13} />
                编辑 Bot…
              </button>
            </>
          ) : (
            <button
              type="button"
              className="menu-item danger"
              onClick={async () => {
                const { serverId, sessionId } = contextMenu
                setContextMenu(null)
                try {
                  await api.deleteAgySession(serverId, sessionId)
                  await refreshCodingStore(serverId)
                } catch {
                  // ignore
                }
              }}
            >
              <Trash2 size={13} />
              删除会话
            </button>
          )}
        </div>
      ) : null}
    </aside>
  )
}

function CodingSidebarTree({
  server,
  query,
  agentFilter,
  statusFilter,
  selectedSessionKey,
  onSelectSession,
  onCreateSession,
  onContextMenuSession
}: {
  server: ServerRuntime
  query: string
  agentFilter: string
  statusFilter: CodingStatusFilter
  selectedSessionKey: string
  onSelectSession: (s: AgySessionSummary) => void
  onCreateSession: (projectId: string, agent?: string) => void
  onContextMenuSession: (x: number, y: number, sessionId: string) => void
}) {
  const [collapsedProj, setCollapsedProj] = useState<Record<string, boolean>>({})
  const [collapsedSub, setCollapsedSub] = useState<Record<string, boolean>>({})
  const [branchGroupByProj, setBranchGroupByProj] = useState<Record<string, boolean>>({})

  // Merge registered projects + synthetic cwd projects discovered from sessions
  const projectsWithSessions = useMemo(() => {
    const q = query.trim().toLowerCase()
    const filteredSessions = server.codingSessions.filter((s) => {
      if (agentFilter !== 'all' && (s.agent || '').toLowerCase() !== agentFilter.toLowerCase()) return false
      if (statusFilter === 'busy' && !s.busy) return false
      if (statusFilter === 'pending' && s.pending_permissions <= 0) return false
      if (q) {
        const hay = `${s.title} ${s.agent ?? ''} ${s.agent_name ?? ''} ${s.git_branch ?? ''} ${s.cwd}`.toLowerCase()
        if (!hay.includes(q)) return false
      }
      return true
    })

    const projMap = new Map<string, { project: AgyProject; synthetic: boolean; sessions: AgySessionSummary[] }>()
    for (const p of server.projects) {
      projMap.set(p.id, { project: p, synthetic: false, sessions: [] })
    }

    for (const s of filteredSessions) {
      let targetKey = s.project_id
      if (!projMap.has(targetKey)) {
        const root = s.git_repo_root || s.cwd
        const existingByPath = Array.from(projMap.values()).find(
          (entry) => entry.project.path === root || entry.project.git_repo_root === root
        )
        if (existingByPath) {
          targetKey = existingByPath.project.id
        } else {
          targetKey = `cwd:${root}`
          if (!projMap.has(targetKey)) {
            const name = root.split(/[/\\]/).filter(Boolean).pop() || root || '工作目录'
            projMap.set(targetKey, {
              project: {
                id: targetKey,
                name,
                path: root,
                managed: false,
                branch: s.git_branch
              },
              synthetic: true,
              sessions: []
            })
          }
        }
      }
      projMap.get(targetKey)!.sessions.push(s)
    }

    const list = Array.from(projMap.values()).filter((entry) => {
      if (!q && agentFilter === 'all' && statusFilter === 'all') return true
      if (entry.sessions.length > 0) return true
      if (q && entry.project.name.toLowerCase().includes(q)) return true
      return false
    })

    for (const entry of list) {
      entry.sessions.sort((a, b) => (b.updated_at || '').localeCompare(a.updated_at || ''))
    }
    return list
  }, [agentFilter, query, server.codingSessions, server.projects, statusFilter])

  if (projectsWithSessions.length === 0) {
    return (
      <div style={{ padding: '24px 12px', textAlign: 'center', color: 'var(--fg4)', fontSize: 12.5 }}>
        暂无 Coding 项目或会话
      </div>
    )
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
      {projectsWithSessions.map(({ project, synthetic, sessions }) => {
        const isCollapsed = Boolean(collapsedProj[project.id])
        const branches = Array.from(new Set(sessions.map((s) => s.git_branch).filter(Boolean) as string[]))
        const hasMultiBranches = branches.length > 1
        const byBranch = Boolean(branchGroupByProj[project.id]) && hasMultiBranches

        // Build Level 2 groups
        const subGroups: { key: string; label: string; isBranch: boolean; agentId?: string; items: AgySessionSummary[] }[] = []
        if (byBranch) {
          const map = new Map<string, AgySessionSummary[]>()
          for (const s of sessions) {
            const br = s.git_branch || 'detached'
            const arr = map.get(br) ?? []
            arr.push(s)
            map.set(br, arr)
          }
          const keys = Array.from(map.keys()).sort((a, b) => {
            const am = a === 'main' || a === 'master' ? 0 : 1
            const bm = b === 'main' || b === 'master' ? 0 : 1
            if (am !== bm) return am - bm
            return a.localeCompare(b)
          })
          for (const br of keys) {
            subGroups.push({ key: `br:${br}`, label: br, isBranch: true, items: map.get(br)! })
          }
        } else {
          const map = new Map<string, AgySessionSummary[]>()
          for (const s of sessions) {
            const ag = s.agent || 'agy'
            const arr = map.get(ag) ?? []
            arr.push(s)
            map.set(ag, arr)
          }
          const keys = Array.from(map.keys()).sort((a, b) => {
            const ia = ORDERED_AGENT_IDS.indexOf(a as (typeof ORDERED_AGENT_IDS)[number])
            const ib = ORDERED_AGENT_IDS.indexOf(b as (typeof ORDERED_AGENT_IDS)[number])
            return (ia === -1 ? 99 : ia) - (ib === -1 ? 99 : ib)
          })
          for (const ag of keys) {
            const first = map.get(ag)![0]
            subGroups.push({
              key: `ag:${ag}`,
              label: agentDisplayName(ag, first?.agent_name),
              isBranch: false,
              agentId: ag,
              items: map.get(ag)!
            })
          }
        }

        return (
          <div key={project.id}>
            <div className="tree-project-row" style={{ paddingRight: 4 }}>
              <button
                type="button"
                style={{
                  border: 0,
                  background: 'transparent',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 6,
                  flex: 1,
                  minWidth: 0,
                  padding: 0,
                  textAlign: 'left'
                }}
                onClick={() => setCollapsedProj((p) => ({ ...p, [project.id]: !p[project.id] }))}
              >
                {isCollapsed ? <ChevronRight size={13} style={{ color: 'var(--fg4)' }} /> : <ChevronDown size={13} style={{ color: 'var(--fg4)' }} />}
                <Folder size={14} style={{ color: 'var(--fg3)', flex: 'none' }} />
                <span style={{ fontWeight: 600, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {project.name}
                </span>
                {!hasMultiBranches && project.branch ? (
                  <span className="chip mono" style={{ height: 17, fontSize: 10, padding: '0 5px' }}>
                    {project.branch}
                  </span>
                ) : null}
                <span style={{ fontSize: 11, color: 'var(--fg4)', marginLeft: 'auto' }}>{sessions.length}</span>
              </button>

              {hasMultiBranches ? (
                <button
                  type="button"
                  className={`chip is-btn ${byBranch ? 'is-on' : ''}`}
                  style={{ height: 19, padding: '0 6px', fontSize: 10.5 }}
                  title="切换按 Git 分支 / Agent 分组"
                  onClick={() => setBranchGroupByProj((m) => ({ ...m, [project.id]: !m[project.id] }))}
                >
                  <GitBranch size={10} />
                  {branches.length}
                </button>
              ) : null}

              {!synthetic ? (
                <button
                  type="button"
                  className="icon-btn"
                  style={{ width: 20, height: 20 }}
                  title="在此项目新建会话"
                  onClick={() => onCreateSession(project.id)}
                >
                  <Plus size={12} />
                </button>
              ) : null}
            </div>

            {!isCollapsed ? (
              <div className="tree-branch-indent">
                {subGroups.map((g) => {
                  const subKey = `${project.id}|${g.key}`
                  const subCollapsed = Boolean(collapsedSub[subKey])
                  return (
                    <div key={subKey}>
                      <div className="tree-group-row" style={{ paddingRight: 4 }}>
                        <button
                          type="button"
                          style={{
                            border: 0,
                            background: 'transparent',
                            display: 'flex',
                            alignItems: 'center',
                            gap: 6,
                            flex: 1,
                            minWidth: 0,
                            padding: 0,
                            textAlign: 'left'
                          }}
                          onClick={() => setCollapsedSub((m) => ({ ...m, [subKey]: !m[subKey] }))}
                        >
                          {g.isBranch ? (
                            <GitBranch
                              size={13}
                              style={{
                                color: g.label === 'main' || g.label === 'master' ? 'var(--accent)' : 'var(--fg3)',
                                flex: 'none'
                              }}
                            />
                          ) : (
                            <AgentIcon id={g.agentId} size={15} />
                          )}
                          <span
                            className={g.isBranch ? 'mono' : undefined}
                            style={{
                              fontSize: 12,
                              color: 'var(--fg2)',
                              overflow: 'hidden',
                              textOverflow: 'ellipsis',
                              whiteSpace: 'nowrap'
                            }}
                          >
                            {g.label}
                          </span>
                          <span style={{ fontSize: 11, color: 'var(--fg4)', marginLeft: 'auto' }}>{g.items.length}</span>
                          {subCollapsed ? (
                            <ChevronRight size={11} style={{ color: 'var(--fg4)' }} />
                          ) : (
                            <ChevronDown size={11} style={{ color: 'var(--fg4)' }} />
                          )}
                        </button>

                        {!g.isBranch && !synthetic ? (
                          <button
                            type="button"
                            className="icon-btn"
                            style={{ width: 19, height: 19 }}
                            title={`使用 ${g.label} 新建会话`}
                            onClick={() => onCreateSession(project.id, g.agentId)}
                          >
                            <Plus size={11} />
                          </button>
                        ) : null}
                      </div>

                      {!subCollapsed ? (
                        <div className="tree-branch-indent">
                          {g.items.map((sess) => {
                            const selKey = `${server.config.id}|${sess.id}`
                            const isSel = selKey === selectedSessionKey
                            return (
                              <button
                                key={sess.id}
                                type="button"
                                className={`tree-session-row ${isSel ? 'is-selected' : ''}`}
                                onClick={() => onSelectSession(sess)}
                                onContextMenu={(ev) => {
                                  ev.preventDefault()
                                  onContextMenuSession(ev.clientX, ev.clientY, sess.id)
                                }}
                              >
                                {sess.busy ? (
                                  <Spinner size={11} />
                                ) : sess.pending_permissions > 0 ? (
                                  <span style={{ width: 7, height: 7, borderRadius: 99, background: 'var(--warn-dot)', flex: 'none' }} />
                                ) : g.isBranch ? (
                                  <AgentIcon id={sess.agent} size={13} />
                                ) : (
                                  <span style={{ width: 5, height: 5, borderRadius: 99, background: 'var(--fg4)', flex: 'none' }} />
                                )}

                                <span
                                  style={{
                                    flex: 1,
                                    minWidth: 0,
                                    overflow: 'hidden',
                                    textOverflow: 'ellipsis',
                                    whiteSpace: 'nowrap'
                                  }}
                                >
                                  {sess.title || '新对话'}
                                </span>

                                {!g.isBranch && hasMultiBranches && sess.git_branch ? (
                                  <span className="chip mono" style={{ height: 16, fontSize: 10, padding: '0 4px' }}>
                                    {sess.git_branch.slice(0, 12)}
                                  </span>
                                ) : null}

                                <span style={{ fontSize: 10.5, color: 'var(--fg4)', flex: 'none' }}>
                                  {formatIsoListTime(sess.updated_at)}
                                </span>
                              </button>
                            )
                          })}
                        </div>
                      ) : null}
                    </div>
                  )
                })}
              </div>
            ) : null}
          </div>
        )
      })}
    </div>
  )
}

function SidebarOptionsPopover({
  anchorRect,
  mode,
  botFilter,
  onBotFilter,
  groupedByPinned,
  onGroupedByPinned,
  codingAgentFilter,
  onCodingAgentFilter,
  codingStatusFilter,
  onCodingStatusFilter,
  server,
  onRefreshQuota,
  onClose
}: {
  anchorRect: DOMRect
  mode: 'bot' | 'coding'
  botFilter: BotFilter
  onBotFilter: (f: BotFilter) => void
  groupedByPinned: boolean
  onGroupedByPinned: (v: boolean) => void
  codingAgentFilter: string
  onCodingAgentFilter: (a: string) => void
  codingStatusFilter: CodingStatusFilter
  onCodingStatusFilter: (s: CodingStatusFilter) => void
  server: ServerRuntime | null
  onRefreshQuota: () => void
  onClose: () => void
}) {
  const quotas = useMemo(() => filterUsableQuotas(server?.usageItems ?? []), [server?.usageItems])
  const availableAgents = useMemo(() => {
    const ids = new Set<string>()
    for (const a of server?.agyStatus?.agents ?? []) {
      if (a.installed) ids.add(a.id)
    }
    for (const s of server?.codingSessions ?? []) {
      if (s.agent) ids.add(s.agent)
    }
    return Array.from(ids)
  }, [server?.agyStatus?.agents, server?.codingSessions])

  return (
    <>
      <div style={{ position: 'fixed', inset: 0, zIndex: 199 }} onClick={onClose} />
      <div
        className="popover-panel"
        style={{
          left: Math.min(anchorRect.left, window.innerWidth - 280),
          top: anchorRect.bottom + 6,
          width: 268,
          padding: 12,
          display: 'flex',
          flexDirection: 'column',
          gap: 12
        }}
      >
        {mode === 'bot' ? (
          <>
            <div>
              <div className="field-label">筛选对话</div>
              <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                {(
                  [
                    ['all', '全部对话'],
                    ['unread', '仅看未读'],
                    ['working', '运行中']
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    className={`chip is-btn ${botFilter === id ? 'is-on' : ''}`}
                    onClick={() => onBotFilter(id)}
                  >
                    {label}
                  </button>
                ))}
              </div>
            </div>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <span style={{ fontSize: 12.5 }}>按置顶分组</span>
              <MonochromeSwitch checked={groupedByPinned} onChange={onGroupedByPinned} />
            </div>
          </>
        ) : (
          <>
            <div>
              <div className="field-label">Agent</div>
              <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap' }}>
                <button
                  type="button"
                  className={`chip is-btn ${codingAgentFilter === 'all' ? 'is-on' : ''}`}
                  onClick={() => onCodingAgentFilter('all')}
                >
                  全部 Agent
                </button>
                {availableAgents.map((id) => (
                  <button
                    key={id}
                    type="button"
                    className={`chip is-btn ${codingAgentFilter === id ? 'is-on' : ''}`}
                    onClick={() => onCodingAgentFilter(id)}
                  >
                    <AgentIcon id={id} size={12} />
                    {agentDisplayName(id)}
                  </button>
                ))}
              </div>
            </div>
            <div>
              <div className="field-label">会话状态</div>
              <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                {(
                  [
                    ['all', '全部对话'],
                    ['busy', '运行中'],
                    ['pending', '待确认']
                  ] as const
                ).map(([id, label]) => (
                  <button
                    key={id}
                    type="button"
                    className={`chip is-btn ${codingStatusFilter === id ? 'is-on' : ''}`}
                    onClick={() => onCodingStatusFilter(id)}
                  >
                    {label}
                  </button>
                ))}
              </div>
            </div>
          </>
        )}

        <div style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
            <span style={{ fontSize: 12, fontWeight: 600, color: 'var(--fg2)' }}>剩余额度</span>
            <button type="button" className="icon-btn" style={{ width: 22, height: 22 }} onClick={onRefreshQuota} title="刷新额度">
              <RefreshCw size={12} />
            </button>
          </div>
          {quotas.length === 0 ? (
            <div style={{ fontSize: 11.5, color: 'var(--fg4)' }}>暂无可显示的官方 CLI 额度数据</div>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              {quotas.map((q) => (
                <div key={q.id} style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <AgentIcon id={q.id} size={16} />
                  <span style={{ flex: 1, fontSize: 12.5, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                    {q.name}
                  </span>
                  {q.windows && q.windows.length > 0 ? (
                    <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                      {q.windows.slice(0, 2).map((w) => (
                        <div key={w.id} style={{ display: 'flex', alignItems: 'center', gap: 4 }} title={`${w.label}: 剩余 ${w.remaining_pct}%`}>
                          <QuotaRing pct={w.remaining_pct} size={13} />
                          <span className="mono" style={{ fontSize: 11, color: 'var(--fg3)' }}>
                            {Math.round(w.remaining_pct)}%
                          </span>
                        </div>
                      ))}
                    </div>
                  ) : (
                    <span style={{ fontSize: 11.5, color: q.healthy ? 'var(--ok)' : 'var(--warn)' }}>
                      {q.used_text || (q.healthy ? '正常' : '冷却中')}
                    </span>
                  )}
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </>
  )
}

function HostSwitcherPopover({
  anchorRect,
  servers,
  activeServer,
  onSelectServer,
  onScanLocal,
  onAddServer,
  onRefreshActive,
  onRelogin,
  onCLIAuth,
  onProxyGateway,
  onServerSettings,
  onClose
}: {
  anchorRect: DOMRect
  servers: ServerRuntime[]
  activeServer: ServerRuntime | null
  onSelectServer: (id: string) => void
  onScanLocal: () => void
  onAddServer: () => void
  onRefreshActive: () => void
  onRelogin: () => void
  onCLIAuth: () => void
  onProxyGateway: () => void
  onServerSettings: () => void
  onClose: () => void
}) {
  const statusTag = (s: ServerRuntime) => {
    const mode = s.config.tunnelURI ? 'E2EE' : s.config.isLocalHost ? '本机' : '直连'
    const st =
      s.status.kind === 'online'
        ? '在线'
        : s.status.kind === 'needsLogin'
          ? '需登录'
          : s.status.kind === 'connecting'
            ? '连接中'
            : '离线'
    return `${mode} · ${st}`
  }

  return (
    <>
      <div style={{ position: 'fixed', inset: 0, zIndex: 199 }} onClick={onClose} />
      <div
        className="popover-panel menu-list"
        style={{
          left: anchorRect.left,
          bottom: window.innerHeight - anchorRect.top + 6,
          width: Math.max(246, anchorRect.width)
        }}
      >
        <div className="menu-label">切换机器 / 服务</div>
        {servers.map((s) => {
          const isCur = s.config.id === activeServer?.config.id
          return (
            <button key={s.config.id} type="button" className="menu-item" onClick={() => onSelectServer(s.config.id)}>
              <StatusDot status={s.status} />
              <span style={{ flex: 1, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                {s.config.name}
                <span style={{ color: 'var(--fg4)', fontSize: 11, marginLeft: 6 }}>({statusTag(s)})</span>
              </span>
              {isCur ? <Check size={13} /> : null}
            </button>
          )
        })}

        <div className="menu-sep" />
        <button type="button" className="menu-item" onClick={onScanLocal}>
          <Radar size={13} />
          扫描本机 Frog Bot
        </button>
        <button type="button" className="menu-item" onClick={onAddServer}>
          <Plus size={13} />
          添加主机 / 粘贴连接码…
        </button>

        {activeServer ? (
          <>
            <div className="menu-sep" />
            <button type="button" className="menu-item" onClick={onRefreshActive}>
              <RefreshCw size={13} />
              刷新当前主机
            </button>
            {activeServer.authEnabled && !activeServer.config.tunnelURI ? (
              <button type="button" className="menu-item" onClick={onRelogin}>
                <KeyRound size={13} />
                重新登录…
              </button>
            ) : null}
            <button type="button" className="menu-item" onClick={onCLIAuth}>
              <KeyRound size={13} />
              官方 CLI 账号登录…
            </button>
            <button type="button" className="menu-item" onClick={onProxyGateway}>
              <Network size={13} />
              前置 Bot 账号反代网关…
            </button>
            <button type="button" className="menu-item" onClick={onServerSettings}>
              <Settings size={13} />
              当前主机设置…
            </button>
          </>
        ) : null}
      </div>
    </>
  )
}
