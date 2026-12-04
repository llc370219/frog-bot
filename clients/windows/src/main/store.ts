import { app, safeStorage } from 'electron'
import { randomBytes } from 'node:crypto'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import type { AppPreferences, PersistedState, ServerConfig } from '../shared/types'

export const DEFAULT_PREFS: AppPreferences = {
  keepRunning: true,
  openAtLogin: false,
  appearance: 'dark',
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

interface CookieRecord {
  encrypted: boolean
  value: string // base64 encrypted buffer or raw string if safeStorage unavailable
}

class LocalStore {
  private statePath: string
  private cookiesPath: string
  private state: PersistedState
  private cookies: Record<string, string> = {}

  constructor() {
    const dir = app.getPath('userData')
    this.statePath = join(dir, 'frog-state.json')
    this.cookiesPath = join(dir, 'frog-cookies.json')
    this.state = this.loadStateFromDisk()
    this.cookies = this.loadCookiesFromDisk()
  }

  private loadStateFromDisk(): PersistedState {
    const fallback: PersistedState = {
      servers: [],
      prefs: { ...DEFAULT_PREFS },
      relay: {
        clientID: 'win-' + randomBytes(16).toString('hex'),
        enabled: false,
        offServers: [],
        offBots: []
      }
    }
    try {
      if (!existsSync(this.statePath)) return fallback
      const raw = JSON.parse(readFileSync(this.statePath, 'utf8')) as Partial<PersistedState>
      const mergedPrefs = { ...DEFAULT_PREFS, ...(raw.prefs ?? {}) }
      mergedPrefs.appearance = 'dark'
      if (mergedPrefs.leftWidth < 290) mergedPrefs.leftWidth = 310
      if (mergedPrefs.rightWidth < 340) mergedPrefs.rightWidth = 368
      return {
        servers: Array.isArray(raw.servers) ? raw.servers : [],
        prefs: mergedPrefs,
        relay: {
          clientID: raw.relay?.clientID || fallback.relay.clientID,
          enabled: Boolean(raw.relay?.enabled),
          offServers: Array.isArray(raw.relay?.offServers) ? raw.relay.offServers : [],
          offBots: Array.isArray(raw.relay?.offBots) ? raw.relay.offBots : []
        }
      }
    } catch {
      return fallback
    }
  }

  private saveStateToDisk(): void {
    try {
      mkdirSync(dirname(this.statePath), { recursive: true })
      writeFileSync(this.statePath, JSON.stringify(this.state, null, 2), 'utf8')
    } catch {
      // ignore disk write errors
    }
  }

  private loadCookiesFromDisk(): Record<string, string> {
    const out: Record<string, string> = {}
    try {
      if (!existsSync(this.cookiesPath)) return out
      const raw = JSON.parse(readFileSync(this.cookiesPath, 'utf8')) as Record<string, CookieRecord>
      const canDecrypt = safeStorage.isEncryptionAvailable()
      for (const [id, rec] of Object.entries(raw)) {
        if (!rec || typeof rec.value !== 'string') continue
        if (rec.encrypted) {
          if (!canDecrypt) continue
          try {
            out[id] = safeStorage.decryptString(Buffer.from(rec.value, 'base64'))
          } catch {
            // corrupted or user profile changed
          }
        } else {
          out[id] = rec.value
        }
      }
    } catch {
      // ignore
    }
    return out
  }

  private saveCookiesToDisk(): void {
    try {
      mkdirSync(dirname(this.cookiesPath), { recursive: true })
      const canEncrypt = safeStorage.isEncryptionAvailable()
      const payload: Record<string, CookieRecord> = {}
      for (const [id, val] of Object.entries(this.cookies)) {
        if (!val) continue
        if (canEncrypt) {
          payload[id] = {
            encrypted: true,
            value: safeStorage.encryptString(val).toString('base64')
          }
        } else {
          payload[id] = { encrypted: false, value: val }
        }
      }
      writeFileSync(this.cookiesPath, JSON.stringify(payload, null, 2), 'utf8')
    } catch {
      // ignore
    }
  }

  getState(): PersistedState {
    return this.state
  }

  getServers(): ServerConfig[] {
    return this.state.servers
  }

  getServer(id: string): ServerConfig | undefined {
    return this.state.servers.find((s) => s.id === id)
  }

  setServers(servers: ServerConfig[]): void {
    this.state.servers = servers
    this.saveStateToDisk()
  }

  getPrefs(): AppPreferences {
    return this.state.prefs
  }

  updatePrefs(patch: Partial<AppPreferences>): AppPreferences {
    this.state.prefs = { ...this.state.prefs, ...patch }
    this.saveStateToDisk()
    return this.state.prefs
  }

  getRelay() {
    return this.state.relay
  }

  updateRelay(patch: Partial<PersistedState['relay']>): void {
    this.state.relay = { ...this.state.relay, ...patch }
    this.saveStateToDisk()
  }

  getCookie(serverId: string): string | undefined {
    return this.cookies[serverId]
  }

  setCookie(serverId: string, cookie: string): void {
    this.cookies[serverId] = cookie
    this.saveCookiesToDisk()
  }

  clearCookie(serverId: string): void {
    delete this.cookies[serverId]
    this.saveCookiesToDisk()
  }
}

let instance: LocalStore | null = null

export function getStore(): LocalStore {
  if (!instance) instance = new LocalStore()
  return instance
}

export function isLoopbackHost(host: string): boolean {
  const h = host.trim().toLowerCase()
  return (
    h === 'localhost' ||
    h.endsWith('.localhost') ||
    h.startsWith('127.') ||
    h === '::1' ||
    h === '[::1]' ||
    h === 'frog.internal'
  )
}

export function normalizeServerInput(rawInput: string): {
  url: string
  isLocalHost: boolean
  isTunneled: boolean
  suggestedName: string
} {
  const trimmed = rawInput.trim()
  if (trimmed.toLowerCase().startsWith('froge2ee://')) {
    let name = 'E2EE 主机'
    try {
      const u = new URL(trimmed)
      if (u.hash && u.hash.length > 1) {
        name = decodeURIComponent(u.hash.slice(1)).trim() || name
      } else if (u.hostname) {
        name = `frog-${u.hostname.slice(0, 6)}`
      }
    } catch {
      // ignore
    }
    return {
      url: 'http://frog.internal',
      isLocalHost: false,
      isTunneled: true,
      suggestedName: name
    }
  }

  let normalized = trimmed.replace(/\/+$/, '')
  if (!normalized.includes('://')) {
    const firstSlash = normalized.indexOf('/')
    const hostPort = firstSlash >= 0 ? normalized.slice(0, firstSlash) : normalized
    const hostOnly = hostPort.split(':')[0] ?? hostPort
    const isIPv4 = /^\d+\.\d+\.\d+\.\d+$/.test(hostOnly)
    const scheme = hostPort.includes(':') || isIPv4 || isLoopbackHost(hostOnly) ? 'http://' : 'https://'
    normalized = scheme + normalized
  }

  let host = ''
  try {
    const u = new URL(normalized)
    host = u.hostname
  } catch {
    // ignore
  }
  const local = isLoopbackHost(host)
  return {
    url: normalized,
    isLocalHost: local,
    isTunneled: false,
    suggestedName: local ? '本机' : host || 'Frog 服务器'
  }
}
