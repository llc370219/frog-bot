import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react'
import {
  botRefKey,
  parseBotRefKey,
  type AgyProject,
  type AgySessionSummary,
  type AgyStatus,
  type AppPreferences,
  type BotRef,
  type BotRoute,
  type BotWorkspaceConfig,
  type CodingSelection,
  type DeviceGroup,
  type GatewayFrame,
  type LocalHostDiscovery,
  type RelayConfigState,
  type RightBotTab,
  type RightCodingTab,
  type ServerConfig,
  type ServerStatus,
  type UsageSummaryItem,
  type V2ApprovalCard,
  type V2CLITask,
  type V2MeshPeer,
  type V2VerifySession,
  type WorkspaceMode
} from '@shared/types'
import { api, ApiError, setUnauthorizedHandler } from './api'
import { BotSession, type BotSessionSnapshot, type NewsKind } from './botSession'
import { CodingSession, type CodingSessionSnapshot } from './codingSession'

export interface V2ServerState {
  connected: boolean
  nodeId: string
  approvals: V2ApprovalCard[]
  verifications: V2VerifySession[]
  verifyFrames: Record<string, string> // sessionId -> data URL or base64 JPEG
  cliTasks: V2CLITask[]
  cliLogs: Record<string, string>
  peers: V2MeshPeer[]
}

export interface ServerRuntime {
  config: ServerConfig
  status: ServerStatus
  devices: DeviceGroup[]
  authEnabled: boolean
  agyStatus: AgyStatus | null
  projects: AgyProject[]
  codingSessions: AgySessionSummary[]
  workspaceConfigs: Record<string, BotWorkspaceConfig>
  usageItems: UsageSummaryItem[]
  v2: V2ServerState
}

export type ActiveModal =
  | null
  | { kind: 'addServer' }
  | { kind: 'login'; serverId: string }
  | { kind: 'editServer'; serverId: string }
  | { kind: 'newBot'; serverId: string; device: string }
  | { kind: 'editBot'; ref: BotRef }
  | { kind: 'cliAuth'; serverId: string }
  | { kind: 'proxyGateway'; serverId: string }
  | { kind: 'newProject'; serverId: string }
  | { kind: 'settings'; serverId?: string; tab?: string }

type NavEntry =
  | { kind: 'bot'; ref: BotRef; route: BotRoute }
  | { kind: 'coding'; sel: CodingSelection }

const EMPTY_V2: V2ServerState = {
  connected: false,
  nodeId: '',
  approvals: [],
  verifications: [],
  verifyFrames: {},
  cliTasks: [],
  cliLogs: {},
  peers: []
}

const DEFAULT_PREFS: AppPreferences = {
  keepRunning: true,
  openAtLogin: false,
  appearance: 'system',
  notifyApproval: true,
  notifyTask: true,
  notifyReply: true,
  dockBadge: true,
  leftWidth: 310,
  rightWidth: 368,
  goalsRatio: 0.42,
  leftSidebarVisible: true,
  rightSidebarVisible: true,
  groupedByPinned: true,
  pinnedBots: [],
  workspaceMode: 'bot',
  activeServerID: null,
  selectionKey: null
}

export interface AppContextValue {
  loaded: boolean
  servers: ServerRuntime[]
  prefs: AppPreferences
  resolvedTheme: 'dark' | 'light'
  relay: RelayConfigState
  workspaceMode: WorkspaceMode
  activeServerId: string | null
  activeServer: ServerRuntime | null
  selection: BotRef | null
  botRoute: BotRoute
  codingSelection: CodingSelection | null
  rightBotTab: RightBotTab
  rightCodingTab: RightCodingTab
  unread: Record<string, number>
  totalUnread: number
  detectedLocal: LocalHostDiscovery | null
  scanningLocal: boolean
  localScanMessage: string | null
  modal: ActiveModal
  canGoBack: boolean
  canGoForward: boolean

  // Session accessors
  getBotSession: (ref: BotRef) => BotSession
  getCodingSession: (serverId: string, projectId: string, sessionId: string) => CodingSession
  sessionsVersion: number

  // Actions
  setModal: (m: ActiveModal) => void
  setWorkspaceMode: (m: WorkspaceMode) => void
  setActiveServerId: (id: string) => void
  selectBot: (ref: BotRef, route?: BotRoute) => void
  setBotRoute: (route: BotRoute) => void
  selectCoding: (sel: CodingSelection) => void
  setRightBotTab: (t: RightBotTab) => void
  setRightCodingTab: (t: RightCodingTab) => void
  goBack: () => void
  goForward: () => void
  updatePrefs: (patch: Partial<AppPreferences>) => void
  togglePinBot: (ref: BotRef) => void
  scanLocalNow: (silent?: boolean) => Promise<LocalHostDiscovery | null>
  dismissLocalScanMessage: () => void

  // Server CRUD & Refresh
  addServer: (cfg: ServerConfig, password?: string) => Promise<void>
  updateServer: (cfg: ServerConfig) => Promise<void>
  removeServer: (serverId: string) => Promise<void>
  loginServer: (serverId: string, username: string, password: string) => Promise<void>
  logoutServer: (serverId: string) => Promise<void>
  refreshServer: (serverId: string) => Promise<void>
  refreshAllServers: () => Promise<void>
  refreshCodingStore: (serverId: string) => Promise<void>
  refreshUsageSummary: (serverId: string) => Promise<void>
  refreshWorkspaceConfigs: (serverId: string) => Promise<void>
  refreshV2Status: (serverId: string) => Promise<void>
  sendV2Frame: (serverId: string, frame: GatewayFrame) => Promise<void>

  // Relay actions
  setRelayEnabled: (on: boolean) => Promise<void>
  setRelayServer: (serverId: string, on: boolean) => Promise<void>
  setRelayBot: (serverId: string, botId: string, on: boolean) => Promise<void>
}

const AppContext = createContext<AppContextValue | null>(null)

export function AppProvider({ children }: { children: React.ReactNode }) {
  const [loaded, setLoaded] = useState(false)
  const [servers, setServers] = useState<ServerRuntime[]>([])
  const [prefs, setPrefs] = useState<AppPreferences>(DEFAULT_PREFS)
  const [systemDark, setSystemDark] = useState(() =>
    typeof window !== 'undefined' && window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)').matches : true
  )
  const [relay, setRelay] = useState<RelayConfigState>({
    enabled: false,
    offServers: [],
    offBots: [],
    states: {}
  })
  const [selection, setSelection] = useState<BotRef | null>(null)
  const [botRoute, setBotRouteState] = useState<BotRoute>('chat')
  const [codingSelection, setCodingSelection] = useState<CodingSelection | null>(null)
  const [rightBotTab, setRightBotTab] = useState<RightBotTab>('schedule')
  const [rightCodingTab, setRightCodingTab] = useState<RightCodingTab>('fileTree')
  const [unread, setUnread] = useState<Record<string, number>>({})
  const [detectedLocal, setDetectedLocal] = useState<LocalHostDiscovery | null>(null)
  const [scanningLocal, setScanningLocal] = useState(false)
  const [localScanMessage, setLocalScanMessage] = useState<string | null>(null)
  const [modal, setModal] = useState<ActiveModal>(null)
  const [sessionsVersion, setSessionsVersion] = useState(0)

  const navHistoryRef = useRef<NavEntry[]>([])
  const navCursorRef = useRef(-1)
  const [, setNavTick] = useState(0)

  const botSessionsRef = useRef(new Map<string, BotSession>())
  const codingSessionsRef = useRef(new Map<string, CodingSession>())
  const serversRef = useRef<ServerRuntime[]>([])
  const prefsRef = useRef<AppPreferences>(DEFAULT_PREFS)
  const selectionRef = useRef<BotRef | null>(null)
  const botRouteRef = useRef<BotRoute>('chat')
  const workspaceModeRef = useRef<WorkspaceMode>('bot')

  serversRef.current = servers
  prefsRef.current = prefs
  selectionRef.current = selection
  botRouteRef.current = botRoute
  workspaceModeRef.current = prefs.workspaceMode

  // Watch OS color scheme
  useEffect(() => {
    const mq = window.matchMedia('(prefers-color-scheme: dark)')
    const listener = (e: MediaQueryListEvent) => setSystemDark(e.matches)
    mq.addEventListener('change', listener)
    return () => mq.removeEventListener('change', listener)
  }, [])

  const resolvedTheme: 'dark' | 'light' =
    prefs.appearance === 'system' ? (systemDark ? 'dark' : 'light') : prefs.appearance

  const updatePrefs = useCallback((patch: Partial<AppPreferences>) => {
    setPrefs((prev) => {
      const next = { ...prev, ...patch }
      prefsRef.current = next
      return next
    })
    void window.frog.state.savePrefs(patch)
  }, [])

  const markServerNeedsLogin = useCallback((serverId: string) => {
    setServers((prev) =>
      prev.map((s) => (s.config.id === serverId ? { ...s, status: { kind: 'needsLogin' } } : s))
    )
    // Stop streams for that server
    for (const [k, sess] of botSessionsRef.current) {
      if (sess.ref.server === serverId) {
        sess.stop()
        botSessionsRef.current.delete(k)
      }
    }
    for (const [k, sess] of codingSessionsRef.current) {
      if (sess.serverId === serverId) {
        sess.stop()
        codingSessionsRef.current.delete(k)
      }
    }
    void window.frog.gateway.disconnect(serverId)
  }, [])

  useEffect(() => {
    setUnauthorizedHandler(markServerNeedsLogin)
  }, [markServerNeedsLogin])

  const handleBotNews = useCallback((ref: BotRef, text: string, kind: NewsKind) => {
    const key = botRefKey(ref)
    const curSel = selectionRef.current
    const isViewing =
      workspaceModeRef.current === 'bot' &&
      botRouteRef.current === 'chat' &&
      curSel &&
      botRefKey(curSel) === key &&
      document.hasFocus()

    if (!isViewing) {
      setUnread((prev) => ({ ...prev, [key]: (prev[key] ?? 0) + 1 }))
    }

    const p = prefsRef.current
    const shouldNotify =
      !document.hasFocus() &&
      ((kind === 'approval' && p.notifyApproval) ||
        (kind === 'task' && p.notifyTask) ||
        (kind === 'reply' && p.notifyReply))
    if (shouldNotify) {
      const srv = serversRef.current.find((s) => s.config.id === ref.server)
      const botName =
        srv?.devices.find((d) => d.id === ref.device)?.bots.find((b) => b.id === ref.bot)?.name ?? ref.bot
      void window.frog.windowControls.showNotification(botName, text.slice(0, 140))
    }
  }, [])

  const getBotSession = useCallback(
    (ref: BotRef): BotSession => {
      const key = botRefKey(ref)
      let existing = botSessionsRef.current.get(key)
      if (!existing) {
        existing = new BotSession(ref, {
          onNews: handleBotNews,
          onUnauthorized: markServerNeedsLogin
        })
        existing.subscribe(() => setSessionsVersion((v) => v + 1))
        botSessionsRef.current.set(key, existing)
        // Cap open streams to 48
        if (botSessionsRef.current.size > 48) {
          const curKey = selectionRef.current ? botRefKey(selectionRef.current) : ''
          for (const [k, s] of botSessionsRef.current) {
            if (k !== curKey && k !== key) {
              s.stop()
              botSessionsRef.current.delete(k)
              break
            }
          }
        }
        existing.start()
      }
      return existing
    },
    [handleBotNews, markServerNeedsLogin]
  )

  const getCodingSession = useCallback(
    (serverId: string, projectId: string, sessionId: string): CodingSession => {
      const key = `${serverId}|${sessionId}`
      let existing = codingSessionsRef.current.get(key)
      if (!existing) {
        existing = new CodingSession(serverId, projectId, sessionId, markServerNeedsLogin)
        existing.subscribe(() => setSessionsVersion((v) => v + 1))
        codingSessionsRef.current.set(key, existing)
        existing.start()
      }
      return existing
    },
    [markServerNeedsLogin]
  )

  // Listen to SSE stream events from Electron main
  useEffect(() => {
    const offStream = window.frog.stream.onEvent((ev) => {
      if (ev.streamId.startsWith('bot:')) {
        const key = ev.streamId.slice(4)
        botSessionsRef.current.get(key)?.handleStreamEvent(ev)
      } else if (ev.streamId.startsWith('agy:')) {
        const key = ev.streamId.slice(4)
        codingSessionsRef.current.get(key)?.handleStreamEvent(ev)
      }
    })

    const offRelay = window.frog.relay.onStateChange((state) => {
      setRelay(state)
    })

    const offGateway = window.frog.gateway.onEvent((ev) => {
      setServers((prev) =>
        prev.map((srv) => {
          if (srv.config.id !== ev.serverId) return srv
          const v2 = { ...srv.v2 }
          if (ev.kind === 'connected') {
            v2.connected = true
          } else if (ev.kind === 'disconnected') {
            v2.connected = false
          } else if (ev.kind === 'frame' && ev.frame) {
            const f = ev.frame
            const p = (f.payload && typeof f.payload === 'object' ? f.payload : {}) as Record<string, unknown>
            switch (f.type) {
              case 'hello':
                if (typeof p.node_id === 'string') v2.nodeId = p.node_id
                if (Array.isArray(p.pending_approvals)) v2.approvals = p.pending_approvals as V2ApprovalCard[]
                if (Array.isArray(p.pending_verifications)) v2.verifications = p.pending_verifications as V2VerifySession[]
                break
              case 'approval.pending': {
                const card = p as unknown as V2ApprovalCard
                if (card.id) {
                  v2.approvals = [...v2.approvals.filter((a) => a.id !== card.id), card]
                  if (!document.hasFocus() && prefsRef.current.notifyApproval) {
                    void window.frog.windowControls.showNotification('V2 安全审批', card.summary || card.action)
                  }
                }
                break
              }
              case 'verify.waiting': {
                const vs = p as unknown as V2VerifySession
                if (vs.id) {
                  if (vs.status === 'CANCELLED' || vs.status === 'COMPLETED') {
                    v2.verifications = v2.verifications.filter((v) => v.id !== vs.id)
                  } else {
                    v2.verifications = [...v2.verifications.filter((v) => v.id !== vs.id), vs]
                  }
                }
                break
              }
              case 'verify.frame': {
                const sid = String(p.session_id ?? v2.verifications[0]?.id ?? '')
                const b64 = String(p.data_base64 ?? '')
                if (sid && b64) {
                  v2.verifyFrames = { ...v2.verifyFrames, [sid]: `data:image/jpeg;base64,${b64}` }
                }
                break
              }
              case 'cli.log.snapshot': {
                const tid = String(p.task_id ?? '')
                if (tid) {
                  v2.cliLogs = { ...v2.cliLogs, [tid]: String(p.content ?? '') }
                }
                break
              }
              case 'cli.log.chunk': {
                const tid = String(p.task_id ?? '')
                if (tid) {
                  const prevLog = v2.cliLogs[tid] ?? ''
                  v2.cliLogs = { ...v2.cliLogs, [tid]: (prevLog + String(p.chunk ?? '')).slice(-60_000) }
                }
                break
              }
            }
          }
          return { ...srv, v2 }
        })
      )
    })

    return () => {
      offStream()
      offRelay()
      offGateway()
    }
  }, [])

  // Sync taskbar unread badge
  const totalUnread = useMemo(() => Object.values(unread).reduce((a, b) => a + b, 0), [unread])
  useEffect(() => {
    void window.frog.windowControls.setBadgeCount(prefs.dockBadge ? totalUnread : 0)
  }, [totalUnread, prefs.dockBadge])

  // Clear unread on window focus
  useEffect(() => {
    const onFocus = () => {
      if (workspaceModeRef.current === 'bot' && botRouteRef.current === 'chat' && selectionRef.current) {
        const k = botRefKey(selectionRef.current)
        setUnread((prev) => {
          if (!prev[k]) return prev
          const next = { ...prev }
          delete next[k]
          return next
        })
      }
      // Inform connected V2 gateways about foreground presence
      for (const s of serversRef.current) {
        if (s.v2.connected) {
          void window.frog.gateway.send(s.config.id, { type: 'presence', payload: { foreground: true } })
        }
      }
    }
    window.addEventListener('focus', onFocus)
    return () => window.removeEventListener('focus', onFocus)
  }, [])

  const refreshV2Status = useCallback(async (serverId: string) => {
    try {
      const st = await api.getV2Status(serverId)
      setServers((prev) =>
        prev.map((s) =>
          s.config.id === serverId
            ? {
                ...s,
                v2: {
                  ...s.v2,
                  nodeId: st.node_id ?? s.v2.nodeId,
                  approvals: Array.isArray(st.pending_approvals) ? st.pending_approvals : [],
                  verifications: Array.isArray(st.pending_verifications) ? st.pending_verifications : [],
                  cliTasks: Array.isArray(st.cli_tasks) ? st.cli_tasks : [],
                  peers: Array.isArray(st.peers) ? st.peers : []
                }
              }
            : s
        )
      )
    } catch {
      // V2 optional on older servers
    }
  }, [])

  const refreshCodingStore = useCallback(async (serverId: string) => {
    try {
      const [agyStatus, projects, codingSessions] = await Promise.all([
        api.getAgyStatus(serverId).catch(() => null),
        api.getAgyProjects(serverId).catch(() => []),
        api.getAgySessions(serverId, 'all').catch(() => [])
      ])
      setServers((prev) =>
        prev.map((s) =>
          s.config.id === serverId
            ? { ...s, agyStatus, projects, codingSessions }
            : s
        )
      )
    } catch {
      // ignore
    }
  }, [])

  const refreshUsageSummary = useCallback(async (serverId: string) => {
    const res = await api.getUsageSummary(serverId)
    setServers((prev) =>
      prev.map((s) => (s.config.id === serverId ? { ...s, usageItems: res.items } : s))
    )
  }, [])

  const refreshWorkspaceConfigs = useCallback(async (serverId: string) => {
    const configs = await api.getAllWorkspaceConfigs(serverId)
    setServers((prev) =>
      prev.map((s) => (s.config.id === serverId ? { ...s, workspaceConfigs: configs } : s))
    )
  }, [])

  const refreshServer = useCallback(
    async (serverId: string) => {
      const srv = serversRef.current.find((s) => s.config.id === serverId)
      if (!srv) return

      try {
        const auth = await api.getAuthMe(serverId)
        const authEnabled = Boolean(auth.enabled)
        if (authEnabled && auth.authenticated === false && !srv.config.tunnelURI) {
          setServers((prev) =>
            prev.map((s) =>
              s.config.id === serverId ? { ...s, authEnabled, status: { kind: 'needsLogin' } } : s
            )
          )
          return
        }

        const devices = await api.getDevices(serverId)
        setServers((prev) =>
          prev.map((s) =>
            s.config.id === serverId
              ? { ...s, authEnabled, devices, status: { kind: 'online' } }
              : s
          )
        )

        // Start SSE sessions for local bots & selected bots
        for (const dev of devices) {
          for (const bot of dev.bots) {
            if (dev.id === 'local') {
              getBotSession({ server: serverId, device: dev.id, bot: bot.id })
            }
          }
        }

        // Auto-select first bot if none selected
        if (!selectionRef.current && devices.length > 0) {
          const firstDev = devices.find((d) => d.id === 'local' && d.bots.length > 0) ?? devices.find((d) => d.bots.length > 0)
          if (firstDev && firstDev.bots[0]) {
            const nextRef: BotRef = { server: serverId, device: firstDev.id, bot: firstDev.bots[0].id }
            setSelection(nextRef)
            updatePrefs({ selectionKey: botRefKey(nextRef), activeServerID: serverId })
          }
        }

        // Connect V2 gateway & hydrate lightweight metadata only (avoid spawning host CLI/git probes on every connect/poll)
        void window.frog.gateway.connect(serverId)
        void refreshV2Status(serverId)
        void refreshWorkspaceConfigs(serverId)
        if (workspaceModeRef.current === 'coding') {
          void refreshCodingStore(serverId)
        }
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          markServerNeedsLogin(serverId)
          return
        }
        const msg = err instanceof Error ? err.message : String(err)
        setServers((prev) =>
          prev.map((s) =>
            s.config.id === serverId ? { ...s, status: { kind: 'offline', error: msg } } : s
          )
        )
      }
    },
    [getBotSession, markServerNeedsLogin, refreshCodingStore, refreshUsageSummary, refreshV2Status, refreshWorkspaceConfigs, updatePrefs]
  )

  const refreshAllServers = useCallback(async () => {
    await Promise.all(serversRef.current.map((s) => refreshServer(s.config.id)))
  }, [refreshServer])

  // Sync cross-server relay topology whenever servers/devices change
  useEffect(() => {
    if (!loaded) return
    const topo = servers.map((s) => ({
      id: s.config.id,
      name: s.config.name,
      online: s.status.kind === 'online',
      localBots: (s.devices.find((d) => d.id === 'local')?.bots ?? []).map((b) => ({ id: b.id, name: b.name }))
    }))
    void window.frog.relay.updateTopology(topo)
  }, [loaded, servers])

  const scanLocalNow = useCallback(async (silent = false) => {
    setScanningLocal(true)
    if (!silent) setLocalScanMessage(null)
    try {
      const found = await window.frog.state.discoverLocal()
      setDetectedLocal(found)
      if (!silent) {
        setLocalScanMessage(
          found
            ? `已发现本机 Frog Bot（端口 ${found.port}${found.version ? ` · ${found.version}` : ''}）`
            : '未在本机 8080-8089 端口发现运行中的 Frog Bot'
        )
      }
      return found
    } finally {
      setScanningLocal(false)
    }
  }, [])

  // Initial load
  useEffect(() => {
    let mounted = true
    ;(async () => {
      const data = await window.frog.state.load()
      if (!mounted) return
      const initialServers: ServerRuntime[] = data.servers.map((cfg) => ({
        config: cfg,
        status: { kind: 'connecting' },
        devices: [],
        authEnabled: !cfg.tunnelURI,
        agyStatus: null,
        projects: [],
        codingSessions: [],
        workspaceConfigs: {},
        usageItems: [],
        v2: { ...EMPTY_V2 }
      }))
      setServers(initialServers)
      serversRef.current = initialServers
      setPrefs(data.prefs)
      prefsRef.current = data.prefs
      setRelay(data.relay)
      if (data.prefs.selectionKey) {
        const parsed = parseBotRefKey(data.prefs.selectionKey)
        if (parsed && initialServers.some((s) => s.config.id === parsed.server)) {
          setSelection(parsed)
          selectionRef.current = parsed
        }
      }
      setLoaded(true)

      for (const s of initialServers) {
        void refreshServer(s.config.id)
      }
      void scanLocalNow(true)
    })()

    // Periodic host poll every 30s
    const poll = setInterval(() => {
      for (const s of serversRef.current) {
        if (s.status.kind === 'online' || s.status.kind === 'offline') {
          void refreshServer(s.config.id)
        }
      }
    }, 30_000)

    return () => {
      mounted = false
      clearInterval(poll)
    }
  }, [refreshServer, scanLocalNow])

  const pushNav = useCallback((entry: NavEntry) => {
    const hist = navHistoryRef.current.slice(0, navCursorRef.current + 1)
    const last = hist[hist.length - 1]
    if (last && JSON.stringify(last) === JSON.stringify(entry)) return
    hist.push(entry)
    if (hist.length > 60) hist.shift()
    navHistoryRef.current = hist
    navCursorRef.current = hist.length - 1
    setNavTick((t) => t + 1)
  }, [])

  const selectBot = useCallback(
    (ref: BotRef, route: BotRoute = 'chat') => {
      setSelection(ref)
      setBotRouteState(route)
      const key = botRefKey(ref)
      setUnread((prev) => {
        if (!prev[key]) return prev
        const next = { ...prev }
        delete next[key]
        return next
      })
      updatePrefs({ workspaceMode: 'bot', activeServerID: ref.server, selectionKey: key })
      getBotSession(ref)
      pushNav({ kind: 'bot', ref, route })
    },
    [getBotSession, pushNav, updatePrefs]
  )

  const setBotRoute = useCallback(
    (route: BotRoute) => {
      setBotRouteState(route)
      if (selectionRef.current) {
        pushNav({ kind: 'bot', ref: selectionRef.current, route })
      }
    },
    [pushNav]
  )

  const selectCoding = useCallback(
    (sel: CodingSelection) => {
      setCodingSelection(sel)
      updatePrefs({ workspaceMode: 'coding', activeServerID: sel.server })
      getCodingSession(sel.server, sel.projectID, sel.sessionID)
      pushNav({ kind: 'coding', sel })
    },
    [getCodingSession, pushNav, updatePrefs]
  )

  const setWorkspaceMode = useCallback(
    (mode: WorkspaceMode) => {
      updatePrefs({ workspaceMode: mode })
      if (mode === 'coding') {
        const cur = serversRef.current.find((s) => s.config.id === prefsRef.current.activeServerID) ?? serversRef.current.find((s) => s.status.kind === 'online')
        if (cur && cur.status.kind === 'online' && !cur.agyStatus) {
          void refreshCodingStore(cur.config.id)
        }
      }
    },
    [refreshCodingStore, updatePrefs]
  )

  const setActiveServerId = useCallback(
    (id: string) => {
      updatePrefs({ activeServerID: id })
      const srv = serversRef.current.find((s) => s.config.id === id)
      if (srv && srv.status.kind === 'online') {
        const firstDev = srv.devices.find((d) => d.id === 'local' && d.bots.length > 0) ?? srv.devices.find((d) => d.bots.length > 0)
        if (firstDev?.bots[0] && (!selectionRef.current || selectionRef.current.server !== id)) {
          selectBot({ server: id, device: firstDev.id, bot: firstDev.bots[0].id })
        }
      }
    },
    [selectBot, updatePrefs]
  )

  const goBack = useCallback(() => {
    if (navCursorRef.current <= 0) return
    navCursorRef.current -= 1
    const entry = navHistoryRef.current[navCursorRef.current]
    if (entry.kind === 'bot') {
      setSelection(entry.ref)
      setBotRouteState(entry.route)
      updatePrefs({ workspaceMode: 'bot', activeServerID: entry.ref.server })
    } else {
      setCodingSelection(entry.sel)
      updatePrefs({ workspaceMode: 'coding', activeServerID: entry.sel.server })
    }
    setNavTick((t) => t + 1)
  }, [updatePrefs])

  const goForward = useCallback(() => {
    if (navCursorRef.current >= navHistoryRef.current.length - 1) return
    navCursorRef.current += 1
    const entry = navHistoryRef.current[navCursorRef.current]
    if (entry.kind === 'bot') {
      setSelection(entry.ref)
      setBotRouteState(entry.route)
      updatePrefs({ workspaceMode: 'bot', activeServerID: entry.ref.server })
    } else {
      setCodingSelection(entry.sel)
      updatePrefs({ workspaceMode: 'coding', activeServerID: entry.sel.server })
    }
    setNavTick((t) => t + 1)
  }, [updatePrefs])

  const togglePinBot = useCallback(
    (ref: BotRef) => {
      const k = botRefKey(ref)
      const list = new Set(prefsRef.current.pinnedBots)
      if (list.has(k)) list.delete(k)
      else list.add(k)
      updatePrefs({ pinnedBots: Array.from(list) })
    },
    [updatePrefs]
  )

  const persistServersList = useCallback((list: ServerRuntime[]) => {
    void window.frog.state.saveServers(list.map((s) => s.config))
  }, [])

  const addServer = useCallback(
    async (cfg: ServerConfig, password?: string) => {
      const runtime: ServerRuntime = {
        config: cfg,
        status: { kind: 'connecting' },
        devices: [],
        authEnabled: !cfg.tunnelURI,
        agyStatus: null,
        projects: [],
        codingSessions: [],
        workspaceConfigs: {},
        usageItems: [],
        v2: { ...EMPTY_V2 }
      }
      const next = [...serversRef.current, runtime]
      setServers(next)
      serversRef.current = next
      persistServersList(next)
      updatePrefs({ activeServerID: cfg.id })

      if (!cfg.tunnelURI && password) {
        await api.login(cfg.id, cfg.username || 'admin', password)
      }
      await refreshServer(cfg.id)
    },
    [persistServersList, refreshServer, updatePrefs]
  )

  const updateServer = useCallback(
    async (cfg: ServerConfig) => {
      const next = serversRef.current.map((s) => (s.config.id === cfg.id ? { ...s, config: cfg } : s))
      setServers(next)
      serversRef.current = next
      persistServersList(next)
      await window.frog.net.resetTunnel(cfg.id)
      await refreshServer(cfg.id)
    },
    [persistServersList, refreshServer]
  )

  const removeServer = useCallback(
    async (serverId: string) => {
      for (const [k, sess] of botSessionsRef.current) {
        if (sess.ref.server === serverId) {
          sess.stop()
          botSessionsRef.current.delete(k)
        }
      }
      for (const [k, sess] of codingSessionsRef.current) {
        if (sess.serverId === serverId) {
          sess.stop()
          codingSessionsRef.current.delete(k)
        }
      }
      void window.frog.gateway.disconnect(serverId)
      void window.frog.net.resetTunnel(serverId)
      void window.frog.state.clearSession(serverId)

      const next = serversRef.current.filter((s) => s.config.id !== serverId)
      setServers(next)
      serversRef.current = next
      persistServersList(next)

      if (selectionRef.current?.server === serverId) {
        setSelection(null)
      }
      if (prefsRef.current.activeServerID === serverId) {
        updatePrefs({ activeServerID: next[0]?.config.id ?? null })
      }
    },
    [persistServersList, updatePrefs]
  )

  const loginServer = useCallback(
    async (serverId: string, username: string, password: string) => {
      await api.login(serverId, username, password)
      const next = serversRef.current.map((s) =>
        s.config.id === serverId ? { ...s, config: { ...s.config, username } } : s
      )
      setServers(next)
      serversRef.current = next
      persistServersList(next)
      await refreshServer(serverId)
    },
    [persistServersList, refreshServer]
  )

  const logoutServer = useCallback(
    async (serverId: string) => {
      await api.logout(serverId)
      markServerNeedsLogin(serverId)
    },
    [markServerNeedsLogin]
  )

  const sendV2Frame = useCallback(async (serverId: string, frame: GatewayFrame) => {
    await window.frog.gateway.send(serverId, frame)
  }, [])

  const setRelayEnabled = useCallback(async (on: boolean) => {
    const st = await window.frog.relay.setEnabled(on)
    setRelay(st)
  }, [])

  const setRelayServer = useCallback(async (serverId: string, on: boolean) => {
    const st = await window.frog.relay.setServerEnabled(serverId, on)
    setRelay(st)
  }, [])

  const setRelayBot = useCallback(async (serverId: string, botId: string, on: boolean) => {
    const st = await window.frog.relay.setBotEnabled(serverId, botId, on)
    setRelay(st)
  }, [])

  const activeServerId = useMemo(() => {
    if (prefs.activeServerID && servers.some((s) => s.config.id === prefs.activeServerID)) {
      return prefs.activeServerID
    }
    if (selection && servers.some((s) => s.config.id === selection.server)) {
      return selection.server
    }
    return servers.find((s) => s.status.kind === 'online')?.config.id ?? servers[0]?.config.id ?? null
  }, [prefs.activeServerID, selection, servers])

  const activeServer = useMemo(
    () => servers.find((s) => s.config.id === activeServerId) ?? null,
    [servers, activeServerId]
  )

  // Global keyboard shortcuts matching macOS
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.ctrlKey || e.metaKey
      if (e.key === 'Escape') {
        if (modal) {
          setModal(null)
          return
        }
        if (workspaceModeRef.current === 'bot' && selectionRef.current) {
          const sess = botSessionsRef.current.get(botRefKey(selectionRef.current))
          if (sess?.busy) {
            void api.stopBot(selectionRef.current.server, selectionRef.current.device, selectionRef.current.bot, true)
          }
        }
        return
      }
      if (!mod) return
      if (e.key === '1') {
        e.preventDefault()
        setWorkspaceMode('bot')
      } else if (e.key === '2') {
        e.preventDefault()
        setWorkspaceMode('coding')
      } else if (e.key === ',') {
        e.preventDefault()
        setModal({ kind: 'settings' })
      } else if (e.key.toLowerCase() === 'r' && !e.shiftKey) {
        e.preventDefault()
        void refreshAllServers()
      } else if (e.key.toLowerCase() === 'n' && e.shiftKey) {
        e.preventDefault()
        setModal({ kind: 'addServer' })
      } else if (e.key.toLowerCase() === 'n' && !e.shiftKey) {
        e.preventDefault()
        const target =
          serversRef.current.find((s) => s.config.id === activeServerId && s.status.kind === 'online') ??
          serversRef.current.find((s) => s.status.kind === 'online')
        if (target) setModal({ kind: 'newBot', serverId: target.config.id, device: 'local' })
        else setModal({ kind: 'addServer' })
      } else if (e.key === '[') {
        e.preventDefault()
        goBack()
      } else if (e.key === ']') {
        e.preventDefault()
        goForward()
      } else if (e.altKey && e.key.toLowerCase() === 's') {
        e.preventDefault()
        updatePrefs({ leftSidebarVisible: !prefsRef.current.leftSidebarVisible })
      } else if (e.altKey && e.key.toLowerCase() === 'i') {
        e.preventDefault()
        updatePrefs({ rightSidebarVisible: !prefsRef.current.rightSidebarVisible })
      } else if (e.key.toLowerCase() === 'j' && selectionRef.current) {
        e.preventDefault()
        setWorkspaceMode('bot')
        setBotRoute('scheduler')
      } else if (e.key.toLowerCase() === 'k') {
        e.preventDefault()
        updatePrefs({ rightSidebarVisible: true })
        setRightBotTab('knowledge')
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [activeServerId, goBack, goForward, modal, refreshAllServers, setBotRoute, setWorkspaceMode, updatePrefs])

  const value: AppContextValue = {
    loaded,
    servers,
    prefs,
    resolvedTheme,
    relay,
    workspaceMode: prefs.workspaceMode,
    activeServerId,
    activeServer,
    selection,
    botRoute,
    codingSelection,
    rightBotTab,
    rightCodingTab,
    unread,
    totalUnread,
    detectedLocal,
    scanningLocal,
    localScanMessage,
    modal,
    canGoBack: navCursorRef.current > 0,
    canGoForward: navCursorRef.current >= 0 && navCursorRef.current < navHistoryRef.current.length - 1,
    getBotSession,
    getCodingSession,
    sessionsVersion,
    setModal,
    setWorkspaceMode,
    setActiveServerId,
    selectBot,
    setBotRoute,
    selectCoding,
    setRightBotTab,
    setRightCodingTab,
    goBack,
    goForward,
    updatePrefs,
    togglePinBot,
    scanLocalNow,
    dismissLocalScanMessage: () => setLocalScanMessage(null),
    addServer,
    updateServer,
    removeServer,
    loginServer,
    logoutServer,
    refreshServer,
    refreshAllServers,
    refreshCodingStore,
    refreshUsageSummary,
    refreshWorkspaceConfigs,
    refreshV2Status,
    sendV2Frame,
    setRelayEnabled,
    setRelayServer,
    setRelayBot
  }

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>
}

export function useApp(): AppContextValue {
  const ctx = useContext(AppContext)
  if (!ctx) throw new Error('useApp must be used inside AppProvider')
  return ctx
}

export function useBotSession(ref: BotRef | null): BotSessionSnapshot | null {
  const { getBotSession, sessionsVersion } = useApp()
  void sessionsVersion
  return ref ? getBotSession(ref).getSnapshot() : null
}

export function useCodingSession(sel: CodingSelection | null): CodingSessionSnapshot | null {
  const { getCodingSession, sessionsVersion } = useApp()
  void sessionsVersion
  return sel ? getCodingSession(sel.server, sel.projectID, sel.sessionID).getSnapshot() : null
}
