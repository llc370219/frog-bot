import { randomUUID } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import http from 'node:http'
import https from 'node:https'
import { basename, extname } from 'node:path'
import type { HttpRequestOptions, HttpResponseResult, LoginResult } from '../shared/ipc'
import type { Attachment, LocalHostDiscovery, ServerConfig } from '../shared/types'
import { E2EETunnel } from './e2ee'
import { getStore } from './store'

const MIME_MAP: Record<string, string> = {
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.gif': 'image/gif',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.pdf': 'application/pdf',
  '.txt': 'text/plain; charset=utf-8',
  '.md': 'text/markdown; charset=utf-8',
  '.json': 'application/json',
  '.csv': 'text/csv',
  '.yaml': 'text/yaml',
  '.yml': 'text/yaml',
  '.zip': 'application/zip'
}

export function guessMime(fileName: string): string {
  return MIME_MAP[extname(fileName).toLowerCase()] ?? 'application/octet-stream'
}

const httpAgent = new http.Agent({ keepAlive: true, maxSockets: 64 })
const httpsAgent = new https.Agent({ keepAlive: true, maxSockets: 64 })
const sseHttpAgent = new http.Agent({ keepAlive: true, maxSockets: 64 })
const sseHttpsAgent = new https.Agent({ keepAlive: true, maxSockets: 64 })

const tunnels = new Map<string, { uri: string; tunnel: E2EETunnel }>()

export function getTunnelForServer(server: ServerConfig): E2EETunnel | null {
  const uri = server.tunnelURI?.trim()
  if (!uri) return null
  const existing = tunnels.get(server.id)
  if (existing && existing.uri === uri) return existing.tunnel
  if (existing) existing.tunnel.reset()
  const tunnel = new E2EETunnel(uri)
  tunnels.set(server.id, { uri, tunnel })
  return tunnel
}

export function resetTunnelForServer(serverId: string): void {
  const existing = tunnels.get(serverId)
  if (existing) {
    existing.tunnel.reset()
    tunnels.delete(serverId)
  }
}

export function resetAllTunnels(): void {
  for (const [, entry] of tunnels) entry.tunnel.reset()
  tunnels.clear()
}

function joinUrl(baseUrl: string, path: string): URL {
  const cleanBase = baseUrl.replace(/\/+$/, '')
  const cleanPath = path.startsWith('/') ? path : '/' + path
  return new URL(cleanBase + cleanPath)
}

function extractSessionCookie(setCookie: string | string[] | undefined): string | null {
  if (!setCookie) return null
  const list = Array.isArray(setCookie) ? setCookie : [setCookie]
  for (const item of list) {
    const match = item.match(/(?:^|[;,]\s*)frogbot_session=([^;,\s]+)/)
    if (match && match[1]) return match[1]
  }
  return null
}

function parseErrorText(status: number, body: Buffer): string {
  const text = body.toString('utf8').trim()
  if (text) {
    try {
      const parsed = JSON.parse(text) as { error?: unknown }
      if (typeof parsed.error === 'string' && parsed.error.trim()) {
        return parsed.error.trim()
      }
    } catch {
      // not JSON
    }
    if (!text.startsWith('<')) {
      return text.slice(0, 200)
    }
  }
  return `HTTP ${status}`
}

function directRawRequest(
  url: URL,
  method: string,
  headers: Record<string, string>,
  body: Buffer | undefined,
  timeoutMs: number
): Promise<{ status: number; headers: http.IncomingHttpHeaders; body: Buffer }> {
  return new Promise((resolve, reject) => {
    const isHttps = url.protocol === 'https:'
    const mod = isHttps ? https : http
    const req = mod.request(
      url,
      {
        method,
        headers,
        agent: isHttps ? httpsAgent : httpAgent,
        timeout: timeoutMs
      },
      (res) => {
        const chunks: Buffer[] = []
        res.on('data', (c: Buffer) => chunks.push(c))
        res.on('end', () => {
          resolve({
            status: res.statusCode ?? 0,
            headers: res.headers,
            body: Buffer.concat(chunks)
          })
        })
        res.on('error', (err) => reject(err))
      }
    )

    req.on('timeout', () => {
      req.destroy(new Error('请求超时'))
    })
    req.on('error', (err) => reject(err))
    if (body && body.length > 0) {
      req.write(body)
    }
    req.end()
  })
}

export async function performHttpRequest(opts: HttpRequestOptions): Promise<HttpResponseResult> {
  const store = getStore()
  const server = store.getServer(opts.serverId)
  if (!server) {
    return { ok: false, status: 0, error: '未找到对应的服务器配置' }
  }

  const headers: Record<string, string> = {
    Accept: opts.rawBinary ? '*/*' : 'application/json'
  }
  const cookie = store.getCookie(server.id)
  if (cookie && !server.tunnelURI) {
    headers['Cookie'] = `frogbot_session=${cookie}`
  }

  let bodyBuf: Buffer | undefined
  if (opts.body !== undefined && opts.method !== 'GET') {
    bodyBuf = Buffer.from(JSON.stringify(opts.body), 'utf8')
    headers['Content-Type'] = 'application/json'
    headers['Content-Length'] = String(bodyBuf.length)
  }

  const timeoutMs = opts.timeoutMs ?? 30_000

  try {
    let status = 0
    let respBody: Buffer
    let contentType = ''

    const tunnel = getTunnelForServer(server)
    if (tunnel) {
      const res = await tunnel.request(opts.method, opts.path, headers, bodyBuf, timeoutMs)
      status = res.status
      respBody = res.body
      const ctKey = Object.keys(res.headers).find((k) => k.toLowerCase() === 'content-type')
      contentType = ctKey ? res.headers[ctKey] : ''
    } else {
      const url = joinUrl(server.url, opts.path)
      const res = await directRawRequest(url, opts.method, headers, bodyBuf, timeoutMs)
      status = res.status
      respBody = res.body
      const ct = res.headers['content-type']
      contentType = Array.isArray(ct) ? ct[0] : (ct ?? '')
    }

    if (status < 200 || status >= 300) {
      return {
        ok: false,
        status,
        error: parseErrorText(status, respBody)
      }
    }

    if (opts.rawBinary) {
      return {
        ok: true,
        status,
        binaryBase64: respBody.toString('base64'),
        contentType
      }
    }

    const text = respBody.toString('utf8').trim()
    if (!text) {
      return { ok: true, status, data: {} }
    }
    let parsed: unknown
    try {
      parsed = JSON.parse(text)
    } catch {
      return { ok: true, status, data: text }
    }

    // Check 200-with-error semantics on write requests
    if (
      opts.method !== 'GET' &&
      parsed &&
      typeof parsed === 'object' &&
      !Array.isArray(parsed) &&
      typeof (parsed as { error?: unknown }).error === 'string' &&
      (parsed as { error: string }).error.trim()
    ) {
      return {
        ok: false,
        status: 400,
        error: (parsed as { error: string }).error.trim()
      }
    }

    return { ok: true, status, data: parsed, contentType }
  } catch (err) {
    return {
      ok: false,
      status: 0,
      error: err instanceof Error ? err.message : String(err)
    }
  }
}

export async function performLogin(serverId: string, username: string, password: string): Promise<LoginResult> {
  const store = getStore()
  const server = store.getServer(serverId)
  if (!server) return { ok: false, status: 0, error: '未找到服务器' }
  if (server.tunnelURI) return { ok: true, status: 200 }

  const bodyBuf = Buffer.from(JSON.stringify({ username, password }), 'utf8')
  const headers: Record<string, string> = {
    Accept: 'application/json',
    'Content-Type': 'application/json',
    'Content-Length': String(bodyBuf.length)
  }

  try {
    const url = joinUrl(server.url, '/api/auth/login')
    const res = await directRawRequest(url, 'POST', headers, bodyBuf, 20_000)
    if (res.status < 200 || res.status >= 300) {
      return { ok: false, status: res.status, error: parseErrorText(res.status, res.body) }
    }
    const cookie = extractSessionCookie(res.headers['set-cookie'])
    if (cookie) {
      store.setCookie(server.id, cookie)
    }
    return { ok: true, status: res.status }
  } catch (err) {
    return { ok: false, status: 0, error: err instanceof Error ? err.message : String(err) }
  }
}

function buildMultipartBody(fileName: string, mime: string, fileData: Buffer): { boundary: string; body: Buffer } {
  const boundary = `frogbot-${randomUUID()}`
  const safeName = fileName.replace(/"/g, '_')
  const header = Buffer.from(
    `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="${safeName}"\r\nContent-Type: ${mime || 'application/octet-stream'}\r\n\r\n`,
    'utf8'
  )
  const footer = Buffer.from(`\r\n--${boundary}--\r\n`, 'utf8')
  return { boundary, body: Buffer.concat([header, fileData, footer]) }
}

export async function performUploadBuffer(
  serverId: string,
  path: string,
  fileName: string,
  mime: string,
  fileData: Buffer
): Promise<{ ok: boolean; attachment?: Attachment; error?: string }> {
  const store = getStore()
  const server = store.getServer(serverId)
  if (!server) return { ok: false, error: '未找到服务器' }

  const { boundary, body } = buildMultipartBody(fileName, mime || guessMime(fileName), fileData)
  const headers: Record<string, string> = {
    Accept: 'application/json',
    'Content-Type': `multipart/form-data; boundary=${boundary}`,
    'Content-Length': String(body.length)
  }
  const cookie = store.getCookie(server.id)
  if (cookie && !server.tunnelURI) {
    headers['Cookie'] = `frogbot_session=${cookie}`
  }

  try {
    let status = 0
    let respBody: Buffer
    const tunnel = getTunnelForServer(server)
    if (tunnel) {
      const res = await tunnel.request('POST', path, headers, body, 300_000)
      status = res.status
      respBody = res.body
    } else {
      const url = joinUrl(server.url, path)
      const res = await directRawRequest(url, 'POST', headers, body, 300_000)
      status = res.status
      respBody = res.body
    }

    if (status < 200 || status >= 300) {
      return { ok: false, error: parseErrorText(status, respBody) }
    }
    const parsed = JSON.parse(respBody.toString('utf8')) as Attachment[] | { error?: string }
    if (!Array.isArray(parsed)) {
      if (parsed && typeof parsed.error === 'string' && parsed.error) {
        return { ok: false, error: parsed.error }
      }
      return { ok: false, error: '上传返回格式异常' }
    }
    if (!parsed[0]) return { ok: false, error: '服务端未返回附件信息' }
    return { ok: true, attachment: parsed[0] }
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : String(err) }
  }
}

export async function performUploadFile(
  serverId: string,
  path: string,
  filePath: string
): Promise<{ ok: boolean; attachment?: Attachment; error?: string }> {
  try {
    const data = await readFile(filePath)
    const name = basename(filePath)
    return await performUploadBuffer(serverId, path, name, guessMime(name), data)
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : String(err) }
  }
}

export interface ManagedSseHandle {
  close: () => void
}

export function openManagedSSE(
  serverId: string,
  path: string,
  callbacks: {
    onOpen: () => void
    onLine: (line: string) => void
    onUnauthorized: () => void
    onClose: (err?: string) => void
  }
): ManagedSseHandle {
  const store = getStore()
  const server = store.getServer(serverId)
  if (!server) {
    queueMicrotask(() => callbacks.onClose('服务器不存在'))
    return { close: () => {} }
  }

  const headers: Record<string, string> = {
    Accept: 'text/event-stream',
    'Cache-Control': 'no-cache'
  }
  const cookie = store.getCookie(server.id)
  if (cookie && !server.tunnelURI) {
    headers['Cookie'] = `frogbot_session=${cookie}`
  }

  const tunnel = getTunnelForServer(server)
  if (tunnel) {
    return tunnel.openSSE(path, headers, callbacks)
  }

  let closed = false
  let req: http.ClientRequest | null = null
  let idleTimer: NodeJS.Timeout | null = null

  const resetIdle = () => {
    if (idleTimer) clearTimeout(idleTimer)
    idleTimer = setTimeout(() => {
      if (!closed) {
        finish('SSE 心跳超时')
      }
    }, 90_000)
  }

  const finish = (err?: string) => {
    if (closed) return
    closed = true
    if (idleTimer) clearTimeout(idleTimer)
    if (req) {
      try {
        req.destroy()
      } catch {
        // ignore
      }
      req = null
    }
    callbacks.onClose(err)
  }

  try {
    const url = joinUrl(server.url, path)
    const isHttps = url.protocol === 'https:'
    const mod = isHttps ? https : http
    resetIdle()

    req = mod.request(
      url,
      {
        method: 'GET',
        headers,
        agent: isHttps ? sseHttpsAgent : sseHttpAgent
      },
      (res) => {
        if (closed) {
          res.destroy()
          return
        }
        const st = res.statusCode ?? 0
        if (st === 401) {
          closed = true
          if (idleTimer) clearTimeout(idleTimer)
          res.destroy()
          callbacks.onUnauthorized()
          return
        }
        if (st < 200 || st >= 300) {
          res.destroy()
          finish(`HTTP ${st}`)
          return
        }

        callbacks.onOpen()
        let buf = ''
        res.setEncoding('utf8')
        res.on('data', (chunk: string) => {
          if (closed) return
          resetIdle()
          buf += chunk
          let idx = buf.indexOf('\n')
          while (idx >= 0) {
            const line = buf.slice(0, idx).replace(/\r$/, '')
            buf = buf.slice(idx + 1)
            callbacks.onLine(line)
            idx = buf.indexOf('\n')
          }
        })
        res.on('end', () => finish())
        res.on('error', (err) => finish(err.message))
      }
    )

    req.on('error', (err) => finish(err.message))
    req.end()
  } catch (err) {
    queueMicrotask(() => finish(err instanceof Error ? err.message : String(err)))
  }

  return {
    close: () => {
      if (closed) return
      closed = true
      if (idleTimer) clearTimeout(idleTimer)
      if (req) {
        try {
          req.destroy()
        } catch {
          // ignore
        }
        req = null
      }
    }
  }
}

export async function discoverLocalHost(): Promise<LocalHostDiscovery | null> {
  const ports = [8080, 8081, 8082, 8083, 8084, 8085, 8086, 8087, 8088, 8089]
  for (const port of ports) {
    const base = `http://127.0.0.1:${port}`
    try {
      const health = await directRawRequest(new URL(`${base}/api/health`), 'GET', { Accept: 'application/json' }, undefined, 700)
      if (health.status !== 200) continue
      const hJson = JSON.parse(health.body.toString('utf8')) as { ok?: boolean; status?: string; version?: string }
      if (!hJson.ok && hJson.status !== 'ok') continue

      let authRequired = false
      let authenticated = true
      let username: string | undefined
      try {
        const me = await directRawRequest(new URL(`${base}/api/auth/me`), 'GET', { Accept: 'application/json' }, undefined, 700)
        if (me.status === 200) {
          const mJson = JSON.parse(me.body.toString('utf8')) as {
            enabled?: boolean
            authenticated?: boolean
            username?: string
          }
          authRequired = Boolean(mJson.enabled)
          authenticated = mJson.authenticated !== false
          username = mJson.username
        }
      } catch {
        // 404 or old host -> assume no auth
      }

      return {
        port,
        url: base,
        version: hJson.version ?? '',
        authRequired,
        authenticated,
        username
      }
    } catch {
      // port not listening
    }
  }
  return null
}
