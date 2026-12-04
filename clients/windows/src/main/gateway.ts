import WebSocket from 'ws'
import type { GatewayEventPayload } from '../shared/ipc'
import type { GatewayFrame } from '../shared/types'
import type { E2EEWsHandle } from './e2ee'
import { getTunnelForServer } from './http'
import { getStore } from './store'

interface GatewayConn {
  serverId: string
  active: boolean
  ws?: WebSocket
  e2eeWs?: E2EEWsHandle
  reconnectTimer?: NodeJS.Timeout
  pingTimer?: NodeJS.Timeout
}

export class GatewayManager {
  private conns = new Map<string, GatewayConn>()
  private emit: (ev: GatewayEventPayload) => void

  constructor(emit: (ev: GatewayEventPayload) => void) {
    this.emit = emit
  }

  connect(serverId: string): void {
    const existing = this.conns.get(serverId)
    if (existing && existing.active) return
    const conn: GatewayConn = { serverId, active: true }
    this.conns.set(serverId, conn)
    this.dial(conn)
  }

  disconnect(serverId: string): void {
    const conn = this.conns.get(serverId)
    if (!conn) return
    conn.active = false
    if (conn.reconnectTimer) clearTimeout(conn.reconnectTimer)
    if (conn.pingTimer) clearInterval(conn.pingTimer)
    try {
      conn.ws?.terminate()
    } catch {
      // ignore
    }
    try {
      conn.e2eeWs?.close()
    } catch {
      // ignore
    }
    this.conns.delete(serverId)
  }

  disconnectAll(): void {
    for (const id of Array.from(this.conns.keys())) {
      this.disconnect(id)
    }
  }

  send(serverId: string, frame: GatewayFrame): void {
    const conn = this.conns.get(serverId)
    if (!conn) return
    const text = JSON.stringify(frame)
    if (conn.ws && conn.ws.readyState === WebSocket.OPEN) {
      conn.ws.send(text)
    } else if (conn.e2eeWs) {
      conn.e2eeWs.send(text, false)
    }
  }

  private scheduleReconnect(conn: GatewayConn): void {
    if (!conn.active) return
    if (conn.pingTimer) {
      clearInterval(conn.pingTimer)
      conn.pingTimer = undefined
    }
    this.emit({ serverId: conn.serverId, kind: 'disconnected' })
    if (conn.reconnectTimer) clearTimeout(conn.reconnectTimer)
    conn.reconnectTimer = setTimeout(() => {
      if (conn.active) this.dial(conn)
    }, 3000)
  }

  private dial(conn: GatewayConn): void {
    const store = getStore()
    const server = store.getServer(conn.serverId)
    if (!server || !conn.active) return

    const headers: Record<string, string> = {}
    const cookie = store.getCookie(server.id)
    if (cookie && !server.tunnelURI) {
      headers['Cookie'] = `frogbot_session=${cookie}`
    }

    const tunnel = getTunnelForServer(server)
    if (tunnel) {
      conn.e2eeWs = tunnel.openWebSocket('/api/v2/ws', headers, {
        onOpen: () => {
          if (!conn.active) return
          this.emit({ serverId: conn.serverId, kind: 'connected' })
          this.startPing(conn)
        },
        onMessage: (text) => {
          if (!conn.active) return
          try {
            const frame = JSON.parse(text) as GatewayFrame
            this.emit({ serverId: conn.serverId, kind: 'frame', frame })
          } catch {
            // ignore malformed
          }
        },
        onClose: () => {
          conn.e2eeWs = undefined
          this.scheduleReconnect(conn)
        }
      })
      return
    }

    try {
      const cleanBase = server.url.replace(/\/+$/, '')
      const u = new URL(`${cleanBase}/api/v2/ws`)
      u.protocol = u.protocol === 'https:' ? 'wss:' : 'ws:'

      const ws = new WebSocket(u.toString(), {
        headers,
        handshakeTimeout: 10_000,
        maxPayload: 16 * 1024 * 1024
      })
      conn.ws = ws

      ws.on('open', () => {
        if (!conn.active) {
          ws.terminate()
          return
        }
        this.emit({ serverId: conn.serverId, kind: 'connected' })
        this.startPing(conn)
      })

      ws.on('message', (raw: WebSocket.RawData) => {
        if (!conn.active) return
        try {
          const frame = JSON.parse(raw.toString('utf8')) as GatewayFrame
          this.emit({ serverId: conn.serverId, kind: 'frame', frame })
        } catch {
          // ignore
        }
      })

      ws.on('error', () => {
        // close event will follow
      })

      ws.on('close', () => {
        if (conn.ws === ws) conn.ws = undefined
        this.scheduleReconnect(conn)
      })
    } catch {
      this.scheduleReconnect(conn)
    }
  }

  private startPing(conn: GatewayConn): void {
    if (conn.pingTimer) clearInterval(conn.pingTimer)
    conn.pingTimer = setInterval(() => {
      if (!conn.active) return
      this.send(conn.serverId, { type: 'ping', payload: {} })
    }, 25_000)
  }
}
