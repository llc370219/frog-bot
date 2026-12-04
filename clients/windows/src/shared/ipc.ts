import type {
  AppPreferences,
  Attachment,
  GatewayFrame,
  LocalHostDiscovery,
  RelayConfigState,
  ServerConfig
} from './types'

export interface HttpRequestOptions {
  serverId: string
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE'
  path: string
  body?: unknown
  timeoutMs?: number
  rawBinary?: boolean
}

export interface HttpResponseResult {
  ok: boolean
  status: number
  data?: unknown
  binaryBase64?: string
  contentType?: string
  error?: string
}

export interface LoginResult {
  ok: boolean
  status: number
  error?: string
}

export interface StreamEventPayload {
  streamId: string
  kind: 'open' | 'data' | 'error' | 'close' | 'unauthorized'
  line?: string
  error?: string
}

export interface GatewayEventPayload {
  serverId: string
  kind: 'connected' | 'disconnected' | 'frame'
  frame?: GatewayFrame
}

export interface FrogBridgeAPI {
  // Window chrome & platform
  windowControls: {
    minimize: () => Promise<void>
    maximizeToggle: () => Promise<boolean>
    close: () => Promise<void>
    isMaximized: () => Promise<boolean>
    onMaximizeChange: (cb: (maximized: boolean) => void) => () => void
    setBadgeCount: (count: number) => Promise<void>
    showNotification: (title: string, body: string) => Promise<void>
    openExternal: (url: string) => Promise<void>
    showInFolder: (filePath: string) => Promise<void>
    openPath: (filePath: string) => Promise<void>
    pickFiles: (options?: { multiple?: boolean; filters?: { name: string; extensions: string[] }[] }) => Promise<string[]>
    pickFolder: () => Promise<string | null>
    readLocalTextFile: (filePath: string, maxBytes?: number) => Promise<{ name: string; content: string; size: number } | null>
    saveFileDialog: (defaultName: string, dataBase64: string) => Promise<boolean>
    getAppVersion: () => Promise<string>
    checkClientRelease: () => Promise<{ current: string; latest?: string; releaseUrl?: string; hasUpdate: boolean; error?: string }>
  }

  // Persistence & Server config
  state: {
    load: () => Promise<{ servers: ServerConfig[]; prefs: AppPreferences; relay: RelayConfigState }>
    saveServers: (servers: ServerConfig[]) => Promise<void>
    savePrefs: (prefs: Partial<AppPreferences>) => Promise<AppPreferences>
    hasSession: (serverId: string) => Promise<boolean>
    clearSession: (serverId: string) => Promise<void>
    discoverLocal: () => Promise<LocalHostDiscovery | null>
    parseE2EEUri: (uri: string) => Promise<{ valid: boolean; name?: string; hostId?: string; peerId?: string; hasLan?: boolean; hasRelay?: boolean; error?: string }>
    normalizeUrl: (raw: string) => Promise<{ url: string; isLocalHost: boolean; isTunneled: boolean; suggestedName: string }>
  }

  // HTTP & Upload (direct + E2EE transparent)
  net: {
    request: (opts: HttpRequestOptions) => Promise<HttpResponseResult>
    login: (serverId: string, username: string, password: string) => Promise<LoginResult>
    uploadFile: (serverId: string, path: string, filePath: string) => Promise<{ ok: boolean; attachment?: Attachment; error?: string }>
    uploadBuffer: (serverId: string, path: string, fileName: string, mime: string, base64Data: string) => Promise<{ ok: boolean; attachment?: Attachment; error?: string }>
    resetTunnel: (serverId: string) => Promise<void>
  }

  // SSE streaming
  stream: {
    open: (streamId: string, serverId: string, path: string) => Promise<void>
    close: (streamId: string) => Promise<void>
    onEvent: (cb: (ev: StreamEventPayload) => void) => () => void
  }

  // V2 Gateway WebSocket
  gateway: {
    connect: (serverId: string) => Promise<void>
    disconnect: (serverId: string) => Promise<void>
    send: (serverId: string, frame: GatewayFrame) => Promise<void>
    onEvent: (cb: (ev: GatewayEventPayload) => void) => () => void
  }

  // Client-side cross-server Bot Relay
  relay: {
    getState: () => Promise<RelayConfigState>
    setEnabled: (enabled: boolean) => Promise<RelayConfigState>
    setServerEnabled: (serverId: string, on: boolean) => Promise<RelayConfigState>
    setBotEnabled: (serverId: string, botId: string, on: boolean) => Promise<RelayConfigState>
    updateTopology: (servers: { id: string; name: string; online: boolean; localBots: { id: string; name: string }[] }[]) => Promise<void>
    onStateChange: (cb: (state: RelayConfigState) => void) => () => void
  }
}

declare global {
  interface Window {
    frog: FrogBridgeAPI
  }
}
