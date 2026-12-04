import {
  botBasePath,
  type AggregatedSchedule,
  type AgyDirBrowseResult,
  type AgyDirEntry,
  type AgyFileEntry,
  type AgyGitWorktree,
  type AgyProject,
  type AgySessionSummary,
  type AgyStatus,
  type APISettings,
  type Attachment,
  type AuthInfo,
  type BotFocusResponse,
  type BotInfo,
  type BotMemoryView,
  type BotProfile,
  type BotWorkspaceConfig,
  type ChannelProbe,
  type CLIAuthItem,
  type CLIAuthSession,
  type DeviceGroup,
  type KnowledgeDoc,
  type KnowledgeDraftPayload,
  type KnowledgeListResult,
  type Memo,
  type MemoDraft,
  type PersonalCalendarEvent,
  type PrivilegeStatus,
  type ProxySavePayload,
  type ProxyStatus,
  type RoutesPayload,
  type Schedule,
  type ScheduleDraftPayload,
  type UpdateStatus,
  type UsageSummaryResponse,
  type V2CLIDiffReport,
  type V2CLIMergeResult,
  type V2StatusResponse
} from '@shared/types'

export class ApiError extends Error {
  status: number
  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

type UnauthorizedHandler = (serverId: string) => void
let onUnauthorizedGlobal: UnauthorizedHandler | null = null

export function setUnauthorizedHandler(fn: UnauthorizedHandler): void {
  onUnauthorizedGlobal = fn
}

async function req<T>(
  serverId: string,
  method: 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE',
  path: string,
  body?: unknown,
  timeoutMs?: number
): Promise<T> {
  const res = await window.frog.net.request({ serverId, method, path, body, timeoutMs })
  if (!res.ok) {
    if (res.status === 401 && onUnauthorizedGlobal) {
      onUnauthorizedGlobal(serverId)
    }
    throw new ApiError(res.status, res.error || `HTTP ${res.status}`)
  }
  return res.data as T
}

async function reqArray<T>(serverId: string, path: string, timeoutMs?: number): Promise<T[]> {
  const data = await req<T[] | null>(serverId, 'GET', path, undefined, timeoutMs)
  return Array.isArray(data) ? data : []
}

async function reqBinary(
  serverId: string,
  path: string,
  timeoutMs?: number
): Promise<{ base64: string; contentType: string }> {
  const res = await window.frog.net.request({
    serverId,
    method: 'GET',
    path,
    rawBinary: true,
    timeoutMs: timeoutMs ?? 60_000
  })
  if (!res.ok) {
    if (res.status === 401 && onUnauthorizedGlobal) {
      onUnauthorizedGlobal(serverId)
    }
    throw new ApiError(res.status, res.error || `HTTP ${res.status}`)
  }
  return { base64: res.binaryBase64 ?? '', contentType: res.contentType ?? 'application/octet-stream' }
}

export const api = {
  // Auth & Host
  async getAuthMe(serverId: string): Promise<AuthInfo> {
    try {
      return await req<AuthInfo>(serverId, 'GET', '/api/auth/me', undefined, 10_000)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) {
        return { enabled: false, authenticated: true }
      }
      throw e
    }
  },

  async login(serverId: string, username: string, password: string): Promise<void> {
    const res = await window.frog.net.login(serverId, username, password)
    if (!res.ok) throw new ApiError(res.status, res.error || '登录失败')
  },

  async logout(serverId: string): Promise<void> {
    await req(serverId, 'POST', '/api/auth/logout', {}).catch(() => {})
    await window.frog.state.clearSession(serverId)
  },

  async changePassword(serverId: string, oldPassword: string, newPassword: string): Promise<void> {
    await req(serverId, 'POST', '/api/auth/password', {
      old_password: oldPassword,
      new_password: newPassword
    })
  },

  async getDevices(serverId: string): Promise<DeviceGroup[]> {
    try {
      return await reqArray<DeviceGroup>(serverId, '/api/devices', 15_000)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) {
        const bots = await reqArray<BotProfile>(serverId, '/api/bots', 15_000)
        return [{ id: 'local', name: '本机', online: true, bots }]
      }
      throw e
    }
  },

  createBot(serverId: string, device: string, name: string, instructions: string) {
    const path = !device || device === 'local' ? '/api/bots' : `/api/devices/${encodeURIComponent(device)}/bots`
    return req<{ id: string }>(serverId, 'POST', path, { name, instructions })
  },

  updateBot(serverId: string, botId: string, name: string, instructions: string) {
    return req(serverId, 'PATCH', `/api/bots/${encodeURIComponent(botId)}`, { name, instructions })
  },

  deleteBot(serverId: string, botId: string, purge = false) {
    const q = purge ? '?purge=1' : ''
    return req(serverId, 'DELETE', `/api/bots/${encodeURIComponent(botId)}${q}`, {})
  },

  getUpdateStatus(serverId: string, channel?: string) {
    const q = channel ? `?channel=${encodeURIComponent(channel)}` : ''
    return req<UpdateStatus>(serverId, 'GET', `/api/update${q}`)
  },

  applyUpdate(serverId: string, channel: string, version: string, password: string) {
    return req(serverId, 'POST', '/api/update/apply', { channel, version, password }, 120_000)
  },

  getPrivilegeStatus(serverId: string) {
    return req<PrivilegeStatus>(serverId, 'GET', '/api/settings/privilege')
  },

  postPrivilege(serverId: string, action: string, password?: string) {
    return req<PrivilegeStatus>(serverId, 'POST', '/api/settings/privilege', { action, password })
  },

  async getUsageSummary(serverId: string): Promise<UsageSummaryResponse> {
    try {
      const res = await req<UsageSummaryResponse>(serverId, 'GET', '/api/usage/summary', undefined, 15_000)
      return { items: Array.isArray(res?.items) ? res.items : [] }
    } catch {
      return { items: [] }
    }
  },

  async getAllWorkspaceConfigs(serverId: string): Promise<Record<string, BotWorkspaceConfig>> {
    try {
      const res = await req<Record<string, BotWorkspaceConfig> | null>(serverId, 'GET', '/api/workspace-configs', undefined, 15_000)
      return res && typeof res === 'object' ? res : {}
    } catch {
      return {}
    }
  },

  // Bot endpoints
  getBotInfo(serverId: string, device: string, bot: string) {
    return req<BotInfo>(serverId, 'GET', `${botBasePath(device, bot)}/info`)
  },

  sendMessage(serverId: string, device: string, bot: string, text: string, files: Attachment[] = []) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/messages`, { text, files })
  },

  stopBot(serverId: string, device: string, bot: string, replyOnly = false) {
    const q = replyOnly ? '?scope=reply' : ''
    return req(serverId, 'POST', `${botBasePath(device, bot)}/stop${q}`, {})
  },

  reactMessage(serverId: string, device: string, bot: string, msgId: string, emoji: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/messages/${encodeURIComponent(msgId)}/react`, { emoji })
  },

  taskAction(serverId: string, device: string, bot: string, taskId: string, action: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/tasks/${encodeURIComponent(taskId)}/${action}`, {})
  },

  decideApproval(
    serverId: string,
    device: string,
    bot: string,
    approvalId: string,
    decision: string,
    password?: string,
    grantMinutes?: number
  ) {
    const body: Record<string, unknown> = { decision }
    if (password !== undefined) body.password = password
    if (grantMinutes !== undefined) body.grant_minutes = grantMinutes
    return req(serverId, 'POST', `${botBasePath(device, bot)}/approvals/${encodeURIComponent(approvalId)}`, body)
  },

  answerCard(serverId: string, device: string, bot: string, cardId: string, answer: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/cards/${encodeURIComponent(cardId)}`, { answer })
  },

  dismissCard(serverId: string, device: string, bot: string, cardId: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/cards/${encodeURIComponent(cardId)}`, { dismiss: true })
  },

  saveSecret(serverId: string, device: string, bot: string, requestId: string, value: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/secrets`, { request_id: requestId, value })
  },

  cancelSecret(serverId: string, device: string, bot: string, reqId: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/secrets/requests/${encodeURIComponent(reqId)}/cancel`, {})
  },

  downloadBotFile(serverId: string, device: string, bot: string, path: string, download = false) {
    const q = `path=${encodeURIComponent(path)}${download ? '&download=1' : ''}`
    return reqBinary(serverId, `${botBasePath(device, bot)}/files?${q}`)
  },

  getBotSettings(serverId: string, device: string, bot: string) {
    return req<APISettings>(serverId, 'GET', `${botBasePath(device, bot)}/settings`)
  },

  saveBotSettings(serverId: string, device: string, bot: string, settings: APISettings) {
    return req<APISettings>(serverId, 'POST', `${botBasePath(device, bot)}/settings`, settings)
  },

  saveBotRoutes(serverId: string, device: string, bot: string, routes: RoutesPayload) {
    return req<APISettings>(serverId, 'POST', `${botBasePath(device, bot)}/settings/routes`, routes)
  },

  probeChannelModels(serverId: string, device: string, bot: string, probe: ChannelProbe) {
    return req<{ models?: string[] }>(serverId, 'POST', `${botBasePath(device, bot)}/settings/models`, probe, 30_000)
  },

  testChannel(serverId: string, device: string, bot: string, probe: ChannelProbe) {
    return req<{ latency_ms?: number }>(serverId, 'POST', `${botBasePath(device, bot)}/settings/test`, probe, 30_000)
  },

  getWorkspaceConfig(serverId: string, device: string, bot: string) {
    return req<BotWorkspaceConfig>(serverId, 'GET', `${botBasePath(device, bot)}/workspace-config`)
  },

  saveWorkspaceConfig(serverId: string, device: string, bot: string, cfg: BotWorkspaceConfig) {
    return req<BotWorkspaceConfig>(serverId, 'POST', `${botBasePath(device, bot)}/workspace-config`, cfg)
  },

  // Schedules & Calendar
  getBotSchedules(serverId: string, device: string, bot: string) {
    return reqArray<Schedule>(serverId, `${botBasePath(device, bot)}/schedules`)
  },

  scheduleAction(serverId: string, device: string, bot: string, scheduleId: string, action: 'pause' | 'resume' | 'run' | 'delete') {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/schedules/${encodeURIComponent(scheduleId)}/${action}`, {})
  },

  createSchedule(serverId: string, botId: string, payload: ScheduleDraftPayload) {
    return req<Schedule>(serverId, 'POST', `/api/bots/${encodeURIComponent(botId)}/schedules`, payload)
  },

  updateSchedule(serverId: string, botId: string, scheduleId: string, payload: ScheduleDraftPayload) {
    return req<Schedule>(
      serverId,
      'PUT',
      `/api/bots/${encodeURIComponent(botId)}/schedules/${encodeURIComponent(scheduleId)}`,
      payload
    )
  },

  async getAllSchedules(serverId: string, localBots: BotProfile[]): Promise<AggregatedSchedule[]> {
    try {
      return await reqArray<AggregatedSchedule>(serverId, '/api/schedules/all')
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) {
        const all: AggregatedSchedule[] = []
        for (const b of localBots) {
          const list = await reqArray<Schedule>(serverId, `/api/bots/${encodeURIComponent(b.id)}/schedules`).catch(() => [])
          for (const s of list) {
            all.push({ ...s, bot_id: b.id, bot_name: b.name, bot_avatar_slot: b.avatarSlot })
          }
        }
        return all
      }
      throw e
    }
  },

  getCalendarEvents(serverId: string) {
    return reqArray<PersonalCalendarEvent>(serverId, '/api/calendar/events').catch(() => [])
  },

  createCalendarEvent(serverId: string, ev: Omit<PersonalCalendarEvent, 'id'> & { id?: string }) {
    return req<PersonalCalendarEvent>(serverId, 'POST', '/api/calendar/events', ev)
  },

  updateCalendarEvent(serverId: string, id: string, ev: PersonalCalendarEvent) {
    return req<PersonalCalendarEvent>(serverId, 'PUT', `/api/calendar/events/${encodeURIComponent(id)}`, ev)
  },

  deleteCalendarEvent(serverId: string, id: string) {
    return req(serverId, 'DELETE', `/api/calendar/events/${encodeURIComponent(id)}`, {})
  },

  // Memos (host-global notes, readable by every Bot)
  listMemos(serverId: string) {
    return reqArray<Memo>(serverId, '/api/memos')
  },

  createMemo(serverId: string, draft: MemoDraft) {
    return req<Memo>(serverId, 'POST', '/api/memos', draft)
  },

  updateMemo(serverId: string, id: string, draft: MemoDraft) {
    return req<Memo>(serverId, 'PUT', `/api/memos/${encodeURIComponent(id)}`, draft)
  },

  deleteMemo(serverId: string, id: string) {
    return req(serverId, 'DELETE', `/api/memos/${encodeURIComponent(id)}`, {})
  },

  // Knowledge Base
  listKnowledge(serverId: string, device: string, bot: string, params?: { q?: string; category?: string; tag?: string }) {
    const qs = new URLSearchParams()
    if (params?.q) qs.set('q', params.q)
    if (params?.category) qs.set('category', params.category)
    if (params?.tag) qs.set('tag', params.tag)
    const suffix = qs.toString() ? `?${qs.toString()}` : ''
    return req<KnowledgeListResult>(serverId, 'GET', `${botBasePath(device, bot)}/knowledge${suffix}`)
  },

  getKnowledgeDoc(serverId: string, device: string, bot: string, id: string) {
    return req<KnowledgeDoc>(serverId, 'GET', `${botBasePath(device, bot)}/knowledge/${encodeURIComponent(id)}`)
  },

  createKnowledgeDoc(serverId: string, device: string, bot: string, draft: KnowledgeDraftPayload) {
    return req<KnowledgeDoc>(serverId, 'POST', `${botBasePath(device, bot)}/knowledge`, draft)
  },

  updateKnowledgeDoc(serverId: string, device: string, bot: string, id: string, draft: KnowledgeDraftPayload) {
    return req<KnowledgeDoc>(serverId, 'PUT', `${botBasePath(device, bot)}/knowledge/${encodeURIComponent(id)}`, draft)
  },

  deleteKnowledgeDoc(serverId: string, device: string, bot: string, id: string) {
    return req(serverId, 'POST', `${botBasePath(device, bot)}/knowledge/${encodeURIComponent(id)}/delete`, {})
  },

  // V2 Endpoints
  getV2Status(serverId: string) {
    return req<V2StatusResponse>(serverId, 'GET', '/api/v2/status', undefined, 15_000)
  },

  getBotMemory(serverId: string, botId: string) {
    return req<BotMemoryView>(serverId, 'GET', `/api/v2/bots/${encodeURIComponent(botId)}/memory`)
  },

  saveBotFocus(serverId: string, botId: string, content: string) {
    return req<BotFocusResponse>(serverId, 'POST', `/api/v2/bots/${encodeURIComponent(botId)}/focus`, {
      action: 'set',
      content
    })
  },

  resetBotBrain(serverId: string, botId: string) {
    return req(serverId, 'POST', `/api/v2/bots/${encodeURIComponent(botId)}/brain/reset`, {})
  },

  getCliTaskDiff(serverId: string, taskId: string) {
    return req<V2CLIDiffReport>(serverId, 'GET', `/api/v2/cli/tasks/${encodeURIComponent(taskId)}/diff`)
  },

  mergeCliTask(serverId: string, taskId: string, cleanup = true) {
    return req<V2CLIMergeResult>(serverId, 'POST', `/api/v2/cli/tasks/${encodeURIComponent(taskId)}/merge`, { cleanup })
  },

  cleanupCliTask(serverId: string, taskId: string) {
    return req(serverId, 'POST', `/api/v2/cli/tasks/${encodeURIComponent(taskId)}/cleanup`, {})
  },

  // CLI Auth & Proxy Gateway
  getCLIAuthList(serverId: string) {
    return reqArray<CLIAuthItem>(serverId, '/api/v2/cli/auth')
  },

  startCLIAuth(serverId: string, cliId: string, mode: string) {
    return req<CLIAuthSession>(serverId, 'POST', `/api/v2/cli/auth/${encodeURIComponent(cliId)}/start`, { mode })
  },

  getCLIAuthSession(serverId: string, sessionId: string) {
    return req<CLIAuthSession>(serverId, 'GET', `/api/v2/cli/auth/sessions/${encodeURIComponent(sessionId)}`)
  },

  sendCLIAuthInput(serverId: string, sessionId: string, input: string) {
    return req(serverId, 'POST', `/api/v2/cli/auth/sessions/${encodeURIComponent(sessionId)}/input`, { input })
  },

  cancelCLIAuthSession(serverId: string, sessionId: string) {
    return req(serverId, 'POST', `/api/v2/cli/auth/sessions/${encodeURIComponent(sessionId)}/cancel`, {})
  },

  saveCLICredential(serverId: string, cliId: string, kind: string, value: string) {
    return req(serverId, 'POST', `/api/v2/cli/auth/${encodeURIComponent(cliId)}/credential`, { kind, value })
  },

  logoutCLI(serverId: string, cliId: string) {
    return req(serverId, 'POST', `/api/v2/cli/auth/${encodeURIComponent(cliId)}/logout`, { clear_native: true })
  },

  getProxyStatus(serverId: string) {
    return req<ProxyStatus>(serverId, 'GET', '/api/v2/proxy/status')
  },

  saveProxyConfig(serverId: string, payload: ProxySavePayload) {
    return req<ProxyStatus>(serverId, 'POST', '/api/v2/proxy/config', payload)
  },

  startProxy(serverId: string, disclaimerAccepted: boolean) {
    return req<ProxyStatus>(serverId, 'POST', '/api/v2/proxy/start', { disclaimer_accepted: disclaimerAccepted })
  },

  stopProxy(serverId: string) {
    return req<ProxyStatus>(serverId, 'POST', '/api/v2/proxy/stop', {})
  },

  // Coding / Agy Workspace
  getAgyStatus(serverId: string) {
    return req<AgyStatus>(serverId, 'GET', '/api/agy/status', undefined, 20_000)
  },

  setAgyDefaultAgent(serverId: string, agent: string) {
    return req<AgyStatus>(serverId, 'POST', '/api/agy/agent', { agent })
  },

  getAgyProjects(serverId: string) {
    return reqArray<AgyProject>(serverId, '/api/agy/projects')
  },

  createAgyProject(serverId: string, name: string, path: string) {
    return req<AgyProject>(serverId, 'POST', '/api/agy/projects', { name, path })
  },

  deleteAgyProject(serverId: string, projectId: string, deleteFiles = false) {
    const q = deleteFiles ? '?delete_files=1' : ''
    return req(serverId, 'DELETE', `/api/agy/projects/${encodeURIComponent(projectId)}${q}`, {})
  },

  browseAgyDirs(serverId: string, path = '', showHidden = false, discover = true) {
    const qs = new URLSearchParams()
    if (path) qs.set('path', path)
    if (showHidden) qs.set('show_hidden', '1')
    if (discover) qs.set('discover', '1')
    return req<AgyDirBrowseResult>(serverId, 'GET', `/api/agy/fs/dirs?${qs.toString()}`)
  },

  createAgyDir(serverId: string, parent: string, name: string) {
    return req<AgyDirEntry>(serverId, 'POST', '/api/agy/fs/dirs', { parent, name })
  },

  getAgySessions(serverId: string, projectId = 'all') {
    return reqArray<AgySessionSummary>(serverId, `/api/agy/sessions?project_id=${encodeURIComponent(projectId)}`)
  },

  createAgySession(serverId: string, projectId: string, agent?: string, mode?: string, model?: string) {
    return req<{ session: AgySessionSummary }>(serverId, 'POST', '/api/agy/sessions', {
      project_id: projectId,
      agent: agent || '',
      mode: mode || '',
      model: model || ''
    })
  },

  deleteAgySession(serverId: string, sessionId: string) {
    return req(serverId, 'DELETE', `/api/agy/sessions/${encodeURIComponent(sessionId)}`, {})
  },

  listAgyFiles(serverId: string, opts: { projectId?: string; dir?: string; root?: string }) {
    const qs = new URLSearchParams()
    if (opts.dir) qs.set('dir', opts.dir)
    if (opts.root) qs.set('root', opts.root)
    const useFlat = Boolean(opts.root || !opts.projectId || opts.projectId.startsWith('cwd:'))
    if (useFlat) {
      if (opts.projectId) qs.set('project_id', opts.projectId)
      return reqArray<AgyFileEntry>(serverId, `/api/agy/files?${qs.toString()}`)
    }
    return reqArray<AgyFileEntry>(
      serverId,
      `/api/agy/projects/${encodeURIComponent(opts.projectId!)}/files?${qs.toString()}`
    )
  },

  readAgyFile(serverId: string, opts: { projectId?: string; path: string; root?: string }) {
    const qs = new URLSearchParams()
    qs.set('path', opts.path)
    if (opts.root) qs.set('root', opts.root)
    const useFlat = Boolean(opts.root || !opts.projectId || opts.projectId.startsWith('cwd:'))
    if (useFlat) {
      if (opts.projectId) qs.set('project_id', opts.projectId)
      return reqBinary(serverId, `/api/agy/files?${qs.toString()}`)
    }
    return reqBinary(
      serverId,
      `/api/agy/projects/${encodeURIComponent(opts.projectId!)}/files?${qs.toString()}`
    )
  },

  getAgyWorktrees(serverId: string, opts: { projectId?: string; path?: string }) {
    const qs = new URLSearchParams()
    if (opts.projectId && !opts.projectId.startsWith('cwd:')) qs.set('project_id', opts.projectId)
    if (opts.path) qs.set('path', opts.path)
    return reqArray<AgyGitWorktree>(serverId, `/api/agy/worktrees?${qs.toString()}`).catch(() => [])
  },

  sendAgyMessage(serverId: string, sessionId: string, projectId: string, text: string, behavior?: string) {
    const body: Record<string, unknown> = { project_id: projectId, text }
    if (behavior) body.behavior = behavior
    return req(serverId, 'POST', `/api/agy/sessions/${encodeURIComponent(sessionId)}/messages`, body)
  },

  cancelAgyQueue(serverId: string, sessionId: string, queueId: string) {
    return req(
      serverId,
      'DELETE',
      `/api/agy/sessions/${encodeURIComponent(sessionId)}/queue/${encodeURIComponent(queueId)}`,
      {}
    )
  },

  stopAgySession(serverId: string, sessionId: string) {
    return req(serverId, 'POST', `/api/agy/sessions/${encodeURIComponent(sessionId)}/stop`, {})
  },

  respondAgyPermission(serverId: string, sessionId: string, permId: string, optionId: string) {
    return req(
      serverId,
      'POST',
      `/api/agy/sessions/${encodeURIComponent(sessionId)}/permissions/${encodeURIComponent(permId)}`,
      { option_id: optionId }
    )
  },

  updateAgyConfig(serverId: string, sessionId: string, patch: { mode?: string; model?: string }) {
    return req<{ mode?: string; model?: string }>(
      serverId,
      'POST',
      `/api/agy/sessions/${encodeURIComponent(sessionId)}/config`,
      patch
    )
  },

  uploadAgyFile(serverId: string, projectId: string, filePath: string) {
    return window.frog.net.uploadFile(serverId, `/api/agy/projects/${encodeURIComponent(projectId)}/uploads`, filePath)
  },

  uploadAgyBuffer(serverId: string, projectId: string, fileName: string, mime: string, base64: string) {
    return window.frog.net.uploadBuffer(
      serverId,
      `/api/agy/projects/${encodeURIComponent(projectId)}/uploads`,
      fileName,
      mime,
      base64
    )
  }
}
