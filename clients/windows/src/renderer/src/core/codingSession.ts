import type { StreamEventPayload } from '@shared/ipc'
import type {
  AgyCommandOption,
  AgyMessage,
  AgyModeOption,
  AgyModelOption,
  AgyPermission,
  AgyQueuedPrompt,
  AgyToolCall
} from '@shared/types'

export interface CodingSessionSnapshot {
  key: string
  serverId: string
  projectId: string
  sessionId: string
  connected: boolean
  busy: boolean
  title: string
  cwd: string
  gitBranch: string
  gitRepoRoot: string
  gitWorktree: string
  agent: string
  agentName: string
  mode: string
  model: string
  messages: AgyMessage[]
  permissions: AgyPermission[]
  queue: AgyQueuedPrompt[]
  streaming: string
  thinking: string
  thinkStart: number
  thinkEnd: number
  liveTools: AgyToolCall[]
  usedTokens: number
  maxTokens: number
  modes: AgyModeOption[]
  models: AgyModelOption[]
  commands: AgyCommandOption[]
}

export class CodingSession {
  readonly serverId: string
  readonly projectId: string
  readonly sessionId: string
  readonly key: string
  readonly streamId: string

  connected = false
  busy = false
  title = '新对话'
  cwd = ''
  gitBranch = ''
  gitRepoRoot = ''
  gitWorktree = ''
  agent = ''
  agentName = ''
  mode = 'auto'
  model = ''
  messages: AgyMessage[] = []
  permissions: AgyPermission[] = []
  queue: AgyQueuedPrompt[] = []
  streaming = ''
  thinking = ''
  thinkStart = 0
  thinkEnd = 0
  liveTools: AgyToolCall[] = []
  usedTokens = 0
  maxTokens = 0
  modes: AgyModeOption[] = []
  models: AgyModelOption[] = []
  commands: AgyCommandOption[] = []

  private active = false
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null
  private listeners = new Set<() => void>()
  private onUnauthorized?: (serverId: string) => void
  private cached: CodingSessionSnapshot | null = null

  constructor(serverId: string, projectId: string, sessionId: string, onUnauthorized?: (serverId: string) => void) {
    this.serverId = serverId
    this.projectId = projectId
    this.sessionId = sessionId
    this.key = `${serverId}|${sessionId}`
    this.streamId = `agy:${this.key}`
    this.onUnauthorized = onUnauthorized
  }

  subscribe(fn: () => void): () => void {
    this.listeners.add(fn)
    return () => this.listeners.delete(fn)
  }

  private notify(): void {
    this.cached = null
    for (const fn of this.listeners) fn()
  }

  getSnapshot(): CodingSessionSnapshot {
    if (this.cached) return this.cached
    this.cached = {
      key: this.key,
      serverId: this.serverId,
      projectId: this.projectId,
      sessionId: this.sessionId,
      connected: this.connected,
      busy: this.busy,
      title: this.title,
      cwd: this.cwd,
      gitBranch: this.gitBranch,
      gitRepoRoot: this.gitRepoRoot,
      gitWorktree: this.gitWorktree,
      agent: this.agent,
      agentName: this.agentName,
      mode: this.mode,
      model: this.model,
      messages: this.messages,
      permissions: this.permissions,
      queue: this.queue,
      streaming: this.streaming,
      thinking: this.thinking,
      thinkStart: this.thinkStart,
      thinkEnd: this.thinkEnd,
      liveTools: this.liveTools,
      usedTokens: this.usedTokens,
      maxTokens: this.maxTokens,
      modes: this.modes,
      models: this.models,
      commands: this.commands
    }
    return this.cached
  }

  start(): void {
    if (this.active) return
    this.active = true
    this.openStream()
  }

  stop(): void {
    this.active = false
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer)
      this.reconnectTimer = null
    }
    this.connected = false
    void window.frog.stream.close(this.streamId)
    this.notify()
  }

  private openStream(): void {
    if (!this.active) return
    const path = `/api/agy/sessions/${encodeURIComponent(this.sessionId)}/stream?project_id=${encodeURIComponent(this.projectId)}`
    void window.frog.stream.open(this.streamId, this.serverId, path)
  }

  private resetLive(): void {
    this.streaming = ''
    this.thinking = ''
    this.thinkStart = 0
    this.thinkEnd = 0
    this.liveTools = []
  }

  handleStreamEvent(ev: StreamEventPayload): void {
    if (!this.active) return

    if (ev.kind === 'open') {
      this.connected = true
      this.notify()
      return
    }

    if (ev.kind === 'unauthorized') {
      this.connected = false
      this.active = false
      this.notify()
      this.onUnauthorized?.(this.serverId)
      return
    }

    if (ev.kind === 'close' || ev.kind === 'error') {
      this.connected = false
      this.notify()
      if (this.active) {
        this.reconnectTimer = setTimeout(() => {
          if (this.active) this.openStream()
        }, 2000)
      }
      return
    }

    if (ev.kind === 'data' && ev.line) {
      const line = ev.line
      if (!line.startsWith('data:')) return
      const raw = line.slice(5).replace(/^ /, '')
      if (!raw) return
      let parsed: { kind?: string; data?: unknown }
      try {
        parsed = JSON.parse(raw) as { kind?: string; data?: unknown }
      } catch {
        return
      }
      this.applyEvent(parsed.kind ?? '', parsed.data)
      this.notify()
    }
  }

  private applyEvent(kind: string, data: unknown): void {
    const d = (data && typeof data === 'object' ? (data as Record<string, unknown>) : {}) as Record<string, unknown>

    switch (kind) {
      case 'snapshot': {
        const s = (d.session as Record<string, unknown>) ?? {}
        if (typeof s.title === 'string') this.title = s.title || '新对话'
        if (typeof s.cwd === 'string') this.cwd = s.cwd
        if (typeof s.git_branch === 'string') this.gitBranch = s.git_branch
        if (typeof s.git_repo_root === 'string') this.gitRepoRoot = s.git_repo_root
        if (typeof s.git_worktree === 'string') this.gitWorktree = s.git_worktree
        if (typeof s.agent === 'string') this.agent = s.agent
        if (typeof s.agent_name === 'string') this.agentName = s.agent_name
        if (typeof s.mode === 'string') this.mode = s.mode
        if (typeof s.model === 'string') this.model = s.model
        this.busy = Boolean(s.busy)

        this.messages = Array.isArray(d.messages) ? (d.messages as AgyMessage[]) : []
        this.permissions = Array.isArray(d.permissions) ? (d.permissions as AgyPermission[]) : []
        this.queue = Array.isArray(d.queue) ? (d.queue as AgyQueuedPrompt[]) : []
        this.streaming = typeof d.streaming === 'string' ? d.streaming : ''
        this.thinking = typeof d.thinking === 'string' ? d.thinking : ''
        this.thinkStart = typeof d.think_start === 'number' ? d.think_start : 0
        this.thinkEnd = typeof d.think_end === 'number' ? d.think_end : 0
        this.liveTools = Array.isArray(d.live_tools) ? (d.live_tools as AgyToolCall[]) : []
        this.usedTokens = typeof d.used_tokens === 'number' ? d.used_tokens : 0
        this.maxTokens = typeof d.max_tokens === 'number' ? d.max_tokens : 0
        if (Array.isArray(d.modes)) this.modes = d.modes as AgyModeOption[]
        if (Array.isArray(d.models)) this.models = d.models as AgyModelOption[]
        if (Array.isArray(d.commands)) this.commands = d.commands as AgyCommandOption[]
        break
      }

      case 'queue.update': {
        this.queue = Array.isArray(data) ? (data as AgyQueuedPrompt[]) : []
        break
      }

      case 'commands': {
        this.commands = Array.isArray(data) ? (data as AgyCommandOption[]) : []
        break
      }

      case 'message': {
        const msg = data as AgyMessage | undefined
        if (!msg?.id) break
        if (!this.messages.some((m) => m.id === msg.id)) {
          this.messages = [...this.messages, msg]
        }
        if (msg.role !== 'user') {
          this.resetLive()
        }
        break
      }

      case 'thinking.delta': {
        const t = String(d.text ?? '')
        if (!t) break
        if (!this.thinkStart) this.thinkStart = Date.now()
        this.thinkEnd = 0
        this.thinking += t
        break
      }

      case 'text.delta': {
        const t = String(d.text ?? '')
        if (!t) break
        if (this.thinkStart && !this.thinkEnd) this.thinkEnd = Date.now()
        this.streaming += t
        break
      }

      case 'tool.upsert': {
        const tool = data as AgyToolCall | undefined
        if (!tool?.id) break
        if (this.thinkStart && !this.thinkEnd) this.thinkEnd = Date.now()
        const idx = this.liveTools.findIndex((t) => t.id === tool.id)
        if (idx >= 0) {
          const next = [...this.liveTools]
          next[idx] = tool
          this.liveTools = next
        } else {
          this.liveTools = [...this.liveTools, tool]
        }
        break
      }

      case 'permission.upsert': {
        const perm = data as AgyPermission | undefined
        if (!perm?.id) break
        const idx = this.permissions.findIndex((p) => p.id === perm.id)
        if (idx >= 0) {
          const next = [...this.permissions]
          next[idx] = perm
          this.permissions = next
        } else {
          this.permissions = [...this.permissions, perm]
        }
        break
      }

      case 'status': {
        this.busy = Boolean(d.busy)
        if (typeof d.title === 'string' && d.title) this.title = d.title
        break
      }

      case 'session.meta': {
        const s = (d.session as Record<string, unknown>) ?? {}
        if (typeof s.title === 'string' && s.title) this.title = s.title
        if (typeof s.git_branch === 'string') this.gitBranch = s.git_branch
        if (typeof s.git_repo_root === 'string') this.gitRepoRoot = s.git_repo_root
        if (typeof s.git_worktree === 'string') this.gitWorktree = s.git_worktree
        if (typeof s.mode === 'string' && s.mode) this.mode = s.mode
        if (typeof s.model === 'string') this.model = s.model
        if (typeof d.used_tokens === 'number') this.usedTokens = d.used_tokens
        if (typeof d.max_tokens === 'number') this.maxTokens = d.max_tokens
        break
      }

      case 'turn.done': {
        this.busy = Boolean(d.busy)
        this.resetLive()
        break
      }
    }
  }
}
