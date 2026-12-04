import {
  app,
  BrowserWindow,
  dialog,
  ipcMain,
  Menu,
  nativeImage,
  nativeTheme,
  Notification,
  protocol,
  shell,
  Tray
} from 'electron'
import { existsSync, statSync } from 'node:fs'
import { readFile, writeFile } from 'node:fs/promises'
import https from 'node:https'
import { basename, join, normalize, resolve } from 'node:path'
import type { GatewayEventPayload, HttpRequestOptions, StreamEventPayload } from '../shared/ipc'
import type { AppPreferences, GatewayFrame, ServerConfig } from '../shared/types'
import { isSemverNewer, parseSemver } from '../shared/version'
import { parseE2EEUri } from './e2ee'
import { GatewayManager } from './gateway'
import {
  discoverLocalHost,
  ManagedSseHandle,
  openManagedSSE,
  performHttpRequest,
  performLogin,
  performUploadBuffer,
  performUploadFile,
  resetAllTunnels,
  resetTunnelForServer
} from './http'
import { RelayManager, type RelayServerTopology } from './relay'
import { getStore, normalizeServerInput } from './store'

// Disable Windows HDR / 10-bit scRGB DirectComposition swapchains so the app always renders in standard 8-bit sRGB SDR
if (process.platform === 'win32') {
  app.commandLine.appendSwitch('force-color-profile', 'srgb')
  app.commandLine.appendSwitch('disable-direct-composition')
  app.commandLine.appendSwitch('disable-features', 'HlgPqSdrRelative')
}
nativeTheme.themeSource = 'dark'

protocol.registerSchemesAsPrivileged([
  {
    scheme: 'frog-asset',
    privileges: {
      standard: true,
      secure: true,
      supportFetchAPI: true,
      corsEnabled: true
    }
  }
])

let mainWin: BrowserWindow | null = null
let tray: Tray | null = null
let isQuitting = false

const activeStreams = new Map<string, ManagedSseHandle>()

const gatewayManager = new GatewayManager((ev: GatewayEventPayload) => {
  if (mainWin && !mainWin.isDestroyed()) {
    mainWin.webContents.send('frog:gateway-event', ev)
  }
})

const relayManager = new RelayManager((state) => {
  if (mainWin && !mainWin.isDestroyed()) {
    mainWin.webContents.send('frog:relay-state', state)
  }
})

function resolveAssetsRoot(): string {
  const candidates = app.isPackaged
    ? [
        resolve(process.resourcesPath || '', 'assets'),
        resolve(app.getAppPath(), 'assets'),
        resolve(__dirname, '../../../../assets')
      ]
    : [
        resolve(__dirname, '../../../../assets'),
        resolve(process.resourcesPath || '', 'assets'),
        resolve(app.getAppPath(), '../../assets'),
        resolve(process.cwd(), '../../assets'),
        resolve(process.cwd(), 'assets')
      ]
  for (const dir of candidates) {
    if (existsSync(join(dir, 'frog.png'))) return dir
  }
  return candidates[0]
}

const ASSETS_ROOT = resolveAssetsRoot()

function registerAssetProtocol(): void {
  protocol.handle('frog-asset', async (request) => {
    try {
      const url = new URL(request.url)
      // frog-asset://app/frog.png or frog-asset://app/bot-avatars/avatar-001.webp
      const rawRel = decodeURIComponent(url.pathname).replace(/^\/+/, '')
      const safeRel = normalize(rawRel).replace(/^(\.\.[/\\])+/, '')
      const fullPath = resolve(ASSETS_ROOT, safeRel)
      if (!fullPath.startsWith(ASSETS_ROOT) || !existsSync(fullPath)) {
        return new Response('Not Found', { status: 404 })
      }
      const data = await readFile(fullPath)
      const ext = fullPath.toLowerCase()
      const contentType = ext.endsWith('.webp')
        ? 'image/webp'
        : ext.endsWith('.png')
          ? 'image/png'
          : ext.endsWith('.svg')
            ? 'image/svg+xml'
            : 'application/octet-stream'
      return new Response(new Uint8Array(data), {
        status: 200,
        headers: {
          'Content-Type': contentType,
          'Cache-Control': 'public, max-age=31536000, immutable'
        }
      })
    } catch {
      return new Response('Error', { status: 500 })
    }
  })
}

function createTray(): void {
  if (tray) return
  const iconPath = join(ASSETS_ROOT, 'frog.png')
  const icon = existsSync(iconPath) ? nativeImage.createFromPath(iconPath).resize({ width: 18, height: 18 }) : nativeImage.createEmpty()
  tray = new Tray(icon)
  tray.setToolTip('Frog Bot')
  const menu = Menu.buildFromTemplate([
    {
      label: '打开 Frog Bot',
      click: () => {
        if (!mainWin || mainWin.isDestroyed()) {
          createWindow()
        } else {
          mainWin.show()
          mainWin.focus()
        }
      }
    },
    { type: 'separator' },
    {
      label: '退出 Frog Bot',
      click: () => {
        isQuitting = true
        app.quit()
      }
    }
  ])
  tray.setContextMenu(menu)
  tray.on('double-click', () => {
    if (!mainWin || mainWin.isDestroyed()) createWindow()
    else {
      mainWin.show()
      mainWin.focus()
    }
  })
}

function createWindow(): void {
  const iconPath = join(ASSETS_ROOT, 'frog.png')
  const win = new BrowserWindow({
    width: 1440,
    height: 900,
    minWidth: 1080,
    minHeight: 680,
    show: true,
    frame: false,
    title: 'frog',
    backgroundColor: '#19191b',
    icon: existsSync(iconPath) ? iconPath : undefined,
    webPreferences: {
      preload: join(__dirname, '../preload/index.js'),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false
    }
  })

  mainWin = win

  const reveal = () => {
    if (win.isDestroyed()) return
    if (win.isMinimized()) win.restore()
    win.show()
    win.focus()
  }

  win.on('ready-to-show', reveal)
  win.webContents.once('did-finish-load', () => {
    reveal()
    // Second show() overcomes Windows STARTUPINFO wShowWindow=SW_HIDE when launched from background shells
    setTimeout(reveal, 150)
  })
  win.webContents.on('did-fail-load', (_e, code, desc, url) => {
    console.error('[frog] did-fail-load:', code, desc, url)
  })
  win.on('maximize', () => win.webContents.send('frog:maximize-change', true))
  win.on('unmaximize', () => win.webContents.send('frog:maximize-change', false))

  win.on('close', (event) => {
    const prefs = getStore().getPrefs()
    if (!isQuitting && prefs.keepRunning) {
      event.preventDefault()
      win.hide()
      createTray()
    }
  })

  win.webContents.setWindowOpenHandler(({ url }) => {
    void shell.openExternal(url)
    return { action: 'deny' }
  })

  if (process.env.ELECTRON_RENDERER_URL) {
    void win.loadURL(process.env.ELECTRON_RENDERER_URL)
  } else {
    void win.loadFile(join(__dirname, '../renderer/index.html'))
  }
}

function fetchLatestGithubRelease(includePrerelease: boolean): Promise<{ tag?: string; url?: string; error?: string }> {
  return new Promise((resolvePromise) => {
    const req = https.get(
      'https://api.github.com/repos/llc370219/frog-bot/releases?per_page=25',
      {
        headers: {
          'User-Agent': 'frog-windows',
          Accept: 'application/vnd.github+json'
        },
        timeout: 10_000
      },
      (res) => {
        const chunks: Buffer[] = []
        res.on('data', (c: Buffer) => chunks.push(c))
        res.on('end', () => {
          if ((res.statusCode ?? 0) !== 200) {
            resolvePromise({ error: `GitHub API HTTP ${res.statusCode}` })
            return
          }
          try {
            const list = JSON.parse(Buffer.concat(chunks).toString('utf8')) as Array<{
              tag_name?: string
              html_url?: string
              draft?: boolean
              prerelease?: boolean
              assets?: Array<{ name?: string }>
            }>
            if (!Array.isArray(list)) {
              resolvePromise({ error: '解析版本信息失败' })
              return
            }
            const candidates = list.filter((rel) => {
              if (!rel || rel.draft || !rel.tag_name) return false
              if (!parseSemver(rel.tag_name)) return false
              const isPre = Boolean(rel.prerelease) || rel.tag_name.includes('-')
              if (!includePrerelease && isPre) return false
              const hasWinAsset = (rel.assets ?? []).some((a) =>
                /(win|windows).*\.(exe|zip)$/i.test(a.name ?? '')
              )
              return hasWinAsset || rel.tag_name.startsWith('clients-v')
            })
            let best: { tag: string; url?: string } | null = null
            for (const rel of candidates) {
              const tag = rel.tag_name!
              if (!best || isSemverNewer(best.tag, tag)) {
                best = { tag, url: rel.html_url }
              }
            }
            if (!best) {
              resolvePromise({})
              return
            }
            resolvePromise({ tag: best.tag, url: best.url })
          } catch {
            resolvePromise({ error: '解析版本信息失败' })
          }
        })
      }
    )
    req.on('timeout', () => {
      req.destroy()
      resolvePromise({ error: '检查更新超时' })
    })
    req.on('error', (err) => resolvePromise({ error: err.message }))
  })
}

function registerIpcHandlers(): void {
  // Window Controls
  ipcMain.handle('frog:win:minimize', () => {
    mainWin?.minimize()
  })
  ipcMain.handle('frog:win:maximize-toggle', () => {
    if (!mainWin) return false
    if (mainWin.isMaximized()) {
      mainWin.unmaximize()
      return false
    } else {
      mainWin.maximize()
      return true
    }
  })
  ipcMain.handle('frog:win:close', () => {
    mainWin?.close()
  })
  ipcMain.handle('frog:win:is-maximized', () => {
    return mainWin?.isMaximized() ?? false
  })
  ipcMain.handle('frog:win:badge', (_e, count: number) => {
    if (!mainWin || mainWin.isDestroyed()) return
    const prefs = getStore().getPrefs()
    if (!prefs.dockBadge || count <= 0) {
      mainWin.setOverlayIcon(null, '')
      return
    }
    const label = count > 99 ? '99+' : String(count)
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><circle cx="16" cy="16" r="15" fill="#2f76f6"/><text x="16" y="21" text-anchor="middle" fill="#ffffff" font-family="Segoe UI,sans-serif" font-size="${count > 99 ? 11 : 15}" font-weight="700">${label}</text></svg>`
    const img = nativeImage.createFromDataURL(`data:image/svg+xml;base64,${Buffer.from(svg).toString('base64')}`)
    mainWin.setOverlayIcon(img, `${count} 条未读`)
  })
  ipcMain.handle('frog:win:notify', (_e, title: string, body: string) => {
    if (!Notification.isSupported()) return
    const n = new Notification({ title, body })
    n.on('click', () => {
      if (mainWin && !mainWin.isDestroyed()) {
        mainWin.show()
        mainWin.focus()
      }
    })
    n.show()
  })
  ipcMain.handle('frog:win:open-external', async (_e, url: string) => {
    await shell.openExternal(url)
  })
  ipcMain.handle('frog:win:show-in-folder', (_e, filePath: string) => {
    shell.showItemInFolder(filePath)
  })
  ipcMain.handle('frog:win:open-path', async (_e, filePath: string) => {
    await shell.openPath(filePath)
  })
  ipcMain.handle(
    'frog:win:pick-files',
    async (_e, options?: { multiple?: boolean; filters?: { name: string; extensions: string[] }[] }) => {
      if (!mainWin) return []
      const res = await dialog.showOpenDialog(mainWin, {
        properties: options?.multiple === false ? ['openFile'] : ['openFile', 'multiSelections'],
        filters: options?.filters
      })
      return res.canceled ? [] : res.filePaths
    }
  )
  ipcMain.handle('frog:win:pick-folder', async () => {
    if (!mainWin) return null
    const res = await dialog.showOpenDialog(mainWin, {
      properties: ['openDirectory']
    })
    return res.canceled || !res.filePaths[0] ? null : res.filePaths[0]
  })
  ipcMain.handle('frog:win:read-text-file', async (_e, filePath: string, maxBytes = 1_500_000) => {
    try {
      const st = statSync(filePath)
      if (st.size > maxBytes) return null
      const content = await readFile(filePath, 'utf8')
      return { name: basename(filePath), content, size: st.size }
    } catch {
      return null
    }
  })
  ipcMain.handle('frog:win:save-file', async (_e, defaultName: string, dataBase64: string) => {
    if (!mainWin) return false
    const res = await dialog.showSaveDialog(mainWin, { defaultPath: defaultName })
    if (res.canceled || !res.filePath) return false
    await writeFile(res.filePath, Buffer.from(dataBase64, 'base64'))
    return true
  })
  ipcMain.handle('frog:win:version', () => app.getVersion())
  ipcMain.handle('frog:win:check-release', async () => {
    const current = app.getVersion()
    const includePrerelease = current.includes('-')
    const latest = await fetchLatestGithubRelease(includePrerelease)
    if (latest.error || !latest.tag) {
      return { current, hasUpdate: false, error: latest.error }
    }
    const hasUpdate = !current.includes('dev') && isSemverNewer(current, latest.tag)
    return { current, latest: latest.tag, releaseUrl: latest.url, hasUpdate }
  })

  // State & Config
  ipcMain.handle('frog:state:load', () => {
    const store = getStore()
    return {
      servers: store.getServers(),
      prefs: store.getPrefs(),
      relay: relayManager.getState()
    }
  })
  ipcMain.handle('frog:state:save-servers', (_e, servers: ServerConfig[]) => {
    getStore().setServers(servers)
  })
  ipcMain.handle('frog:state:save-prefs', (_e, patch: Partial<AppPreferences>) => {
    const updated = getStore().updatePrefs(patch)
    if (patch.openAtLogin !== undefined && app.isPackaged) {
      try {
        app.setLoginItemSettings({ openAtLogin: patch.openAtLogin })
      } catch {
        // ignore on non-packaged
      }
    }
    return updated
  })
  ipcMain.handle('frog:state:has-session', (_e, serverId: string) => {
    const store = getStore()
    const server = store.getServer(serverId)
    if (!server) return false
    if (server.tunnelURI) return true
    return Boolean(store.getCookie(serverId))
  })
  ipcMain.handle('frog:state:clear-session', (_e, serverId: string) => {
    getStore().clearCookie(serverId)
  })
  ipcMain.handle('frog:state:discover-local', () => discoverLocalHost())
  ipcMain.handle('frog:state:parse-e2ee', (_e, uri: string) => {
    try {
      const cfg = parseE2EEUri(uri)
      return {
        valid: true,
        name: cfg.name,
        hostId: cfg.hostID,
        peerId: cfg.peerID,
        hasLan: Boolean(cfg.lanAddr),
        hasRelay: Boolean(cfg.relayURL)
      }
    } catch (err) {
      return { valid: false, error: err instanceof Error ? err.message : String(err) }
    }
  })
  ipcMain.handle('frog:state:normalize-url', (_e, raw: string) => normalizeServerInput(raw))

  // Net & Upload
  ipcMain.handle('frog:net:request', (_e, opts: HttpRequestOptions) => performHttpRequest(opts))
  ipcMain.handle('frog:net:login', (_e, serverId: string, username: string, password: string) =>
    performLogin(serverId, username, password)
  )
  ipcMain.handle('frog:net:upload-file', (_e, serverId: string, path: string, filePath: string) =>
    performUploadFile(serverId, path, filePath)
  )
  ipcMain.handle(
    'frog:net:upload-buffer',
    (_e, serverId: string, path: string, fileName: string, mime: string, base64Data: string) =>
      performUploadBuffer(serverId, path, fileName, mime, Buffer.from(base64Data, 'base64'))
  )
  ipcMain.handle('frog:net:reset-tunnel', (_e, serverId: string) => {
    resetTunnelForServer(serverId)
  })

  // SSE Streaming
  ipcMain.handle('frog:stream:open', (_e, streamId: string, serverId: string, path: string) => {
    const existing = activeStreams.get(streamId)
    if (existing) {
      existing.close()
      activeStreams.delete(streamId)
    }
    const emit = (payload: StreamEventPayload) => {
      if (mainWin && !mainWin.isDestroyed()) {
        mainWin.webContents.send('frog:stream-event', payload)
      }
    }
    const handle = openManagedSSE(serverId, path, {
      onOpen: () => emit({ streamId, kind: 'open' }),
      onLine: (line) => emit({ streamId, kind: 'data', line }),
      onUnauthorized: () => {
        activeStreams.delete(streamId)
        emit({ streamId, kind: 'unauthorized' })
      },
      onClose: (error) => {
        activeStreams.delete(streamId)
        emit({ streamId, kind: 'close', error })
      }
    })
    activeStreams.set(streamId, handle)
  })
  ipcMain.handle('frog:stream:close', (_e, streamId: string) => {
    const handle = activeStreams.get(streamId)
    if (handle) {
      handle.close()
      activeStreams.delete(streamId)
    }
  })

  // V2 Gateway WebSocket
  ipcMain.handle('frog:gw:connect', (_e, serverId: string) => {
    gatewayManager.connect(serverId)
  })
  ipcMain.handle('frog:gw:disconnect', (_e, serverId: string) => {
    gatewayManager.disconnect(serverId)
  })
  ipcMain.handle('frog:gw:send', (_e, serverId: string, frame: GatewayFrame) => {
    gatewayManager.send(serverId, frame)
  })

  // Relay
  ipcMain.handle('frog:relay:state', () => relayManager.getState())
  ipcMain.handle('frog:relay:set-enabled', (_e, enabled: boolean) => relayManager.setEnabled(enabled))
  ipcMain.handle('frog:relay:set-server', (_e, serverId: string, on: boolean) =>
    relayManager.setServerEnabled(serverId, on)
  )
  ipcMain.handle('frog:relay:set-bot', (_e, serverId: string, botId: string, on: boolean) =>
    relayManager.setBotEnabled(serverId, botId, on)
  )
  ipcMain.handle('frog:relay:topology', (_e, servers: RelayServerTopology[]) => {
    relayManager.updateTopology(servers)
  })
}

const gotLock = app.requestSingleInstanceLock()
if (!gotLock) {
  app.quit()
} else {
  app.on('second-instance', () => {
    if (mainWin) {
      if (mainWin.isMinimized()) mainWin.restore()
      mainWin.show()
      mainWin.focus()
    }
  })

  app.whenReady().then(() => {
    registerAssetProtocol()
    registerIpcHandlers()
    createWindow()
    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) createWindow()
    })
  })
}

app.on('before-quit', async (event) => {
  if (!isQuitting) {
    event.preventDefault()
    isQuitting = true
    for (const [, h] of activeStreams) h.close()
    activeStreams.clear()
    gatewayManager.disconnectAll()
    try {
      await relayManager.shutdown()
    } catch {
      // ignore
    }
    resetAllTunnels()
    app.quit()
  }
})

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin' && isQuitting) {
    app.quit()
  } else if (process.platform !== 'darwin' && !getStore().getPrefs().keepRunning) {
    isQuitting = true
    app.quit()
  }
})
