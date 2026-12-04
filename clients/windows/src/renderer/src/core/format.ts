import type { AgyModelOption, Attachment, BotProfile, Schedule } from '@shared/types'

export function parseStampMs(raw?: string | number | null): number {
  if (typeof raw === 'number') return raw
  if (!raw || typeof raw !== 'string') return 0
  const trimmed = raw.trim()
  if (!trimmed) return 0
  // Truncate nanoseconds (>3 decimal digits) for Date.parse compatibility
  const normalized = trimmed.replace(/\.(\d{3})\d+/, '.$1')
  const ms = Date.parse(normalized)
  return Number.isNaN(ms) ? 0 : ms
}

export function formatChatListTime(ms: number): string {
  if (!ms) return ''
  const d = new Date(ms)
  const now = new Date()
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate()
  if (sameDay) {
    return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
  }
  const y = new Date(now)
  y.setDate(now.getDate() - 1)
  if (d.getFullYear() === y.getFullYear() && d.getMonth() === y.getMonth() && d.getDate() === y.getDate()) {
    return '昨天'
  }
  if (d.getFullYear() === now.getFullYear()) {
    return `${d.getMonth() + 1}/${d.getDate()}`
  }
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`
}

export function formatIsoListTime(iso?: string): string {
  const ms = parseStampMs(iso)
  return formatChatListTime(ms)
}

export function formatChatDividerTime(ms: number): string {
  if (!ms) return ''
  const d = new Date(ms)
  const now = new Date()
  const hhmm = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate()
  if (sameDay) return `今天 ${hhmm}`
  const y = new Date(now)
  y.setDate(now.getDate() - 1)
  if (d.getFullYear() === y.getFullYear() && d.getMonth() === y.getMonth() && d.getDate() === y.getDate()) {
    return `昨天 ${hhmm}`
  }
  if (d.getFullYear() === now.getFullYear()) {
    return `${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`
  }
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`
}

export function formatDuration(ms: number): string {
  const sec = Math.max(0, Math.floor(ms / 1000))
  if (sec < 60) return `${sec}s`
  const m = Math.floor(sec / 60)
  const s = sec % 60
  if (m < 60) return `${m}m ${s}s`
  const h = Math.floor(m / 60)
  return `${h}h ${m % 60}m`
}

export function formatFileSize(bytes?: number): string {
  if (!bytes || bytes <= 0) return '0 B'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

export function formatCharsCount(chars: number): string {
  if (chars >= 10000) return `${(chars / 10000).toFixed(1)}万字`
  return `${chars}字`
}

export function isImageAttachment(att: Attachment): boolean {
  const mime = (att.mime ?? '').toLowerCase()
  if (mime.startsWith('image/') && !mime.includes('svg')) return true
  const lower = (att.name || att.path).toLowerCase()
  return /\.(png|jpe?g|gif|webp|heic|bmp)$/.test(lower)
}

export function stripMarkdown(raw: string): string {
  return raw
    .replace(/```[\s\S]*?```/g, '[代码]')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/!\[[^\]]*\]\([^)]*\)/g, '[图片]')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/[#>*_~]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
}

// FNV-1a 32-bit over UTF-16 code units matching macOS Avatars.swift
export function fnv1a32(str: string): number {
  let hash = 0x811c9dc5
  for (let i = 0; i < str.length; i++) {
    hash ^= str.charCodeAt(i)
    hash = Math.imul(hash, 0x01000193) >>> 0
  }
  return hash >>> 0
}

export function botAvatarUrl(profile?: Pick<BotProfile, 'id' | 'avatarSlot'> | null): string {
  if (!profile) return 'frog-asset://app/bot-avatars/avatar-003.webp'
  const raw =
    typeof profile.avatarSlot === 'number' && Number.isFinite(profile.avatarSlot) && profile.avatarSlot >= 0
      ? profile.avatarSlot
      : fnv1a32(profile.id)
  const slot = (raw % 224) + 1
  return `frog-asset://app/bot-avatars/avatar-${String(slot).padStart(3, '0')}.webp`
}

export const ORDERED_AGENT_IDS = ['agy', 'claude', 'codex', 'gemini', 'opencode', 'grok', 'pi'] as const

const AGENT_LABELS: Record<string, string> = {
  agy: 'Antigravity',
  antigravity: 'Antigravity',
  claude: 'Claude Code',
  codex: 'Codex',
  gemini: 'Gemini CLI',
  opencode: 'OpenCode',
  grok: 'Grok CLI',
  pi: 'Pi'
}

export function agentDisplayName(id?: string | null, fallbackName?: string): string {
  if (fallbackName) return fallbackName
  if (!id) return 'Agent'
  const k = id.toLowerCase()
  return AGENT_LABELS[k] ?? id
}

export function agentIconUrl(id?: string | null): string | null {
  if (!id) return null
  const k = id.toLowerCase()
  const mapped = k === 'antigravity' ? 'agy' : k
  if (['agy', 'claude', 'codex', 'gemini', 'opencode', 'grok', 'pi'].includes(mapped)) {
    return `frog-asset://app/agent-icons/${mapped}.png`
  }
  return null
}

export type CodingEffortLevel = 'low' | 'medium' | 'high' | 'xhigh' | 'max'

export const EFFORT_LABELS: Record<CodingEffortLevel, { short: string; desc: string; color: string }> = {
  low: { short: 'Low', desc: '快速响应，轻度推理', color: '#f97316' },
  medium: { short: 'Medium', desc: '速度与深度平衡', color: '#ec4899' },
  high: { short: 'High', desc: '更深度的多步推理', color: '#a855f7' },
  xhigh: { short: 'XHigh', desc: '极深推理，适合复杂架构任务', color: '#8b5cf6' },
  max: { short: 'Max', desc: '最大思考预算', color: '#7c3aed' }
}

export interface CodingModelFamily {
  baseId: string
  displayName: string
  efforts: CodingEffortLevel[]
  effortModelIDs: Partial<Record<CodingEffortLevel, string>>
}

const EFFORT_SUFFIXES: { suffix: string; effort: CodingEffortLevel }[] = [
  { suffix: '-xhigh', effort: 'xhigh' },
  { suffix: '-medium', effort: 'medium' },
  { suffix: '-high', effort: 'high' },
  { suffix: '-low', effort: 'low' },
  { suffix: '-max', effort: 'max' }
]

export function defaultEffortsForModel(agentId: string, modelId: string): CodingEffortLevel[] {
  const a = agentId.toLowerCase()
  const m = modelId.toLowerCase()
  if (a === 'codex') return ['low', 'medium', 'high', 'xhigh']
  if (a === 'claude') return m.includes('haiku') ? [] : ['low', 'medium', 'high', 'max']
  if (a === 'agy' || a === 'antigravity') {
    if (m.includes('orchestrator')) return []
    if (m.includes('carbon') || m.includes('claude')) return ['low', 'medium', 'high']
    return ['low', 'medium', 'high', 'xhigh']
  }
  if (a === 'grok') return ['low', 'medium', 'high']
  if (a === 'pi') return ['low', 'medium', 'high', 'xhigh', 'max']
  return []
}

export function groupModelsIntoFamilies(agentId: string, models: AgyModelOption[]): CodingModelFamily[] {
  const map = new Map<string, CodingModelFamily>()
  const order: string[] = []

  for (const m of models) {
    let matchedBase = m.id
    let matchedEffort: CodingEffortLevel | null = null
    const lower = m.id.toLowerCase()
    for (const { suffix, effort } of EFFORT_SUFFIXES) {
      if (lower.endsWith(suffix)) {
        matchedBase = m.id.slice(0, m.id.length - suffix.length)
        matchedEffort = effort
        break
      }
    }
    const cleanName = m.name.replace(/\s*\((low|medium|high|xhigh|max)\)\s*$/i, '').trim() || matchedBase
    let fam = map.get(matchedBase)
    if (!fam) {
      fam = { baseId: matchedBase, displayName: cleanName, efforts: [], effortModelIDs: {} }
      map.set(matchedBase, fam)
      order.push(matchedBase)
    }
    if (matchedEffort) {
      if (!fam.efforts.includes(matchedEffort)) fam.efforts.push(matchedEffort)
      fam.effortModelIDs[matchedEffort] = m.id
    }
  }

  const effortOrder: CodingEffortLevel[] = ['low', 'medium', 'high', 'xhigh', 'max']
  return order.map((k) => {
    const fam = map.get(k)!
    if (fam.efforts.length === 0) {
      fam.efforts = defaultEffortsForModel(agentId, fam.baseId)
    } else {
      fam.efforts.sort((a, b) => effortOrder.indexOf(a) - effortOrder.indexOf(b))
    }
    return fam
  })
}

export function formatToolVerb(tool: string): string {
  const t = tool.toLowerCase()
  if (/(^|_)memos?$/.test(t)) return t.startsWith('list') || t.startsWith('read') ? '查阅备忘录' : '更新备忘录'
  if (t.includes('read')) return '读取文件'
  if (t.includes('write')) return '写入文件'
  if (t.includes('edit') || t.includes('patch')) return '编辑文件'
  if (t.includes('shell') || t.includes('exec') || t.includes('bash') || t.includes('cmd')) return '执行命令'
  if (t.includes('root')) return '以 root 执行'
  if (t.includes('search') || t.includes('grep') || t.includes('find')) return '搜索'
  if (t.includes('web') || t.includes('fetch') || t.includes('http')) return '访问网页'
  if (t.includes('browser') || t.includes('cdp')) return '浏览器操作'
  if (t.includes('memory') || t.includes('focus')) return '更新记忆'
  if (t.includes('knowledge')) return '查阅资料库'
  if (t.includes('calendar')) return '管理个人日程'
  if (t.includes('schedule')) return '管理定时任务'
  if (t.includes('agent') || t.includes('cli')) return '调度 Agent'
  return tool
}

export function extractToolTarget(args: unknown): string {
  if (!args || typeof args !== 'object') return ''
  const obj = args as Record<string, unknown>
  for (const key of ['path', 'file', 'command', 'cmd', 'query', 'url', 'title', 'target']) {
    const val = obj[key]
    if (typeof val === 'string' && val.trim()) return val.trim()
  }
  return ''
}

export function formatApprovalQuestion(toolName: string): string {
  const t = toolName.toLowerCase()
  if (t === 'run_as_root') return '允许以 root 身份执行这条命令吗？'
  if (t.includes('shell') || t.includes('exec') || t.includes('cmd') || t.includes('bash')) {
    return '允许执行这条命令吗？'
  }
  if (t === 'write_file') return '允许写入这个文件吗？'
  if (t === 'edit_file') return '允许修改这个文件吗？'
  if (t.includes('delete') || t.includes('remove')) return '允许执行删除操作吗？'
  return `允许执行 ${toolName} 吗？`
}

export function renderCommandSecrets(cmd: string): string {
  return cmd.replace(/\{\{secret:([^}]+)\}\}/g, '🔑$1')
}

export function todayIsoDate(): string {
  const d = new Date()
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

export function addDaysIso(isoDate: string, delta: number): string {
  const [y, m, d] = isoDate.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, (d || 1) + delta)
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`
}

export function weekdayShortZh(isoDate: string): string {
  const [y, m, d] = isoDate.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  return ['日', '一', '二', '三', '四', '五', '六'][dt.getDay()]
}

export function getWeekDatesMonToSun(anchorIso: string): string[] {
  const [y, m, d] = anchorIso.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  const day = dt.getDay() // 0 Sun .. 6 Sat
  const diffToMon = day === 0 ? -6 : 1 - day
  const start = addDaysIso(anchorIso, diffToMon)
  return Array.from({ length: 7 }, (_, i) => addDaysIso(start, i))
}

function describeWeekdaysZh(days?: number[]): string {
  if (!days || days.length === 0) return ''
  const set = new Set(days)
  if (set.size === 5 && [1, 2, 3, 4, 5].every((d) => set.has(d))) return '工作日'
  if (set.size === 2 && set.has(0) && set.has(6)) return '周末'
  const names = ['日', '一', '二', '三', '四', '五', '六']
  const ordered = [1, 2, 3, 4, 5, 6, 0].filter((d) => set.has(d))
  return '每' + ordered.map((d) => '周' + names[d]).join('、')
}

export function formatScheduleRule(s: Schedule): string {
  if (s.summary && s.summary.trim()) return s.summary.trim()
  const hhmm = `${String(s.hour ?? 9).padStart(2, '0')}:${String(s.minute ?? 0).padStart(2, '0')}`
  switch (s.kind) {
    case 'once':
      return `单次 ${(s.at_local || '').slice(0, 16) || hhmm}`
    case 'daily':
      return `每天 ${hhmm}`
    case 'weekly':
      return `${describeWeekdaysZh(s.weekdays) || '每周'} ${hhmm}`
    case 'monthly': {
      const ds = (s.month_days ?? []).slice().sort((a, b) => a - b)
      return `每月 ${ds.join('、') || '1'} 日 ${hhmm}`
    }
    case 'interval': {
      const mins = s.interval_minutes || 15
      const freq = mins >= 60 && mins % 60 === 0 ? `每 ${mins / 60} 小时` : `每 ${mins} 分钟`
      const parts: string[] = []
      if (s.weekdays && s.weekdays.length > 0) parts.push(describeWeekdaysZh(s.weekdays))
      if (s.window_start && s.window_end) parts.push(`${s.window_start}–${s.window_end}`)
      parts.push(freq)
      return parts.join(' ')
    }
    case 'cron':
      return `Cron · ${s.cron_expr || '* * * * *'}`
    default:
      return s.kind || '定时任务'
  }
}

export function formatScheduleStatusZh(status?: string): { text: string; tone: '' | 'is-ok' | 'is-warn' | 'is-danger' } | null {
  switch (status) {
    case 'completed':
      return { text: '已完成', tone: 'is-ok' }
    case 'dispatched':
    case 'claimed':
      return { text: '执行中', tone: 'is-ok' }
    case 'failed':
      return { text: '失败', tone: 'is-danger' }
    case 'needs_verify':
      return { text: '待核实', tone: 'is-warn' }
    case 'skipped_overlap':
      return { text: '重叠跳过', tone: '' }
    case 'skipped_misfire':
      return { text: '过点跳过', tone: '' }
    case 'expired':
      return { text: '已过期', tone: '' }
    default:
      return null
  }
}
