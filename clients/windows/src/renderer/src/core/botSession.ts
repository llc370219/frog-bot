import type { StreamEventPayload } from '@shared/ipc'
import {
  botBasePath,
  botRefKey,
  type Approval,
  type BotInfo,
  type BotRef,
  type BotTask,
  type Card,
  type ChatMsg,
  type SecretRequest,
  type TaskStatus,
  type TaskStep,
  type TimelineItem,
  type WireMsg
} from '@shared/types'
import { api } from './api'
import { parseStampMs } from './format'

export type NewsKind = 'reply' | 'approval' | 'task'

export interface BotSessionSnapshot {
  key: string
  ref: BotRef
  connected: boolean
  ready: boolean
  busy: boolean
  info: BotInfo | null
  items: TimelineItem[]
  msgs: Record<string, ChatMsg>
  tasks: Record<string, BotTask>
  approvals: Record<string, Approval>
  streaming: string
  thinking: string
  thinkStart: number
  thinkEnd: number
  toolLabel: string
  scheduleRevision: number
  knowledgeRevision: number
  memoRevision: number
  lastActivity: number
  pendingApprovals: number
  workingCount: number
}

interface RawSseEvent {
  seq?: number
  kind?: string
  time?: string
  data?: unknown
}

function isTerminalStatus(st: TaskStatus): boolean {
  return st === 'completed' || st === 'failed' || st === 'cancelled'
}

export class BotSession {
  readonly ref: BotRef
  readonly key: string
  readonly streamId: string

  connected = false
  ready = false
  busy = false
  info: BotInfo | null = null
  items: TimelineItem[] = []
  msgs: Record<string, ChatMsg> = {}
  tasks: Record<string, BotTask> = {}
  approvals: Record<string, Approval> = {}

  streaming = ''
  thinking = ''
  thinkStart = 0
  thinkEnd = 0
  toolLabel = ''
  scheduleRevision = 0
  knowledgeRevision = 0
  memoRevision = 0
  lastActivity = 0

  private lastSeq = 0
  private replaying = true
  private batch: RawSseEvent[] = []
  private active = false
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null
  private listeners = new Set<() => void>()
  private onNews?: (ref: BotRef, text: string, kind: NewsKind) => void
  private onUnauthorized?: (serverId: string) => void
  private cachedSnapshot: BotSessionSnapshot | null = null

  constructor(
    ref: BotRef,
    opts?: {
      onNews?: (ref: BotRef, text: string, kind: NewsKind) => void
      onUnauthorized?: (serverId: string) => void
    }
  ) {
    this.ref = ref
    this.key = botRefKey(ref)
    this.streamId = `bot:${this.key}`
    this.onNews = opts?.onNews
    this.onUnauthorized = opts?.onUnauthorized
  }

  subscribe(fn: () => void): () => void {
    this.listeners.add(fn)
    return () => this.listeners.delete(fn)
  }

  private notify(): void {
    this.cachedSnapshot = null
    for (const fn of this.listeners) fn()
  }

  getSnapshot(): BotSessionSnapshot {
    if (this.cachedSnapshot) return this.cachedSnapshot
    let pendingApprovals = 0
    for (const a of Object.values(this.approvals)) {
      if (a.status === 'pending') pendingApprovals++
    }
    let workingCount = 0
    for (const t of Object.values(this.tasks)) {
      if (t.status === 'running' || t.status === 'queued') workingCount++
    }
    this.cachedSnapshot = {
      key: this.key,
      ref: this.ref,
      connected: this.connected,
      ready: this.ready,
      busy: this.busy,
      info: this.info,
      items: this.items,
      msgs: this.msgs,
      tasks: this.tasks,
      approvals: this.approvals,
      streaming: this.streaming,
      thinking: this.thinking,
      thinkStart: this.thinkStart,
      thinkEnd: this.thinkEnd,
      toolLabel: this.toolLabel,
      scheduleRevision: this.scheduleRevision,
      knowledgeRevision: this.knowledgeRevision,
      memoRevision: this.memoRevision,
      lastActivity: this.lastActivity,
      pendingApprovals,
      workingCount
    }
    return this.cachedSnapshot
  }

  start(): void {
    if (this.active) return
    this.active = true
    void this.fetchInfo()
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

  async fetchInfo(): Promise<void> {
    try {
      const info = await api.getBotInfo(this.ref.server, this.ref.device, this.ref.bot)
      this.info = info
      this.notify()
    } catch {
      // optional
    }
  }

  private openStream(): void {
    if (!this.active) return
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer)
      this.reconnectTimer = null
    }
    const base = botBasePath(this.ref.device, this.ref.bot)
    const path = this.lastSeq > 0 ? `${base}/stream?after=${this.lastSeq}` : `${base}/stream`
    this.replaying = true
    this.batch = []
    void window.frog.stream.open(this.streamId, this.ref.server, path)
  }

  private resetTurn(): void {
    this.streaming = ''
    this.thinking = ''
    this.thinkStart = 0
    this.thinkEnd = 0
    this.toolLabel = ''
  }

  handleStreamEvent(ev: StreamEventPayload): void {
    if (!this.active) return

    if (ev.kind === 'open') {
      this.connected = true
      this.busy = false
      this.resetTurn()
      this.notify()
      return
    }

    if (ev.kind === 'unauthorized') {
      this.connected = false
      this.active = false
      this.notify()
      this.onUnauthorized?.(this.ref.server)
      return
    }

    if (ev.kind === 'close' || ev.kind === 'error') {
      if (this.batch.length > 0) {
        this.flushBatch()
      }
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
      let parsed: RawSseEvent
      try {
        parsed = JSON.parse(raw) as RawSseEvent
      } catch {
        return
      }
      if (this.replaying) {
        this.batch.push(parsed)
        if (parsed.kind === 'replay.done') {
          this.replaying = false
          this.flushBatch()
        }
      } else {
        this.applyEvent(parsed)
        this.notify()
      }
    }
  }

  private flushBatch(): void {
    const list = this.batch
    this.batch = []
    for (const item of list) {
      this.applyEvent(item)
    }
    this.notify()
  }

  private applyEvent(ev: RawSseEvent): void {
    const seq = typeof ev.seq === 'number' ? ev.seq : 0
    if (seq > 0) {
      if (seq <= this.lastSeq) return
      this.lastSeq = seq
    }

    const kind = ev.kind ?? ''
    const data = ev.data as Record<string, unknown> | undefined
    const at = parseStampMs(ev.time) || Date.now()

    switch (kind) {
      case 'replay.done': {
        this.ready = true
        this.busy = Boolean(data?.busy)
        this.scheduleRevision++
        this.knowledgeRevision++
        break
      }

      case 'message': {
        const d = ev.data as WireMsg | undefined
        if (!d || !d.id || d.role === 'notice') break
        if (d.hidden) {
          this.items = this.items.filter((i) => !(i.kind === 'msg' && i.id === d.id))
          delete this.msgs[d.id]
          break
        }
        const created = parseStampMs(d.created_at) || at
        const role: 'user' | 'assistant' = d.role === 'user' ? 'user' : 'assistant'
        const msg: ChatMsg = {
          id: d.id,
          role,
          text: d.text ?? '',
          card: d.card ?? null,
          secret: d.secret ?? null,
          tools: Array.isArray(d.tools) ? d.tools : [],
          created,
          thinking: d.thinking,
          thinkingMs: d.thinking_ms,
          files: Array.isArray(d.files) ? d.files : [],
          reactions: Array.isArray(d.reactions) ? d.reactions : []
        }
        const isNew = !this.msgs[d.id]
        this.msgs = { ...this.msgs, [d.id]: msg }
        if (created > this.lastActivity) this.lastActivity = created

        if (isNew) {
          const nextItems = [...this.items]
          let insertIdx = nextItems.length
          if (role === 'assistant') {
            while (insertIdx > 0) {
              const prev = nextItems[insertIdx - 1]
              if (prev.kind === 'task') {
                const t = this.tasks[prev.id]
                if (t && t.steps.length === 0 && t.created > created - 60_000) {
                  insertIdx--
                  continue
                }
              }
              break
            }
          }
          nextItems.splice(insertIdx, 0, { kind: 'msg', id: d.id })
          this.items = nextItems
          if (this.ready && role === 'assistant' && msg.text.trim()) {
            this.onNews?.(this.ref, msg.text, 'reply')
          }
        }
        if (role === 'assistant' && (msg.text || msg.thinking)) {
          this.resetTurn()
        }
        break
      }

      case 'message.hidden': {
        const ids = Array.isArray(ev.data) ? (ev.data as string[]) : []
        if (ids.length === 0) break
        const set = new Set(ids)
        this.items = this.items.filter((i) => !(i.kind === 'msg' && set.has(i.id)))
        const nextMsgs = { ...this.msgs }
        for (const id of ids) delete nextMsgs[id]
        this.msgs = nextMsgs
        break
      }

      case 'message.reaction': {
        if (!data) break
        const id = String(data.id ?? '')
        const by = String(data.by ?? '')
        const emoji = String(data.emoji ?? '')
        const on = Boolean(data.on)
        const msg = this.msgs[id]
        if (!msg || !by) break
        const filtered = msg.reactions.filter((r) => r.by !== by)
        if (on && emoji) filtered.push({ by, emoji })
        this.msgs = { ...this.msgs, [id]: { ...msg, reactions: filtered } }
        break
      }

      case 'card': {
        const card = ev.data as Card | undefined
        if (!card?.id) break
        const nextMsgs = { ...this.msgs }
        for (const [k, m] of Object.entries(nextMsgs)) {
          if (m.card?.id === card.id) {
            nextMsgs[k] = { ...m, card }
          }
        }
        this.msgs = nextMsgs
        break
      }

      case 'secret.card': {
        const secret = ev.data as SecretRequest | undefined
        if (!secret?.id) break
        const nextMsgs = { ...this.msgs }
        for (const [k, m] of Object.entries(nextMsgs)) {
          if (m.secret?.id === secret.id) {
            nextMsgs[k] = { ...m, secret }
          }
        }
        this.msgs = nextMsgs
        break
      }

      case 'chat.thinking': {
        const text = String(data?.text ?? '')
        if (!text) break
        if (!this.thinkStart) this.thinkStart = Date.now()
        this.thinkEnd = 0
        this.thinking += text
        break
      }

      case 'chat.delta': {
        const text = String(data?.text ?? '')
        if (!text) break
        if (this.thinkStart && !this.thinkEnd) this.thinkEnd = Date.now()
        this.streaming += text
        break
      }

      case 'chat.status': {
        this.busy = Boolean(data?.busy)
        if (!this.busy) this.resetTurn()
        break
      }

      case 'chat.tool': {
        if (this.thinkStart && !this.thinkEnd) this.thinkEnd = Date.now()
        this.toolLabel = String(data?.label ?? '')
        break
      }

      case 'task.created': {
        if (!data?.id) break
        const id = String(data.id)
        const created = parseStampMs(data.created_at as string) || at
        const prio = typeof data.prio === 'number' && data.prio !== 0 ? data.prio : created * 1e6
        const task: BotTask = {
          id,
          title: String(data.title ?? '后台任务'),
          input: String(data.input ?? ''),
          status: (data.status as TaskStatus) ?? 'queued',
          steps: [],
          text: '',
          thinking: '',
          stopReason: typeof data.stop_reason === 'string' ? data.stop_reason : undefined,
          created,
          awaiting: 0,
          prio,
          pausing: false,
          files: [],
          lastEvent: created,
          lastBeat: created,
          activeMs: 0
        }
        const isNew = !this.tasks[id]
        this.tasks = { ...this.tasks, [id]: isNew ? task : { ...this.tasks[id], ...task, steps: this.tasks[id].steps } }
        if (isNew) {
          this.items = [...this.items, { kind: 'task', id }]
        }
        if (created > this.lastActivity) this.lastActivity = created
        break
      }

      case 'task.updated': {
        if (!data?.id) break
        const id = String(data.id)
        const cur = this.tasks[id]
        if (!cur) break
        const next: BotTask = { ...cur, lastEvent: at }
        if (typeof data.status === 'string') {
          next.status = data.status as TaskStatus
          if (isTerminalStatus(next.status)) next.ended = at
          if (next.status === 'queued') {
            next.stopReason = undefined
            next.pausing = false
          }
        }
        if (typeof data.prio === 'number') next.prio = data.prio
        if (typeof data.error === 'string') next.error = data.error
        if (typeof data.stop_reason === 'string') next.stopReason = data.stop_reason
        this.tasks = { ...this.tasks, [id]: next }
        break
      }

      case 'task.pausing': {
        if (!data?.id) break
        const cur = this.tasks[String(data.id)]
        if (!cur) break
        this.tasks = {
          ...this.tasks,
          [cur.id]: {
            ...cur,
            pausing: true,
            stopReason: typeof data.stop_reason === 'string' ? data.stop_reason : cur.stopReason
          }
        }
        break
      }

      case 'task.prio': {
        if (!data?.id || typeof data.prio !== 'number') break
        const cur = this.tasks[String(data.id)]
        if (!cur) break
        this.tasks = { ...this.tasks, [cur.id]: { ...cur, prio: data.prio } }
        break
      }

      case 'task.summary': {
        if (!data?.id) break
        const cur = this.tasks[String(data.id)]
        if (!cur) break
        const next: BotTask = { ...cur }
        if (typeof data.summary === 'string') next.summary = data.summary
        if (Array.isArray(data.files) && data.files.length > 0) next.files = data.files as string[]
        if (typeof data.duration_sec === 'number') next.duration = data.duration_sec * 1000
        this.tasks = { ...this.tasks, [cur.id]: next }
        break
      }

      case 'schedule.upserted':
      case 'schedule.deleted': {
        this.scheduleRevision++
        break
      }

      case 'schedule.run': {
        this.scheduleRevision++
        const claim = data?.claim as { status?: string } | undefined
        const plan = data?.plan as { title?: string } | undefined
        if (this.ready && claim?.status && ['needs_verify', 'failed', 'expired'].includes(claim.status)) {
          this.onNews?.(this.ref, `定时任务「${plan?.title ?? '计划'}」状态：${claim.status}`, 'task')
        }
        break
      }

      case 'knowledge.changed': {
        this.knowledgeRevision++
        break
      }

      case 'memo.changed': {
        this.memoRevision++
        break
      }

      case 'agent': {
        this.applyAgentEvent(data, at)
        break
      }
    }
  }

  private applyAgentEvent(data: Record<string, unknown> | undefined, fallbackAt: number): void {
    if (!data) return
    const taskId = String(data.task_id ?? '')
    const subType = String(data.type ?? '')
    const at = parseStampMs(data.time as string) || fallbackAt
    const d = (data.data as Record<string, unknown>) ?? {}

    if (subType === 'approval.requested') {
      const id = String(d.id ?? '')
      if (!id) return
      const approval: Approval = {
        id,
        taskID: taskId,
        toolName: String(d.tool_name ?? ''),
        args: d.args,
        risk: String(d.risk ?? ''),
        reason: String(d.reason ?? ''),
        status: 'pending',
        created: at
      }
      const isNew = !this.approvals[id]
      this.approvals = { ...this.approvals, [id]: approval }
      if (isNew) {
        this.items = [...this.items, { kind: 'approval', id }]
        if (this.ready) {
          this.onNews?.(this.ref, `需要确认：${approval.toolName}`, 'approval')
        }
      }
      const task = this.tasks[taskId]
      if (task) {
        this.tasks = {
          ...this.tasks,
          [taskId]: { ...task, awaiting: task.awaiting + (isNew ? 1 : 0), lastEvent: at }
        }
      }
      if (at > this.lastActivity) this.lastActivity = at
      return
    }

    if (subType === 'approval.decided') {
      const id = String(d.approval_id ?? '')
      const cur = this.approvals[id]
      if (!cur || cur.status !== 'pending') return
      const decision = String(d.decision ?? 'deny')
      this.approvals = {
        ...this.approvals,
        [id]: { ...cur, status: decision, scope: typeof d.scope === 'string' ? d.scope : cur.scope }
      }
      const task = this.tasks[cur.taskID]
      if (task) {
        this.tasks = {
          ...this.tasks,
          [cur.taskID]: { ...task, awaiting: Math.max(0, task.awaiting - 1), lastEvent: at }
        }
      }
      return
    }

    const cur = this.tasks[taskId]
    if (!cur) return

    if (subType === 'heartbeat') {
      this.tasks = { ...this.tasks, [taskId]: { ...cur, lastBeat: at } }
      return
    }

    const next: BotTask = { ...cur, lastEvent: at, lastBeat: at }

    switch (subType) {
      case 'task.started':
        next.status = 'running'
        next.stopReason = undefined
        next.pausing = false
        next.ended = undefined
        next.started = at
        break

      case 'thinking.delta': {
        const t = String(d.text ?? '')
        next.thinking = (next.thinking + t).slice(-600)
        break
      }

      case 'text.delta': {
        const t = String(d.text ?? '')
        next.text = (next.text + t).slice(-4000)
        next.thinking = ''
        break
      }

      case 'tool.call': {
        next.thinking = ''
        const step: TaskStep = {
          id: String(d.call_id ?? `step-${next.steps.length}`),
          tool: String(d.tool ?? 'tool'),
          args: d.args,
          thought: next.text.trim(),
          error: false,
          denied: false,
          done: false,
          at
        }
        next.steps = [...next.steps, step]
        next.text = ''
        break
      }

      case 'tool.result': {
        const callId = String(d.call_id ?? '')
        const steps = [...next.steps]
        let idx = -1
        for (let i = steps.length - 1; i >= 0; i--) {
          if (!steps[i].done && steps[i].id === callId) {
            idx = i
            break
          }
        }
        if (idx === -1 && steps.length > 0) idx = steps.length - 1
        if (idx >= 0) {
          const updated: TaskStep = {
            ...steps[idx],
            output: typeof d.output === 'string' ? d.output : steps[idx].output,
            error: Boolean(d.error),
            denied: Boolean(d.denied),
            done: true,
            doneAt: at
          }
          steps[idx] = updated
          next.steps = steps
          if (
            (updated.tool === 'write_file' || updated.tool === 'edit_file') &&
            !updated.error &&
            !updated.denied &&
            updated.args &&
            typeof updated.args === 'object'
          ) {
            const p = (updated.args as { path?: unknown }).path
            if (typeof p === 'string' && p.trim() && !next.files.includes(p.trim())) {
              next.files = [...next.files, p.trim()]
            }
          }
        }
        break
      }

      case 'task.paused':
        if (next.started) next.activeMs += Math.max(0, at - next.started)
        next.status = 'paused'
        next.pausing = false
        next.text = ''
        next.thinking = ''
        next.started = undefined
        next.steps = next.steps.map((s) => (s.done ? s : { ...s, done: true, doneAt: at }))
        break

      case 'task.completed':
      case 'task.failed':
      case 'task.cancelled': {
        if (next.started) next.activeMs += Math.max(0, at - next.started)
        const fallbackStatus: TaskStatus =
          subType === 'task.completed' ? 'completed' : subType === 'task.failed' ? 'failed' : 'cancelled'
        next.status = (d.status as TaskStatus) || fallbackStatus
        if (typeof d.output === 'string') next.output = d.output
        if (typeof d.error === 'string') next.error = d.error
        next.ended = at
        next.started = undefined
        next.pausing = false
        next.text = ''
        next.thinking = ''
        next.steps = next.steps.map((s) => (s.done ? s : { ...s, done: true, doneAt: at }))
        if (this.ready) {
          const verb = next.status === 'completed' ? '已完成' : next.status === 'failed' ? '执行失败' : '已取消'
          this.onNews?.(this.ref, `任务「${next.title}」${verb}`, 'task')
        }
        break
      }
    }

    this.tasks = { ...this.tasks, [taskId]: next }
  }
}
