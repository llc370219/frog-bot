import { contextBridge, ipcRenderer } from 'electron'
import type { FrogBridgeAPI, GatewayEventPayload, HttpRequestOptions, StreamEventPayload } from '../shared/ipc'
import type { AppPreferences, GatewayFrame, RelayConfigState, ServerConfig } from '../shared/types'

const api: FrogBridgeAPI = {
  windowControls: {
    minimize: () => ipcRenderer.invoke('frog:win:minimize'),
    maximizeToggle: () => ipcRenderer.invoke('frog:win:maximize-toggle'),
    close: () => ipcRenderer.invoke('frog:win:close'),
    isMaximized: () => ipcRenderer.invoke('frog:win:is-maximized'),
    onMaximizeChange: (cb) => {
      const listener = (_event: Electron.IpcRendererEvent, maximized: boolean) => cb(maximized)
      ipcRenderer.on('frog:maximize-change', listener)
      return () => ipcRenderer.removeListener('frog:maximize-change', listener)
    },
    setBadgeCount: (count) => ipcRenderer.invoke('frog:win:badge', count),
    showNotification: (title, body) => ipcRenderer.invoke('frog:win:notify', title, body),
    openExternal: (url) => ipcRenderer.invoke('frog:win:open-external', url),
    showInFolder: (filePath) => ipcRenderer.invoke('frog:win:show-in-folder', filePath),
    openPath: (filePath) => ipcRenderer.invoke('frog:win:open-path', filePath),
    pickFiles: (options) => ipcRenderer.invoke('frog:win:pick-files', options),
    pickFolder: () => ipcRenderer.invoke('frog:win:pick-folder'),
    readLocalTextFile: (filePath, maxBytes) => ipcRenderer.invoke('frog:win:read-text-file', filePath, maxBytes),
    saveFileDialog: (defaultName, dataBase64) => ipcRenderer.invoke('frog:win:save-file', defaultName, dataBase64),
    getAppVersion: () => ipcRenderer.invoke('frog:win:version'),
    checkClientRelease: () => ipcRenderer.invoke('frog:win:check-release')
  },

  state: {
    load: () => ipcRenderer.invoke('frog:state:load'),
    saveServers: (servers: ServerConfig[]) => ipcRenderer.invoke('frog:state:save-servers', servers),
    savePrefs: (prefs: Partial<AppPreferences>) => ipcRenderer.invoke('frog:state:save-prefs', prefs),
    hasSession: (serverId: string) => ipcRenderer.invoke('frog:state:has-session', serverId),
    clearSession: (serverId: string) => ipcRenderer.invoke('frog:state:clear-session', serverId),
    discoverLocal: () => ipcRenderer.invoke('frog:state:discover-local'),
    parseE2EEUri: (uri: string) => ipcRenderer.invoke('frog:state:parse-e2ee', uri),
    normalizeUrl: (raw: string) => ipcRenderer.invoke('frog:state:normalize-url', raw)
  },

  net: {
    request: (opts: HttpRequestOptions) => ipcRenderer.invoke('frog:net:request', opts),
    login: (serverId, username, password) => ipcRenderer.invoke('frog:net:login', serverId, username, password),
    uploadFile: (serverId, path, filePath) => ipcRenderer.invoke('frog:net:upload-file', serverId, path, filePath),
    uploadBuffer: (serverId, path, fileName, mime, base64Data) =>
      ipcRenderer.invoke('frog:net:upload-buffer', serverId, path, fileName, mime, base64Data),
    resetTunnel: (serverId) => ipcRenderer.invoke('frog:net:reset-tunnel', serverId)
  },

  stream: {
    open: (streamId, serverId, path) => ipcRenderer.invoke('frog:stream:open', streamId, serverId, path),
    close: (streamId) => ipcRenderer.invoke('frog:stream:close', streamId),
    onEvent: (cb) => {
      const listener = (_event: Electron.IpcRendererEvent, payload: StreamEventPayload) => cb(payload)
      ipcRenderer.on('frog:stream-event', listener)
      return () => ipcRenderer.removeListener('frog:stream-event', listener)
    }
  },

  gateway: {
    connect: (serverId) => ipcRenderer.invoke('frog:gw:connect', serverId),
    disconnect: (serverId) => ipcRenderer.invoke('frog:gw:disconnect', serverId),
    send: (serverId, frame: GatewayFrame) => ipcRenderer.invoke('frog:gw:send', serverId, frame),
    onEvent: (cb) => {
      const listener = (_event: Electron.IpcRendererEvent, payload: GatewayEventPayload) => cb(payload)
      ipcRenderer.on('frog:gateway-event', listener)
      return () => ipcRenderer.removeListener('frog:gateway-event', listener)
    }
  },

  relay: {
    getState: () => ipcRenderer.invoke('frog:relay:state'),
    setEnabled: (enabled) => ipcRenderer.invoke('frog:relay:set-enabled', enabled),
    setServerEnabled: (serverId, on) => ipcRenderer.invoke('frog:relay:set-server', serverId, on),
    setBotEnabled: (serverId, botId, on) => ipcRenderer.invoke('frog:relay:set-bot', serverId, botId, on),
    updateTopology: (servers) => ipcRenderer.invoke('frog:relay:topology', servers),
    onStateChange: (cb) => {
      const listener = (_event: Electron.IpcRendererEvent, state: RelayConfigState) => cb(state)
      ipcRenderer.on('frog:relay-state', listener)
      return () => ipcRenderer.removeListener('frog:relay-state', listener)
    }
  }
}

contextBridge.exposeInMainWorld('frog', api)
