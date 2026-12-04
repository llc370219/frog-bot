import {
  createCipheriv,
  createDecipheriv,
  createPublicKey,
  diffieHellman,
  generateKeyPairSync,
  hkdfSync,
  randomBytes
} from 'node:crypto'
import { hostname } from 'node:os'
import WebSocket from 'ws'

// ASN.1 SPKI prefix for a 32-byte raw X25519 public key
const X25519_SPKI_PREFIX = Buffer.from('302a300506032b656e032100', 'hex')
const MAX_WS_PAYLOAD = 16 * 1024 * 1024 // 16 MiB
const HKDF_SALT = Buffer.from('frog-e2ee-v1', 'utf8')

export interface E2EEConfig {
  peerID: string
  psk: Buffer // 32 bytes
  hostID: string
  serverPub: Buffer // 32 bytes
  relayURL: string
  relayToken: string
  lanAddr: string
  route: 'relay' | 'lan'
  name: string
}

interface E2EEEnvelope {
  to?: string
  from?: string
  ep?: string
  n?: string
  c?: string
  err?: string
}

export interface E2EEInnerFrame {
  t:
    | 'req'
    | 'resp'
    | 'chunk'
    | 'end'
    | 'cancel'
    | 'ping'
    | 'pong'
    | 'ws_open'
    | 'ws_opened'
    | 'ws_msg'
    | 'ws_close'
  s?: string
  m?: string
  p?: string
  h?: Record<string, string>
  st?: number
  b?: string
  op?: 'text' | 'binary'
  ts?: number
  eof?: boolean
  err?: string
}

export function decodeFlexibleKey(raw: string, expectedBytes: number): Buffer {
  const s = raw.trim()
  if (s.length === expectedBytes * 2 && /^[0-9a-fA-F]+$/.test(s)) {
    return Buffer.from(s, 'hex')
  }
  const std = s.replace(/-/g, '+').replace(/_/g, '/')
  const padLen = (4 - (std.length % 4)) % 4
  const buf = Buffer.from(std + '='.repeat(padLen), 'base64')
  if (buf.length !== expectedBytes) {
    throw new Error(`Invalid key length: got ${buf.length}, want ${expectedBytes}`)
  }
  return buf
}

export function toBase64Url(buf: Buffer): string {
  return buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')
}

export function parseE2EEUri(uri: string): E2EEConfig {
  let trimmed = uri.trim()
  const idx = trimmed.toLowerCase().indexOf('froge2ee://')
  if (idx < 0) {
    throw new Error('连接码必须以 froge2ee:// 开头')
  }
  trimmed = trimmed.slice(idx).split(/[\s\r\n]/)[0]
  const parsed = new URL(trimmed)
  const peerID = decodeURIComponent(parsed.username).trim().toLowerCase()
  const pskRaw = decodeURIComponent(parsed.password).trim()
  const hostID = parsed.hostname.trim().toLowerCase()
  if (!peerID || peerID.length < 8) {
    throw new Error('连接码缺少有效的 peer_id')
  }
  if (!hostID || hostID.length < 8) {
    throw new Error('连接码缺少有效的 host_id')
  }
  const psk = decodeFlexibleKey(pskRaw, 32)
  const pubRaw = parsed.searchParams.get('pub') ?? ''
  if (!pubRaw) throw new Error('连接码缺少主机公钥 (pub)')
  const serverPub = decodeFlexibleKey(pubRaw, 32)

  const relayURL = (parsed.searchParams.get('relay') ?? '').trim()
  const relayToken = (parsed.searchParams.get('rt') ?? '').trim()
  const lanAddr = (parsed.searchParams.get('lan') ?? parsed.searchParams.get('direct') ?? '').trim()
  if (!relayURL && !lanAddr) {
    throw new Error('连接码缺少 relay 或 lan 地址')
  }
  const routeParam = (parsed.searchParams.get('route') ?? '').trim().toLowerCase()
  const route: 'relay' | 'lan' = routeParam === 'lan' || routeParam === 'direct' ? 'lan' : 'relay'
  const frag = parsed.hash.startsWith('#') ? decodeURIComponent(parsed.hash.slice(1)).trim() : ''
  const name = frag || `frog-${hostID.slice(0, 6)}`

  return { peerID, psk, hostID, serverPub, relayURL, relayToken, lanAddr, route, name }
}

export function deriveSessionKey(
  ephPrivKey: ReturnType<typeof generateKeyPairSync>['privateKey'],
  serverPubBytes: Buffer,
  psk: Buffer,
  hostID: string,
  peerID: string
): Buffer {
  const serverPubKey = createPublicKey({
    key: Buffer.concat([X25519_SPKI_PREFIX, serverPubBytes]),
    format: 'der',
    type: 'spki'
  })
  const shared = diffieHellman({ privateKey: ephPrivKey, publicKey: serverPubKey })
  const ikm = Buffer.concat([shared, psk])
  const info = Buffer.from(`${hostID.toLowerCase()}|${peerID.toLowerCase()}`, 'utf8')
  const derived = hkdfSync('sha256', ikm, HKDF_SALT, info, 32)
  return Buffer.from(derived)
}

export function encryptInnerFrame(
  frame: E2EEInnerFrame,
  sessionKey: Buffer,
  peerID: string,
  ephPubB64: string
): string {
  const from = `client:${peerID}`
  const to = 'host'
  const nonce = randomBytes(12)
  const aad = Buffer.from(`${from}|${to}|${ephPubB64}`, 'utf8')
  const plaintext = Buffer.from(JSON.stringify(frame), 'utf8')

  const cipher = createCipheriv('aes-256-gcm', sessionKey, nonce)
  cipher.setAAD(aad)
  const enc = Buffer.concat([cipher.update(plaintext), cipher.final()])
  const tag = cipher.getAuthTag()
  const combined = Buffer.concat([enc, tag])

  const env: E2EEEnvelope = {
    to,
    from,
    ep: ephPubB64,
    n: toBase64Url(nonce),
    c: toBase64Url(combined)
  }
  return JSON.stringify(env)
}

export function decryptOuterEnvelope(
  env: E2EEEnvelope,
  sessionKey: Buffer,
  peerID: string,
  ephPubB64: string
): E2EEInnerFrame {
  if (!env.n || !env.c) {
    throw new Error('Malformed E2EE envelope')
  }
  const nonce = decodeFlexibleKey(env.n, 12)
  const std = env.c.replace(/-/g, '+').replace(/_/g, '/')
  const padLen = (4 - (std.length % 4)) % 4
  const combined = Buffer.from(std + '='.repeat(padLen), 'base64')
  if (combined.length < 16) {
    throw new Error('Ciphertext too short')
  }
  const ciphertext = combined.subarray(0, combined.length - 16)
  const tag = combined.subarray(combined.length - 16)
  const from = env.from || 'host'
  const to = env.to || `client:${peerID}`
  const ep = env.ep || ephPubB64
  const aad = Buffer.from(`${from}|${to}|${ep}`, 'utf8')

  const decipher = createDecipheriv('aes-256-gcm', sessionKey, nonce)
  decipher.setAAD(aad)
  decipher.setAuthTag(tag)
  const plain = Buffer.concat([decipher.update(ciphertext), decipher.final()])
  return JSON.parse(plain.toString('utf8')) as E2EEInnerFrame
}

function buildRelayWsURL(cfg: E2EEConfig): string {
  let raw = cfg.relayURL.trim()
  if (raw.startsWith('https://')) raw = 'wss://' + raw.slice(8)
  else if (raw.startsWith('http://')) raw = 'ws://' + raw.slice(7)
  else if (!raw.includes('://')) raw = 'wss://' + raw
  const u = new URL(raw)
  if (!u.pathname || u.pathname === '/') u.pathname = '/ws'
  u.searchParams.set('role', 'client')
  u.searchParams.set('room', cfg.hostID)
  u.searchParams.set('peer', cfg.peerID)
  if (cfg.relayToken) u.searchParams.set('token', cfg.relayToken)
  else u.searchParams.delete('token')
  return u.toString()
}

function buildLanWsURL(lanAddr: string): string {
  const raw = lanAddr.trim()
  if (raw.includes('://')) {
    let converted = raw
    if (converted.startsWith('https://')) converted = 'wss://' + converted.slice(8)
    else if (converted.startsWith('http://')) converted = 'ws://' + converted.slice(7)
    const u = new URL(converted)
    if (!u.pathname || u.pathname === '/') u.pathname = '/ws'
    return u.toString()
  }
  return `ws://${raw}/ws`
}

interface PendingStream {
  onFrame: (frame: E2EEInnerFrame) => void
  onClose: (err?: Error) => void
}

export interface E2EEHttpResponse {
  status: number
  headers: Record<string, string>
  body: Buffer
}

export interface E2EESseHandle {
  close: () => void
}

export interface E2EEWsHandle {
  send: (textOrBuf: string | Buffer, isBinary?: boolean) => void
  close: () => void
}

export class E2EETunnel {
  readonly config: E2EEConfig
  private ws: WebSocket | null = null
  private sessionKey: Buffer | null = null
  private ephPubB64 = ''
  private connecting: Promise<void> | null = null
  private pingTimer: NodeJS.Timeout | null = null
  private streams = new Map<string, PendingStream>()
  private deviceName = hostname() || 'Windows'

  constructor(uri: string) {
    this.config = parseE2EEUri(uri)
  }

  private nextStreamId(): string {
    return randomBytes(6).toString('hex')
  }

  reset(reason?: Error): void {
    if (this.pingTimer) {
      clearInterval(this.pingTimer)
      this.pingTimer = null
    }
    const ws = this.ws
    this.ws = null
    this.sessionKey = null
    this.ephPubB64 = ''
    if (ws) {
      try {
        ws.removeAllListeners()
        ws.terminate()
      } catch {
        // ignore
      }
    }
    const err = reason ?? new Error('E2EE 隧道已断开')
    for (const [, st] of this.streams) {
      st.onClose(err)
    }
    this.streams.clear()
  }

  private async ensureConnected(): Promise<void> {
    if (this.ws && this.ws.readyState === WebSocket.OPEN && this.sessionKey) {
      return
    }
    if (this.connecting) return this.connecting

    this.connecting = (async () => {
      try {
        const candidates: { url: string; timeoutMs: number }[] = []
        if (this.config.route === 'lan') {
          if (this.config.lanAddr) candidates.push({ url: buildLanWsURL(this.config.lanAddr), timeoutMs: 800 })
          if (this.config.relayURL) candidates.push({ url: buildRelayWsURL(this.config), timeoutMs: 10000 })
        } else {
          if (this.config.relayURL) candidates.push({ url: buildRelayWsURL(this.config), timeoutMs: 8000 })
          if (this.config.lanAddr) candidates.push({ url: buildLanWsURL(this.config.lanAddr), timeoutMs: 3000 })
        }

        let lastErr: Error = new Error('无法建立 E2EE 连接')
        for (const cand of candidates) {
          try {
            const ws = await this.dialAndProbe(cand.url, cand.timeoutMs)
            const { publicKey, privateKey } = generateKeyPairSync('x25519')
            const rawPub = publicKey.export({ type: 'spki', format: 'der' }).subarray(-32)
            this.ephPubB64 = toBase64Url(rawPub)
            this.sessionKey = deriveSessionKey(
              privateKey,
              this.config.serverPub,
              this.config.psk,
              this.config.hostID,
              this.config.peerID
            )
            this.ws = ws
            this.attachSocketHandlers(ws)
            return
          } catch (err) {
            lastErr = err instanceof Error ? err : new Error(String(err))
          }
        }
        throw lastErr
      } finally {
        this.connecting = null
      }
    })()

    return this.connecting
  }

  private dialAndProbe(url: string, timeoutMs: number): Promise<WebSocket> {
    return new Promise((resolve, reject) => {
      let settled = false
      const ws = new WebSocket(url, {
        handshakeTimeout: timeoutMs,
        maxPayload: MAX_WS_PAYLOAD
      })

      const timer = setTimeout(() => {
        if (!settled) {
          settled = true
          try {
            ws.terminate()
          } catch {
            // ignore
          }
          reject(new Error(`连接超时 (${timeoutMs}ms)`))
        }
      }, timeoutMs)

      const finishErr = (err: Error) => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        try {
          ws.terminate()
        } catch {
          // ignore
        }
        reject(err)
      }

      ws.once('error', (err) => finishErr(err instanceof Error ? err : new Error(String(err))))
      ws.once('close', () => finishErr(new Error('连接在握手阶段关闭')))

      ws.once('open', () => {
        const onMsg = (data: WebSocket.RawData) => {
          const text = data.toString('utf8')
          if (text === 'pong') {
            if (!settled) {
              settled = true
              clearTimeout(timer)
              ws.off('message', onMsg)
              ws.removeAllListeners('error')
              ws.removeAllListeners('close')
              resolve(ws)
            }
          }
        }
        ws.on('message', onMsg)
        try {
          ws.send('ping')
        } catch (err) {
          finishErr(err instanceof Error ? err : new Error(String(err)))
        }
      })
    })
  }

  private attachSocketHandlers(ws: WebSocket): void {
    if (this.pingTimer) clearInterval(this.pingTimer)
    this.pingTimer = setInterval(() => {
      if (this.ws && this.ws.readyState === WebSocket.OPEN) {
        try {
          this.ws.send('ping')
        } catch {
          this.reset(new Error('心跳发送失败'))
        }
      }
    }, 25_000)

    ws.on('message', (raw: WebSocket.RawData) => {
      const text = raw.toString('utf8')
      if (text === 'pong' || text === 'ping') {
        if (text === 'ping') {
          try {
            ws.send('pong')
          } catch {
            // ignore
          }
        }
        return
      }
      let env: E2EEEnvelope
      try {
        env = JSON.parse(text) as E2EEEnvelope
      } catch {
        return
      }
      if (env.err) {
        const msg =
          env.err === 'host_offline'
            ? '主机不在线'
            : env.err === 'rate_limited'
              ? '中继限流，请稍后再试'
              : env.err === 'bandwidth_limited'
                ? '中继带宽受限'
                : `中继错误: ${env.err}`
        const err = new Error(msg)
        if (env.err === 'host_offline') {
          for (const [, st] of this.streams) st.onClose(err)
          this.streams.clear()
        } else {
          this.reset(err)
        }
        return
      }
      if (!this.sessionKey) return
      let inner: E2EEInnerFrame
      try {
        inner = decryptOuterEnvelope(env, this.sessionKey, this.config.peerID, this.ephPubB64)
      } catch {
        return
      }
      if (inner.t === 'ping') {
        this.sendFrame({ t: 'pong' }).catch(() => {})
        return
      }
      if (!inner.s) return
      const pending = this.streams.get(inner.s)
      if (pending) {
        pending.onFrame(inner)
      }
    })

    ws.on('error', (err) => {
      if (this.ws === ws) {
        this.reset(err instanceof Error ? err : new Error(String(err)))
      }
    })

    ws.on('close', () => {
      if (this.ws === ws) {
        this.reset(new Error('E2EE 隧道连接已关闭'))
      }
    })
  }

  private async sendFrame(frame: E2EEInnerFrame): Promise<void> {
    await this.ensureConnected()
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN || !this.sessionKey) {
      throw new Error('E2EE 隧道未就绪')
    }
    const payload = encryptInnerFrame(frame, this.sessionKey, this.config.peerID, this.ephPubB64)
    await new Promise<void>((resolve, reject) => {
      this.ws!.send(payload, (err) => (err ? reject(err) : resolve()))
    })
  }

  async request(
    method: string,
    path: string,
    headers: Record<string, string>,
    body?: Buffer,
    timeoutMs = 30_000
  ): Promise<E2EEHttpResponse> {
    try {
      return await this.requestOnce(method, path, headers, body, timeoutMs)
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err)
      if (msg.includes('主机不在线')) throw err
      // Reset and retry once on transient tunnel failure
      this.reset(err instanceof Error ? err : new Error(msg))
      return await this.requestOnce(method, path, headers, body, timeoutMs)
    }
  }

  private requestOnce(
    method: string,
    path: string,
    headers: Record<string, string>,
    body?: Buffer,
    timeoutMs = 30_000
  ): Promise<E2EEHttpResponse> {
    return new Promise((resolve, reject) => {
      const s = this.nextStreamId()
      let status = 200
      let respHeaders: Record<string, string> = {}
      const chunks: Buffer[] = []
      let done = false

      const finish = (err?: Error) => {
        if (done) return
        done = true
        clearTimeout(timer)
        this.streams.delete(s)
        if (err) reject(err)
        else resolve({ status, headers: respHeaders, body: Buffer.concat(chunks) })
      }

      const timer = setTimeout(() => {
        this.sendFrame({ t: 'cancel', s }).catch(() => {})
        finish(new Error('请求超时'))
      }, timeoutMs)

      this.streams.set(s, {
        onFrame: (frame) => {
          if (frame.err) {
            finish(new Error(frame.err))
            return
          }
          if (frame.t === 'resp') {
            status = frame.st ?? 200
            respHeaders = frame.h ?? {}
            if (frame.b) chunks.push(Buffer.from(frame.b, 'base64'))
            if (frame.eof) finish()
          } else if (frame.t === 'chunk') {
            if (frame.b) chunks.push(Buffer.from(frame.b, 'base64'))
            if (frame.eof) finish()
          } else if (frame.t === 'end') {
            if (frame.b) chunks.push(Buffer.from(frame.b, 'base64'))
            finish()
          }
        },
        onClose: (err) => finish(err ?? new Error('隧道连接中断'))
      })

      const reqHeaders: Record<string, string> = {
        ...headers,
        'X-Frog-Device-Name': this.deviceName
      }
      const frame: E2EEInnerFrame = {
        t: 'req',
        s,
        m: method,
        p: path,
        h: reqHeaders,
        ts: Math.floor(Date.now() / 1000)
      }
      if (body && body.length > 0) {
        frame.b = body.toString('base64')
      }

      this.sendFrame(frame).catch((err) => finish(err instanceof Error ? err : new Error(String(err))))
    })
  }

  openSSE(
    path: string,
    headers: Record<string, string>,
    callbacks: {
      onOpen: () => void
      onLine: (line: string) => void
      onUnauthorized: () => void
      onClose: (err?: string) => void
    }
  ): E2EESseHandle {
    const s = this.nextStreamId()
    let closed = false
    let opened = false
    let buf = ''

    const close = (err?: string) => {
      if (closed) return
      closed = true
      clearTimeout(firstFrameTimer)
      this.streams.delete(s)
      this.sendFrame({ t: 'cancel', s }).catch(() => {})
      callbacks.onClose(err)
    }

    const firstFrameTimer = setTimeout(() => {
      if (!opened && !closed) {
        close('SSE 连接超时')
      }
    }, 35_000)

    const pushBytes = (b64?: string) => {
      if (!b64) return
      buf += Buffer.from(b64, 'base64').toString('utf8')
      let idx = buf.indexOf('\n')
      while (idx >= 0) {
        const line = buf.slice(0, idx).replace(/\r$/, '')
        buf = buf.slice(idx + 1)
        callbacks.onLine(line)
        idx = buf.indexOf('\n')
      }
    }

    this.streams.set(s, {
      onFrame: (frame) => {
        if (closed) return
        if (frame.err) {
          close(frame.err)
          return
        }
        if (frame.t === 'resp') {
          clearTimeout(firstFrameTimer)
          const st = frame.st ?? 200
          if (st === 401) {
            closed = true
            this.streams.delete(s)
            callbacks.onUnauthorized()
            return
          }
          if (st < 200 || st >= 300) {
            close(`HTTP ${st}`)
            return
          }
          if (!opened) {
            opened = true
            callbacks.onOpen()
          }
          pushBytes(frame.b)
          if (frame.eof) close()
        } else if (frame.t === 'chunk') {
          pushBytes(frame.b)
          if (frame.eof) close()
        } else if (frame.t === 'end') {
          pushBytes(frame.b)
          close()
        }
      },
      onClose: (err) => {
        if (!closed) {
          closed = true
          clearTimeout(firstFrameTimer)
          this.streams.delete(s)
          callbacks.onClose(err?.message)
        }
      }
    })

    const frame: E2EEInnerFrame = {
      t: 'req',
      s,
      m: 'GET',
      p: path,
      h: {
        ...headers,
        Accept: 'text/event-stream',
        'X-Frog-Device-Name': this.deviceName
      },
      ts: Math.floor(Date.now() / 1000)
    }

    this.sendFrame(frame).catch((err) => close(err instanceof Error ? err.message : String(err)))

    return {
      close: () => {
        if (closed) return
        closed = true
        clearTimeout(firstFrameTimer)
        this.streams.delete(s)
        this.sendFrame({ t: 'cancel', s }).catch(() => {})
      }
    }
  }

  openWebSocket(
    path: string,
    headers: Record<string, string>,
    callbacks: {
      onOpen: () => void
      onMessage: (text: string) => void
      onClose: (err?: string) => void
    }
  ): E2EEWsHandle {
    const s = this.nextStreamId()
    let closed = false

    const finishClose = (err?: string, notifyHost = false) => {
      if (closed) return
      closed = true
      this.streams.delete(s)
      if (notifyHost) {
        this.sendFrame({ t: 'ws_close', s, eof: true }).catch(() => {})
      }
      callbacks.onClose(err)
    }

    this.streams.set(s, {
      onFrame: (frame) => {
        if (closed) return
        if (frame.t === 'ws_opened') {
          callbacks.onOpen()
        } else if (frame.t === 'ws_msg') {
          if (frame.b) {
            callbacks.onMessage(Buffer.from(frame.b, 'base64').toString('utf8'))
          }
        } else if (frame.t === 'ws_close' || frame.t === 'end') {
          finishClose(frame.err, false)
        }
      },
      onClose: (err) => finishClose(err?.message, false)
    })

    this.sendFrame({
      t: 'ws_open',
      s,
      p: path,
      h: { ...headers, 'X-Frog-Device-Name': this.deviceName },
      ts: Math.floor(Date.now() / 1000)
    }).catch((err) => finishClose(err instanceof Error ? err.message : String(err), false))

    return {
      send: (data, isBinary = false) => {
        if (closed) return
        const buf = typeof data === 'string' ? Buffer.from(data, 'utf8') : data
        this.sendFrame({
          t: 'ws_msg',
          s,
          op: isBinary ? 'binary' : 'text',
          b: buf.toString('base64')
        }).catch(() => {})
      },
      close: () => finishClose(undefined, true)
    }
  }
}
