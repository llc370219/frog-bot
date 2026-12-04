import type { RelayConfigState, RelayServerState } from '../shared/types'
import { performHttpRequest } from './http'
import { getStore } from './store'

export interface RelayServerTopology {
  id: string
  name: string
  online: boolean
  localBots: { id: string; name: string }[]
}

interface RelaySyncItem {
  id?: string
  from?: string
  to?: string
  text?: string
  request_id?: string
  reply_to?: string
  wants_reply?: boolean
}

function serverRelayKey(serverId: string): string {
  return serverId.replace(/-/g, '').toLowerCase().slice(0, 12)
}

function canonicalStringify(value: unknown): string {
  if (Array.isArray(value)) {
    return '[' + value.map(canonicalStringify).join(',') + ']'
  }
  if (value && typeof value === 'object') {
    const keys = Object.keys(value as Record<string, unknown>).sort()
    return (
      '{' +
      keys.map((k) => JSON.stringify(k) + ':' + canonicalStringify((value as Record<string, unknown>)[k])).join(',') +
      '}'
    )
  }
  return JSON.stringify(value)
}

export class RelayManager {
  private topology: RelayServerTopology[] = []
  private states: Record<string, RelayServerState> = {}
  private loops = new Map<string, { cancelled: boolean }>()
  private pushed = new Map<string, string>()
  private joined = new Set<string>()
  private onStateChange: (state: RelayConfigState) => void

  constructor(onStateChange: (state: RelayConfigState) => void) {
    this.onStateChange = onStateChange
  }

  getState(): RelayConfigState {
    const rel = getStore().getRelay()
    return {
      enabled: rel.enabled,
      offServers: [...rel.offServers],
      offBots: [...rel.offBots],
      states: { ...this.states }
    }
  }

  private emitState(): void {
    this.onStateChange(this.getState())
  }

  setEnabled(enabled: boolean): RelayConfigState {
    getStore().updateRelay({ enabled })
    this.apply()
    return this.getState()
  }

  setServerEnabled(serverId: string, on: boolean): RelayConfigState {
    const rel = getStore().getRelay()
    const set = new Set(rel.offServers)
    if (on) set.delete(serverId)
    else set.add(serverId)
    getStore().updateRelay({ offServers: Array.from(set) })
    this.apply()
    return this.getState()
  }

  setBotEnabled(serverId: string, botId: string, on: boolean): RelayConfigState {
    const rel = getStore().getRelay()
    const key = `${serverId}/${botId}`
    const set = new Set(rel.offBots)
    if (on) set.delete(key)
    else set.add(key)
    getStore().updateRelay({ offBots: Array.from(set) })
    this.apply()
    return this.getState()
  }

  updateTopology(servers: RelayServerTopology[]): void {
    this.topology = servers
    this.apply()
  }

  private participants(s: RelayServerTopology): { id: string; name: string }[] {
    const rel = getStore().getRelay()
    if (!rel.enabled || !s.online) return []
    if (rel.offServers.includes(s.id)) return []
    return s.localBots.filter((b) => !rel.offBots.includes(`${s.id}/${b.id}`))
  }

  private syncBody(s: RelayServerTopology): Record<string, unknown> | null {
    const rel = getStore().getRelay()
    const mine = this.participants(s)
    if (mine.length === 0) return null
    const peers: { address: string; name: string; server: string }[] = []
    for (const other of this.topology) {
      if (other.id === s.id) continue
      for (const b of this.participants(other)) {
        peers.push({
          address: `relay:${serverRelayKey(other.id)}/${b.id}`,
          name: b.name,
          server: other.name
        })
      }
    }
    if (peers.length === 0) return null
    return {
      client_id: rel.clientID,
      enabled: true,
      allowed: mine.map((b) => b.id),
      peers
    }
  }

  private apply(): void {
    const rel = getStore().getRelay()
    const wanted = new Map<string, Record<string, unknown>>()
    for (const s of this.topology) {
      const body = this.syncBody(s)
      if (!body) {
        const isServerOn = !rel.offServers.includes(s.id)
        this.states[s.id] = rel.enabled && isServerOn && s.online ? { kind: 'waiting' } : { kind: 'off' }
        continue
      }
      wanted.set(s.id, body)
    }

    for (const id of Array.from(this.joined)) {
      if (!wanted.has(id)) {
        const ctrl = this.loops.get(id)
        if (ctrl) ctrl.cancelled = true
        this.loops.delete(id)
        this.pushed.delete(id)
        this.joined.delete(id)
        void performHttpRequest({
          serverId: id,
          method: 'POST',
          path: '/api/relay/sync',
          body: { client_id: rel.clientID, enabled: false },
          timeoutMs: 5000
        })
      }
    }

    for (const s of this.topology) {
      const body = wanted.get(s.id)
      if (!body) continue
      this.joined.add(s.id)
      const sig = canonicalStringify(body)
      if (!this.loops.has(s.id)) {
        this.pushed.set(s.id, sig)
        this.states[s.id] = { kind: 'connecting' }
        const ctrl = { cancelled: false }
        this.loops.set(s.id, ctrl)
        void this.loop(s.id, ctrl)
      } else if (this.pushed.get(s.id) !== sig) {
        this.pushed.set(s.id, sig)
        void this.pushQuickSync(s.id)
      }
    }

    this.emitState()
  }

  private async pushQuickSync(serverId: string): Promise<void> {
    const s = this.topology.find((x) => x.id === serverId)
    if (!s) return
    const items = await this.syncOnce(s, [], false).catch(() => null)
    if (items && items.length > 0) {
      const acks = await this.forward(items, s)
      if (acks.length > 0) {
        await this.syncOnce(s, acks, false).catch(() => {})
      }
    }
  }

  private async syncOnce(
    s: RelayServerTopology,
    acks: { id: string; error?: string }[],
    wait: boolean
  ): Promise<RelaySyncItem[]> {
    const body = this.syncBody(s)
    if (!body) throw new Error('__IDLE__')
    const res = await performHttpRequest({
      serverId: s.id,
      method: 'POST',
      path: '/api/relay/sync',
      body: { ...body, acks, wait },
      timeoutMs: wait ? 40_000 : 10_000
    })
    if (!res.ok) {
      const err = new Error(res.error || `HTTP ${res.status}`) as Error & { status?: number }
      err.status = res.status
      throw err
    }
    const data = res.data as { items?: RelaySyncItem[] } | undefined
    return Array.isArray(data?.items) ? data.items : []
  }

  private async loop(serverId: string, ctrl: { cancelled: boolean }): Promise<void> {
    let acks: { id: string; error?: string }[] = []
    let failures = 0

    while (!ctrl.cancelled) {
      const s = this.topology.find((x) => x.id === serverId)
      if (!s) {
        await sleep(2000)
        continue
      }
      try {
        const items = await this.syncOnce(s, acks, true)
        if (ctrl.cancelled) return
        acks = await this.forward(items, s)
        failures = 0
        this.states[serverId] = { kind: 'active' }
        this.emitState()
      } catch (err) {
        if (ctrl.cancelled) return
        const e = err as Error & { status?: number }
        if (e.message === '__IDLE__') {
          await sleep(2000)
        } else if (e.status === 404) {
          this.states[serverId] = { kind: 'unsupported' }
          this.emitState()
          acks = []
          await sleep(60_000)
        } else {
          failures += 1
          acks = []
          this.states[serverId] = { kind: 'failed', error: e.message || '同步失败' }
          this.emitState()
          const delaySec = Math.min(30, 1 << Math.min(failures, 5))
          await sleep(delaySec * 1000)
        }
      }
    }
  }

  private async forward(items: RelaySyncItem[], fromServer: RelayServerTopology): Promise<{ id: string; error?: string }[]> {
    const rel = getStore().getRelay()
    const acks: { id: string; error?: string }[] = []
    for (const it of items) {
      const id = it.id ?? ''
      if (!id) continue
      const toRaw = (it.to ?? '').startsWith('relay:') ? (it.to ?? '').slice(6) : ''
      const slash = toRaw.indexOf('/')
      const targetKey = slash > 0 ? toRaw.slice(0, slash) : ''
      const targetBot = slash > 0 ? toRaw.slice(slash + 1) : ''
      const ack: { id: string; error?: string } = { id }

      const target = this.topology.find((x) => serverRelayKey(x.id) === targetKey)
      if (target && targetBot && this.participants(target).length > 0) {
        const res = await performHttpRequest({
          serverId: target.id,
          method: 'POST',
          path: '/api/relay/inbox',
          body: {
            client_id: rel.clientID,
            id,
            from: `relay:${serverRelayKey(fromServer.id)}/${it.from ?? ''}`,
            to: targetBot,
            text: it.text ?? '',
            request_id: it.request_id ?? '',
            reply_to: it.reply_to ?? '',
            wants_reply: Boolean(it.wants_reply)
          },
          timeoutMs: 8000
        })
        if (!res.ok) {
          ack.error = `转交失败：${res.error || `HTTP ${res.status}`}`
        }
      } else {
        ack.error = '对方不在线或没有打开互联'
      }
      acks.push(ack)
    }
    return acks
  }

  async shutdown(): Promise<void> {
    const rel = getStore().getRelay()
    const ids = Array.from(this.joined)
    for (const ctrl of this.loops.values()) ctrl.cancelled = true
    this.loops.clear()
    this.joined.clear()
    await Promise.allSettled(
      ids.map((id) =>
        performHttpRequest({
          serverId: id,
          method: 'POST',
          path: '/api/relay/sync',
          body: { client_id: rel.clientID, enabled: false },
          timeoutMs: 2000
        })
      )
    )
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}
