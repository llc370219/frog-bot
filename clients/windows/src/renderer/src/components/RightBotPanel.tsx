import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  ArrowLeft,
  Check,
  Clock,
  Copy,
  FileDown,
  Pencil,
  Play,
  Plus,
  RefreshCw,
  Search,
  Trash2,
  X
} from 'lucide-react'
import type {
  AggregatedSchedule,
  BotProfile,
  BotRef,
  KnowledgeDoc,
  KnowledgeDraftPayload,
  KnowledgeListResult,
  RightBotTab,
  ScheduleDraftPayload,
  ScheduleKind
} from '@shared/types'
import { api } from '../core/api'
import { useApp, useBotSession, type ServerRuntime } from '../core/appStore'
import {
  formatCharsCount,
  formatIsoListTime,
  formatScheduleRule,
  formatScheduleStatusZh,
  todayIsoDate
} from '../core/format'
import { MarkdownView } from './MarkdownView'
import { RightMemoPanel } from './MemoPanel'
import { NotionCalendarPanel } from './NotionCalendarPanel'
import { BotAvatar, MonochromeSwitch, Spinner, WindowControls } from './UIPrimitives'

const CONNECTOR_CATALOG = [
  { id: 'imap-mail', name: '邮箱（IMAP / SMTP）', cat: '通讯', desc: '监听收件箱、过滤重要邮件并起草回复' },
  { id: 'im-channels', name: '消息渠道（Telegram / 飞书 / Slack）', cat: '通讯', desc: '将 Bot 对话与通知同步到外部 IM' },
  { id: 'calendar-sync', name: '外部日历（CalDAV / Google）', cat: '效率', desc: '双向同步个人日程与会议提醒' },
  { id: 'notion-docs', name: '知识库（Notion / Obsidian）', cat: '效率', desc: '自动索引与同步外部笔记文档' },
  { id: 'github-repo', name: 'GitHub / Git 平台', cat: '工具', desc: '接收 PR、Issue 通知并协助代码审查' },
  { id: 'mcp-server', name: '自定义 MCP 服务', cat: '工具', desc: '挂载本地或远程 Model Context Protocol 工具' },
  { id: 'webhook-trigger', name: 'Webhook 触发器', cat: '工具', desc: '通过 HTTP 回调唤醒 Bot 执行自动化工作流' }
]

const SUGGESTED_CATEGORIES = ['条例', '模板', '规范', 'SOP', '资料']

const WEEKDAY_BUTTONS: { value: number; label: string }[] = [
  { value: 1, label: '一' },
  { value: 2, label: '二' },
  { value: 3, label: '三' },
  { value: 4, label: '四' },
  { value: 5, label: '五' },
  { value: 6, label: '六' },
  { value: 0, label: '日' }
]

const CRON_PRESETS: { label: string; expr: string }[] = [
  { label: '工作日白天每 5 分钟', expr: '*/5 9-18 * * 1-5' },
  { label: '每 2 小时整点', expr: '0 */2 * * *' },
  { label: '工作日 9 点与 18 点', expr: '0 9,18 * * 1-5' },
  { label: '每月 1 日和 15 日 10 点', expr: '0 10 1,15 * *' }
]

export function RightBotPanel() {
  const {
    servers,
    activeServer,
    selection,
    prefs,
    rightBotTab,
    setRightBotTab,
    updatePrefs
  } = useApp()

  const server = useMemo(
    () => (selection ? servers.find((s) => s.config.id === selection.server) ?? activeServer : activeServer),
    [activeServer, selection, servers]
  )
  const bot = useMemo(() => {
    if (!server || !selection) return null
    const dev = server.devices.find((d) => d.id === selection.device)
    return dev?.bots.find((b) => b.id === selection.bot) ?? null
  }, [selection, server])

  const snapshot = useBotSession(selection)

  const colRef = useRef<HTMLDivElement>(null)
  const [draggingSplit, setDraggingSplit] = useState(false)

  const startVerticalDrag = (e: React.MouseEvent) => {
    e.preventDefault()
    setDraggingSplit(true)
    const onMove = (ev: MouseEvent) => {
      const rect = colRef.current?.getBoundingClientRect()
      if (!rect || rect.height <= 0) return
      const bottomPx = rect.bottom - ev.clientY
      const ratio = Math.max(0.24, Math.min(0.65, bottomPx / rect.height))
      updatePrefs({ goalsRatio: ratio })
    }
    const onUp = () => {
      setDraggingSplit(false)
      window.removeEventListener('mousemove', onMove)
      window.removeEventListener('mouseup', onUp)
    }
    window.addEventListener('mousemove', onMove)
    window.addEventListener('mouseup', onUp)
  }

  const tabs: [RightBotTab, string, string][] = [
    ['schedule', '日程', '个人日程安排（AI 可协助管理）'],
    ['automations', '定时', 'Bot 自动化定时任务'],
    ['connectors', '连接', '外部连接器'],
    ['knowledge', '资料', 'Bot 专属资料库']
  ]

  return (
    <aside ref={colRef} className="inspector-col" style={{ width: prefs.rightWidth }}>
      {/* Top Half: Personal Schedule / Bot Automations / Connectors / Knowledge */}
      <div style={{ flex: 1, minHeight: 180, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}>
        <header className="topbar" style={{ gap: 6 }}>
          <div className="segmented" style={{ padding: 2 }}>
            {tabs.map(([id, label, tip]) => (
              <button
                key={id}
                type="button"
                className={rightBotTab === id ? 'is-on' : ''}
                style={{ padding: '0 9px', height: 28, fontSize: 13 }}
                title={tip}
                onClick={() => setRightBotTab(id)}
              >
                {label}
              </button>
            ))}
          </div>

          <div className="topbar-spacer" />

          <WindowControls />
        </header>

        <div style={{ flex: 1, minHeight: 0, overflow: 'hidden', display: 'flex', flexDirection: 'column' }}>
          {rightBotTab === 'schedule' ? (
            <NotionCalendarPanel server={server} />
          ) : null}

          {rightBotTab === 'automations' ? (
            <RightBotAutomationsPane
              server={server}
              activeBotId={selection?.bot}
              refreshKey={snapshot?.scheduleRevision ?? 0}
            />
          ) : null}

          {rightBotTab === 'connectors' ? (
            <RightConnectorsPane server={server} bot={bot} />
          ) : null}

          {rightBotTab === 'knowledge' ? (
            <RightKnowledgePane
              server={server}
              botRef={selection}
              bot={bot}
              refreshKey={snapshot?.knowledgeRevision ?? 0}
            />
          ) : null}
        </div>
      </div>

      {/* Horizontal Drag Handle */}
      <div
        className={`split-handle-h ${draggingSplit ? 'is-dragging' : ''}`}
        onMouseDown={startVerticalDrag}
      />

      {/* Bottom Half: Memos (AI-readable notes, per-note read-only / read-write) */}
      <div
        style={{
          height: `${Math.round(prefs.goalsRatio * 100)}%`,
          minHeight: 180,
          display: 'flex',
          flexDirection: 'column',
          overflow: 'hidden'
        }}
      >
        <RightMemoPanel server={server} refreshKey={snapshot?.memoRevision ?? 0} />
      </div>
    </aside>
  )
}

/* ==================== TAB 2: BOT SCHEDULED TASKS (NO DURATION, RICH TRIGGERS) ==================== */

function RightBotAutomationsPane({
  server,
  activeBotId,
  refreshKey
}: {
  server: ServerRuntime | null
  activeBotId?: string
  refreshKey: number
}) {
  const [scope, setScope] = useState<'bot' | 'all'>('bot')
  const [schedules, setSchedules] = useState<AggregatedSchedule[]>([])
  const [loading, setLoading] = useState(false)
  const [runningId, setRunningId] = useState<string | null>(null)
  const [editing, setEditing] = useState<
    | null
    | { kind: 'new' }
    | { kind: 'edit'; item: AggregatedSchedule }
  >(null)

  const localBots = useMemo(
    () => server?.devices.find((d) => d.id === 'local')?.bots ?? [],
    [server?.devices]
  )

  const load = async () => {
    if (!server || server.status.kind !== 'online') return
    setLoading(true)
    try {
      const list = await api.getAllSchedules(server.config.id, localBots).catch(() => [])
      setSchedules(list)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [server?.config.id, server?.status.kind, refreshKey])

  const visible = useMemo(() => {
    if (scope === 'all' || !activeBotId) return schedules
    return schedules.filter((s) => s.bot_id === activeBotId)
  }, [activeBotId, schedules, scope])

  const enabledCount = visible.filter((s) => s.enabled).length

  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column' }}>
      {/* Compact Sub-toolbar */}
      <div
        style={{
          padding: '8px 12px 8px',
          borderBottom: '1px solid var(--line)',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: 6
        }}
      >
        <div className="segmented" style={{ padding: 2, borderRadius: 7 }}>
          <button
            type="button"
            className={scope === 'bot' ? 'is-on' : ''}
            style={{ padding: '0 8px', height: 22, fontSize: 12, borderRadius: 5 }}
            onClick={() => setScope('bot')}
          >
            当前 Bot
          </button>
          <button
            type="button"
            className={scope === 'all' ? 'is-on' : ''}
            style={{ padding: '0 8px', height: 22, fontSize: 12, borderRadius: 5 }}
            onClick={() => setScope('all')}
          >
            全部
          </button>
        </div>

        <div style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
          <span style={{ fontSize: 12, color: 'var(--fg4)', marginRight: 2 }}>
            {enabledCount}/{visible.length} 启用
          </span>
          <button
            type="button"
            className="icon-btn"
            style={{ width: 24, height: 24 }}
            title="刷新定时任务"
            onClick={() => void load()}
          >
            <RefreshCw size={13} />
          </button>
          <button
            type="button"
            className="icon-btn"
            style={{ width: 24, height: 24 }}
            title="新建 Bot 定时任务"
            disabled={!server || server.status.kind !== 'online' || localBots.length === 0}
            onClick={() => setEditing({ kind: 'new' })}
          >
            <Plus size={14} />
          </button>
        </div>
      </div>

      {/* Scheduled Task List */}
      <div style={{ flex: 1, overflowY: 'auto', padding: '10px 12px 14px', display: 'flex', flexDirection: 'column', gap: 8 }}>
        {loading && schedules.length === 0 ? (
          <div style={{ padding: 24, display: 'grid', placeItems: 'center' }}>
            <Spinner size={18} />
          </div>
        ) : visible.length === 0 ? (
          <div
            style={{
              padding: '28px 12px',
              textAlign: 'center',
              color: 'var(--fg4)',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              gap: 10
            }}
          >
            <Clock size={22} style={{ opacity: 0.45 }} />
            <div style={{ fontSize: 13.5, color: 'var(--fg3)' }}>暂无 Bot 定时任务</div>
            <div style={{ fontSize: 12, color: 'var(--fg4)', lineHeight: 1.5 }}>
              支持固定时刻、每日 / 每周 / 每月、每 N 分钟（可限时段）以及 5 段 Cron 表达式触发
            </div>
            <button
              type="button"
              className="pill-btn primary compact"
              disabled={!server || server.status.kind !== 'online' || localBots.length === 0}
              onClick={() => setEditing({ kind: 'new' })}
            >
              <Plus size={13} /> 新建定时任务
            </button>
          </div>
        ) : (
          visible.map((item) => {
            const st = formatScheduleStatusZh(item.last_status)
            const nextShort = item.next_run_local ? item.next_run_local.slice(5, 16) : ''
            return (
              <div
                key={`${item.bot_id}:${item.id}`}
                className="card-box"
                style={{
                  padding: '10px 12px',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 6,
                  cursor: 'pointer',
                  opacity: item.enabled ? 1 : 0.58
                }}
                onClick={() => setEditing({ kind: 'edit', item })}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <span
                    style={{
                      flex: 1,
                      fontSize: 14,
                      color: 'var(--fg)',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap'
                    }}
                  >
                    {item.title}
                  </span>
                  {scope === 'all' ? (
                    <span className="chip" style={{ height: 20, fontSize: 11.5, padding: '0 6px' }}>
                      {item.bot_name}
                    </span>
                  ) : null}
                  {server ? (
                    <button
                      type="button"
                      className="icon-btn"
                      style={{ width: 24, height: 24 }}
                      title="立即执行一次"
                      disabled={runningId === item.id}
                      onClick={async (e) => {
                        e.stopPropagation()
                        setRunningId(item.id)
                        try {
                          await api.scheduleAction(server.config.id, 'local', item.bot_id, item.id, 'run')
                          void load()
                        } finally {
                          setRunningId(null)
                        }
                      }}
                    >
                      {runningId === item.id ? <Spinner size={12} /> : <Play size={12} />}
                    </button>
                  ) : null}
                  {server ? (
                    <span onClick={(e) => e.stopPropagation()}>
                      <MonochromeSwitch
                        checked={item.enabled}
                        onChange={async (on) => {
                          await api.scheduleAction(
                            server.config.id,
                            'local',
                            item.bot_id,
                            item.id,
                            on ? 'resume' : 'pause'
                          )
                          void load()
                        }}
                      />
                    </span>
                  ) : null}
                </div>

                {/* Trigger Rule Badge */}
                <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                  <span
                    className={item.kind === 'cron' ? 'mono' : ''}
                    style={{
                      fontSize: 12,
                      color: 'var(--fg2)',
                      background: 'var(--hover)',
                      padding: '2px 7px',
                      borderRadius: 5
                    }}
                  >
                    {formatScheduleRule(item)}
                  </span>
                  {st ? (
                    <span className={`chip ${st.tone}`} style={{ height: 20, fontSize: 11, padding: '0 6px' }}>
                      {st.text}
                    </span>
                  ) : null}
                </div>

                {/* Next Run & Prompt snippet */}
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, fontSize: 12, color: 'var(--fg4)' }}>
                  <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', flex: 1 }}>
                    {item.prompt || ''}
                  </span>
                  {item.enabled && nextShort ? (
                    <span className="mono" style={{ flex: 'none' }}>
                      下次 {nextShort}
                    </span>
                  ) : !item.enabled ? (
                    <span style={{ flex: 'none' }}>已暂停</span>
                  ) : null}
                </div>
              </div>
            )
          })
        )}
      </div>

      {editing && server ? (
        <BotTaskEditorModal
          server={server}
          localBots={localBots}
          defaultBotId={activeBotId || localBots[0]?.id || 'main'}
          editing={editing}
          onClose={() => setEditing(null)}
          onSaved={() => {
            setEditing(null)
            void load()
          }}
        />
      ) : null}
    </div>
  )
}

function BotTaskEditorModal({
  server,
  localBots,
  defaultBotId,
  editing,
  onClose,
  onSaved
}: {
  server: ServerRuntime
  localBots: BotProfile[]
  defaultBotId: string
  editing: { kind: 'new' } | { kind: 'edit'; item: AggregatedSchedule }
  onClose: () => void
  onSaved: () => void
}) {
  const init = editing.kind === 'edit' ? editing.item : null

  const [title, setTitle] = useState(init?.title ?? '')
  const [botId, setBotId] = useState(init?.bot_id ?? defaultBotId)
  const [kind, setKind] = useState<ScheduleKind>(() => {
    const k = init?.kind
    if (k === 'once' || k === 'daily' || k === 'weekly' || k === 'monthly' || k === 'interval' || k === 'cron') return k
    return 'daily'
  })

  // Once fields
  const [onceDate, setOnceDate] = useState(() => (init?.at_local ? init.at_local.slice(0, 10) : todayIsoDate()))
  const [timeStr, setTimeStr] = useState(() => {
    if (init?.kind === 'once' && init.at_local && init.at_local.length >= 16) {
      return init.at_local.slice(11, 16)
    }
    const h = init?.hour ?? 9
    const m = init?.minute ?? 0
    return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`
  })

  // Weekly & Interval weekday filter
  const [weekdays, setWeekdays] = useState<number[]>(() => {
    if (init?.weekdays && init.weekdays.length > 0) return init.weekdays
    return kind === 'weekly' ? [1, 2, 3, 4, 5] : []
  })

  // Monthly days
  const [monthDays, setMonthDays] = useState<number[]>(() =>
    init?.month_days && init.month_days.length > 0 ? init.month_days : [1]
  )

  // Interval fields
  const [intervalValue, setIntervalValue] = useState<number>(() => {
    const m = init?.interval_minutes ?? 15
    if (m >= 60 && m % 60 === 0) return m / 60
    return m
  })
  const [intervalUnit, setIntervalUnit] = useState<'min' | 'hour'>(() => {
    const m = init?.interval_minutes ?? 15
    return m >= 60 && m % 60 === 0 ? 'hour' : 'min'
  })
  const [useWindow, setUseWindow] = useState<boolean>(() => Boolean(init?.window_start && init?.window_end))
  const [windowStart, setWindowStart] = useState<string>(init?.window_start || '09:00')
  const [windowEnd, setWindowEnd] = useState<string>(init?.window_end || '18:00')

  // Cron field
  const [cronExpr, setCronExpr] = useState<string>(init?.cron_expr || '*/5 9-18 * * 1-5')

  // Prompt & Overlap
  const [prompt, setPrompt] = useState(init?.prompt ?? '')
  const [overlap, setOverlap] = useState<'skip' | 'queue'>(init?.overlap === 'queue' ? 'queue' : 'skip')
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const toggleWeekday = (d: number) => {
    setWeekdays((prev) => (prev.includes(d) ? prev.filter((x) => x !== d) : [...prev, d].sort((a, b) => a - b)))
  }

  const toggleMonthDay = (d: number) => {
    setMonthDays((prev) => (prev.includes(d) ? prev.filter((x) => x !== d) : [...prev, d].sort((a, b) => a - b)))
  }

  const triggerTabs: [ScheduleKind, string][] = [
    ['once', '单次'],
    ['daily', '每天'],
    ['weekly', '每周'],
    ['monthly', '每月'],
    ['interval', '间隔'],
    ['cron', 'Cron']
  ]

  const save = async () => {
    if (!title.trim()) return
    setSaving(true)
    setErr(null)
    const tz = init?.timezone || Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Shanghai'
    const [hh, mm] = timeStr.split(':').map((n) => Number(n) || 0)

    const payload: ScheduleDraftPayload = {
      title: title.trim(),
      prompt: prompt.trim() || title.trim(),
      kind,
      timezone: tz,
      overlap,
      enabled: init ? init.enabled : true
    }

    if (kind === 'once') {
      payload.at_local = `${onceDate} ${timeStr}`
    } else if (kind === 'daily') {
      payload.hour = hh
      payload.minute = mm
    } else if (kind === 'weekly') {
      if (weekdays.length === 0) {
        setErr('请至少选择一个星期')
        setSaving(false)
        return
      }
      payload.hour = hh
      payload.minute = mm
      payload.weekdays = weekdays
    } else if (kind === 'monthly') {
      if (monthDays.length === 0) {
        setErr('请至少选择一个日期（1–31）')
        setSaving(false)
        return
      }
      payload.hour = hh
      payload.minute = mm
      payload.month_days = monthDays
    } else if (kind === 'interval') {
      const mins = intervalUnit === 'hour' ? intervalValue * 60 : intervalValue
      if (!Number.isFinite(mins) || mins < 1 || mins > 1440) {
        setErr('间隔需在 1 分钟到 24 小时之间')
        setSaving(false)
        return
      }
      payload.interval_minutes = Math.round(mins)
      if (useWindow) {
        payload.window_start = windowStart
        payload.window_end = windowEnd
      }
      if (weekdays.length > 0 && weekdays.length < 7) {
        payload.weekdays = weekdays
      }
    } else if (kind === 'cron') {
      if (!cronExpr.trim()) {
        setErr('请输入 5 段 Cron 表达式')
        setSaving(false)
        return
      }
      payload.cron_expr = cronExpr.trim()
    }

    try {
      if (editing.kind === 'edit') {
        await api.updateSchedule(server.config.id, botId, editing.item.id, payload)
      } else {
        await api.createSchedule(server.config.id, botId, payload)
      }
      onSaved()
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" style={{ width: 500 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h2>{editing.kind === 'new' ? '新建 Bot 定时任务' : '编辑 Bot 定时任务'}</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 13 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 140px', gap: 10 }}>
            <div>
              <label className="field-label">任务名称</label>
              <input
                className="text-input"
                value={title}
                onChange={(e) => setTitle(e.target.value)}
                placeholder="例如：服务器巡检、每日新闻早报"
                autoFocus
              />
            </div>
            <div>
              <label className="field-label">执行 Bot</label>
              <select
                className="select-input"
                value={botId}
                disabled={editing.kind === 'edit'}
                onChange={(e) => setBotId(e.target.value)}
              >
                {localBots.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name}
                  </option>
                ))}
              </select>
            </div>
          </div>

          {/* 6-Mode Trigger Picker */}
          <div>
            <label className="field-label">触发方式（到点自动唤醒 Bot，无持续时长）</label>
            <div className="segmented" style={{ width: '100%' }}>
              {triggerTabs.map(([id, label]) => (
                <button
                  key={id}
                  type="button"
                  style={{ flex: 1, padding: '0 6px' }}
                  className={kind === id ? 'is-on' : ''}
                  onClick={() => {
                    setKind(id)
                    if (id === 'weekly' && weekdays.length === 0) setWeekdays([1, 2, 3, 4, 5])
                  }}
                >
                  {label}
                </button>
              ))}
            </div>
          </div>

          {/* Mode-Specific Trigger Controls */}
          <div className="card-box" style={{ display: 'flex', flexDirection: 'column', gap: 11 }}>
            {kind === 'once' ? (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
                <div>
                  <label className="field-label">触发日期</label>
                  <input type="date" className="text-input" value={onceDate} onChange={(e) => setOnceDate(e.target.value)} />
                </div>
                <div>
                  <label className="field-label">触发时刻</label>
                  <input type="time" className="text-input" value={timeStr} onChange={(e) => setTimeStr(e.target.value)} />
                </div>
              </div>
            ) : null}

            {kind === 'daily' ? (
              <div>
                <label className="field-label">每天触发时刻</label>
                <input type="time" className="text-input" style={{ width: 160 }} value={timeStr} onChange={(e) => setTimeStr(e.target.value)} />
              </div>
            ) : null}

            {kind === 'weekly' ? (
              <>
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 6 }}>
                    <label className="field-label" style={{ marginBottom: 0 }}>选择星期</label>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setWeekdays([1, 2, 3, 4, 5])}>
                        工作日
                      </button>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setWeekdays([0, 6])}>
                        周末
                      </button>
                    </div>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: 5 }}>
                    {WEEKDAY_BUTTONS.map((w) => {
                      const on = weekdays.includes(w.value)
                      return (
                        <button
                          key={w.value}
                          type="button"
                          className={`pill-btn compact ${on ? 'primary' : 'secondary'}`}
                          style={{ padding: 0, height: 30 }}
                          onClick={() => toggleWeekday(w.value)}
                        >
                          周{w.label}
                        </button>
                      )
                    })}
                  </div>
                </div>
                <div>
                  <label className="field-label">触发时刻</label>
                  <input type="time" className="text-input" style={{ width: 160 }} value={timeStr} onChange={(e) => setTimeStr(e.target.value)} />
                </div>
              </>
            ) : null}

            {kind === 'monthly' ? (
              <>
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 6 }}>
                    <label className="field-label" style={{ marginBottom: 0 }}>每月日期（可多选）</label>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setMonthDays([1])}>
                        月初 1 号
                      </button>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setMonthDays([1, 15])}>
                        1 / 15 号
                      </button>
                    </div>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(8, 1fr)', gap: 4 }}>
                    {Array.from({ length: 31 }, (_, i) => i + 1).map((d) => {
                      const on = monthDays.includes(d)
                      return (
                        <button
                          key={d}
                          type="button"
                          className={`pill-btn compact ${on ? 'primary' : 'quiet'}`}
                          style={{ padding: 0, height: 26, fontSize: 12 }}
                          onClick={() => toggleMonthDay(d)}
                        >
                          {d}
                        </button>
                      )
                    })}
                  </div>
                </div>
                <div>
                  <label className="field-label">触发时刻</label>
                  <input type="time" className="text-input" style={{ width: 160 }} value={timeStr} onChange={(e) => setTimeStr(e.target.value)} />
                </div>
              </>
            ) : null}

            {kind === 'interval' ? (
              <>
                <div>
                  <label className="field-label">触发间隔</label>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <span style={{ fontSize: 13.5, color: 'var(--fg3)' }}>每隔</span>
                    <input
                      type="number"
                      min={1}
                      max={intervalUnit === 'hour' ? 24 : 1440}
                      className="text-input"
                      style={{ width: 82 }}
                      value={intervalValue}
                      onChange={(e) => setIntervalValue(Math.max(1, Number(e.target.value) || 1))}
                    />
                    <select
                      className="select-input"
                      style={{ width: 92 }}
                      value={intervalUnit}
                      onChange={(e) => setIntervalUnit(e.target.value as 'min' | 'hour')}
                    >
                      <option value="min">分钟</option>
                      <option value="hour">小时</option>
                    </select>
                    <span style={{ fontSize: 13.5, color: 'var(--fg3)' }}>触发一次</span>
                  </div>
                  <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap', marginTop: 8 }}>
                    {[
                      { label: '5 分钟', v: 5, u: 'min' as const },
                      { label: '15 分钟', v: 15, u: 'min' as const },
                      { label: '30 分钟', v: 30, u: 'min' as const },
                      { label: '1 小时', v: 1, u: 'hour' as const },
                      { label: '2 小时', v: 2, u: 'hour' as const }
                    ].map((p) => (
                      <button
                        key={p.label}
                        type="button"
                        className="chip is-btn"
                        onClick={() => {
                          setIntervalValue(p.v)
                          setIntervalUnit(p.u)
                        }}
                      >
                        {p.label}
                      </button>
                    ))}
                  </div>
                </div>

                <div style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                    <span style={{ fontSize: 13.5, color: 'var(--fg2)' }}>限定生效时间段（例如 09:00–18:00）</span>
                    <MonochromeSwitch checked={useWindow} onChange={setUseWindow} />
                  </div>
                  {useWindow ? (
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginTop: 8 }}>
                      <input type="time" className="text-input" value={windowStart} onChange={(e) => setWindowStart(e.target.value)} />
                      <span style={{ color: 'var(--fg3)' }}>至</span>
                      <input type="time" className="text-input" value={windowEnd} onChange={(e) => setWindowEnd(e.target.value)} />
                    </div>
                  ) : null}
                </div>

                <div style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 6 }}>
                    <span style={{ fontSize: 12.5, color: 'var(--fg3)' }}>限定星期（留空表示每天）</span>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setWeekdays([])}>
                        每天
                      </button>
                      <button type="button" className="chip is-btn" style={{ height: 22, fontSize: 11.5 }} onClick={() => setWeekdays([1, 2, 3, 4, 5])}>
                        工作日
                      </button>
                    </div>
                  </div>
                  <div style={{ display: 'grid', gridTemplateColumns: 'repeat(7, 1fr)', gap: 5 }}>
                    {WEEKDAY_BUTTONS.map((w) => {
                      const on = weekdays.includes(w.value)
                      return (
                        <button
                          key={w.value}
                          type="button"
                          className={`pill-btn compact ${on ? 'primary' : 'quiet'}`}
                          style={{ padding: 0, height: 28, fontSize: 12.5 }}
                          onClick={() => toggleWeekday(w.value)}
                        >
                          周{w.label}
                        </button>
                      )
                    })}
                  </div>
                </div>
              </>
            ) : null}

            {kind === 'cron' ? (
              <>
                <div>
                  <label className="field-label">5 段 Cron 表达式（分 时 日 月 周）</label>
                  <input
                    className="text-input mono"
                    value={cronExpr}
                    onChange={(e) => setCronExpr(e.target.value)}
                    placeholder="*/5 9-18 * * 1-5"
                  />
                  <div style={{ fontSize: 12, color: 'var(--fg4)', marginTop: 5 }}>
                    格式：分(0-59) 时(0-23) 日(1-31) 月(1-12) 周(0-6，0/7=周日)，支持 * / - ,
                  </div>
                </div>
                <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                  {CRON_PRESETS.map((p) => (
                    <button
                      key={p.expr}
                      type="button"
                      className="chip is-btn"
                      title={p.expr}
                      onClick={() => setCronExpr(p.expr)}
                    >
                      {p.label}
                    </button>
                  ))}
                </div>
              </>
            ) : null}
          </div>

          <div>
            <label className="field-label">执行指令 (Prompt)</label>
            <textarea
              className="text-area"
              rows={3}
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              placeholder="到点后让 Bot 自动执行什么任务…"
            />
          </div>

          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
            <span style={{ fontSize: 13, color: 'var(--fg3)' }}>上一轮未完成时</span>
            <div className="segmented">
              <button type="button" className={overlap === 'skip' ? 'is-on' : ''} onClick={() => setOverlap('skip')}>
                跳过本轮
              </button>
              <button type="button" className={overlap === 'queue' ? 'is-on' : ''} onClick={() => setOverlap('queue')}>
                排队执行
              </button>
            </div>
          </div>
        </div>

        <div className="modal-foot" style={{ justifyContent: 'space-between' }}>
          <div style={{ display: 'flex', gap: 6 }}>
            {editing.kind === 'edit' ? (
              <>
                <button
                  type="button"
                  className="pill-btn danger"
                  onClick={async () => {
                    await api.scheduleAction(server.config.id, 'local', editing.item.bot_id, editing.item.id, 'delete')
                    onSaved()
                  }}
                >
                  删除
                </button>
                <button
                  type="button"
                  className="pill-btn secondary"
                  onClick={async () => {
                    await api.scheduleAction(server.config.id, 'local', editing.item.bot_id, editing.item.id, 'run')
                    onSaved()
                  }}
                >
                  <Play size={12} /> 立即运行
                </button>
              </>
            ) : null}
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="pill-btn quiet" onClick={onClose}>
              取消
            </button>
            <button type="button" className="pill-btn primary" disabled={saving || !title.trim()} onClick={() => void save()}>
              {saving ? <Spinner size={12} /> : null}
              保存任务
            </button>
          </div>
        </div>
      </div>
    </div>
  )
}

/* ==================== TAB 3: CONNECTORS ==================== */

function RightConnectorsPane({ server, bot }: { server: ServerRuntime | null; bot: BotProfile | null }) {
  const [search, setSearch] = useState('')
  const [cat, setCat] = useState('全部')

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase()
    return CONNECTOR_CATALOG.filter((c) => {
      if (cat !== '全部' && c.cat !== cat) return false
      if (q && !`${c.name} ${c.desc}`.toLowerCase().includes(q)) return false
      return true
    })
  }, [cat, search])

  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', padding: '12px 12px 14px', gap: 10, overflowY: 'auto' }}>
      {bot ? (
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, padding: '0 2px' }}>
          <BotAvatar profile={bot} size={24} />
          <span style={{ fontSize: 14, fontWeight: 400, color: 'var(--fg)' }}>{bot.name}</span>
          {server ? <span style={{ fontSize: 12.5, color: 'var(--fg4)' }}>{server.config.name}</span> : null}
          <span style={{ marginLeft: 'auto', fontSize: 12.5, color: 'var(--fg4)' }}>0 已连接</span>
        </div>
      ) : null}

      <div className="search-box">
        <Search size={15} />
        <input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="搜索连接器…" />
      </div>

      <div style={{ display: 'flex', gap: 4, flexWrap: 'wrap' }}>
        {['全部', '通讯', '效率', '工具'].map((c) => (
          <button
            key={c}
            type="button"
            className={`chip is-btn ${cat === c ? 'is-on' : ''}`}
            style={{
              height: 27,
              padding: '0 10px',
              background: cat === c ? 'var(--ctrl-active)' : 'transparent',
              color: cat === c ? 'var(--fg)' : 'var(--fg3)'
            }}
            onClick={() => setCat(c)}
          >
            {c}
          </button>
        ))}
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
        {filtered.map((item) => (
          <div
            key={item.id}
            style={{
              padding: '10px 12px',
              borderRadius: 9,
              background: 'var(--s1)',
              border: '1px solid var(--line)'
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
              <span style={{ fontSize: 14, fontWeight: 400, color: 'var(--fg)' }}>{item.name}</span>
              <span
                style={{
                  fontSize: 11.5,
                  color: 'var(--fg4)',
                  background: 'var(--hover)',
                  padding: '2px 7px',
                  borderRadius: 5,
                  flex: 'none'
                }}
              >
                即将支持
              </span>
            </div>
            <div style={{ fontSize: 13, color: 'var(--fg3)', marginTop: 4, lineHeight: 1.5 }}>{item.desc}</div>
          </div>
        ))}
      </div>

      <div
        style={{
          marginTop: 4,
          padding: '10px 8px',
          textAlign: 'center',
          fontSize: 12.5,
          color: 'var(--fg4)'
        }}
      >
        更多外部服务与自定义连接器接入即将开放
      </div>
    </div>
  )
}

/* ==================== TAB 4: KNOWLEDGE BASE ==================== */

function RightKnowledgePane({
  server,
  botRef,
  bot,
  refreshKey
}: {
  server: ServerRuntime | null
  botRef: BotRef | null
  bot: BotProfile | null
  refreshKey: number
}) {
  const [search, setSearch] = useState('')
  const [debouncedQ, setDebouncedQ] = useState('')
  const [category, setCategory] = useState('')
  const [data, setData] = useState<KnowledgeListResult | null>(null)
  const [loading, setLoading] = useState(false)
  const [activeDoc, setActiveDoc] = useState<KnowledgeDoc | null>(null)
  const [copiedDoc, setCopiedDoc] = useState(false)
  const [editorState, setEditorState] = useState<
    | null
    | { mode: 'create'; initial?: Partial<KnowledgeDraftPayload> }
    | { mode: 'edit'; doc: KnowledgeDoc }
  >(null)

  useEffect(() => {
    const t = setTimeout(() => setDebouncedQ(search.trim()), 220)
    return () => clearTimeout(t)
  }, [search])

  const load = async () => {
    if (!botRef || !server || server.status.kind !== 'online') return
    setLoading(true)
    try {
      const res = await api.listKnowledge(botRef.server, botRef.device, botRef.bot, {
        q: debouncedQ || undefined,
        category: category || undefined
      })
      setData(res)
    } catch {
      setData(null)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    setActiveDoc(null)
    void load()
  }, [botRef?.server, botRef?.device, botRef?.bot, debouncedQ, category, refreshKey])

  const openDoc = async (id: string) => {
    if (!botRef) return
    try {
      const doc = await api.getKnowledgeDoc(botRef.server, botRef.device, botRef.bot, id)
      setActiveDoc(doc)
    } catch {
      // ignore
    }
  }

  const importLocalFile = async () => {
    const paths = await window.frog.windowControls.pickFiles({
      multiple: false,
      filters: [{ name: '文本文档', extensions: ['md', 'txt', 'json', 'csv', 'yaml', 'yml'] }]
    })
    if (!paths[0]) return
    const res = await window.frog.windowControls.readLocalTextFile(paths[0], 1_500_000)
    if (!res) return
    const title = res.name.replace(/\.[^.]+$/, '')
    setEditorState({
      mode: 'create',
      initial: { title, content: res.content, category: '资料', tags: [], summary: '' }
    })
  }

  const deleteDoc = async (id: string, title: string) => {
    if (!botRef || !window.confirm(`确定删除资料「${title}」吗？`)) return
    await api.deleteKnowledgeDoc(botRef.server, botRef.device, botRef.bot, id)
    if (activeDoc?.id === id) setActiveDoc(null)
    void load()
  }

  if (!botRef || !bot) {
    return <div style={{ padding: 24, textAlign: 'center', color: 'var(--fg4)', fontSize: 13.5 }}>请先选择一个 Bot</div>
  }

  // Detail View
  if (activeDoc) {
    return (
      <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column' }}>
        <div style={{ padding: '8px 12px', borderBottom: '1px solid var(--line)', display: 'flex', alignItems: 'center', gap: 6 }}>
          <button type="button" className="pill-btn quiet compact" onClick={() => setActiveDoc(null)}>
            <ArrowLeft size={14} /> 资料库
          </button>
          <div style={{ flex: 1 }} />
          <button
            type="button"
            className="icon-btn"
            title="复制全文"
            onClick={() => {
              void navigator.clipboard.writeText(activeDoc.content)
              setCopiedDoc(true)
              setTimeout(() => setCopiedDoc(false), 1500)
            }}
          >
            {copiedDoc ? <Check size={15} /> : <Copy size={15} />}
          </button>
          <button
            type="button"
            className="icon-btn"
            title="编辑"
            onClick={() => setEditorState({ mode: 'edit', doc: activeDoc })}
          >
            <Pencil size={15} />
          </button>
          <button
            type="button"
            className="icon-btn"
            title="删除"
            onClick={() => void deleteDoc(activeDoc.id, activeDoc.title)}
          >
            <Trash2 size={15} style={{ color: 'var(--danger)' }} />
          </button>
        </div>

        <div style={{ flex: 1, overflowY: 'auto', padding: 14, display: 'flex', flexDirection: 'column', gap: 10 }}>
          <h3 style={{ margin: 0, fontSize: 16 }}>{activeDoc.title}</h3>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
            {activeDoc.category ? <span className="chip">{activeDoc.category}</span> : null}
            {activeDoc.updated_by === 'bot' ? <span className="chip is-ok">AI 维护</span> : null}
            <span className="chip">{formatCharsCount(activeDoc.chars)}</span>
            <span className="chip">{formatIsoListTime(activeDoc.updated_at)}</span>
          </div>
          {activeDoc.tags.length > 0 ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
              {activeDoc.tags.map((t) => (
                <span key={t} className="chip">
                  #{t}
                </span>
              ))}
            </div>
          ) : null}
          {activeDoc.summary ? (
            <div className="card-box" style={{ padding: '10px 12px', fontSize: 13, color: 'var(--fg2)' }}>
              <div style={{ fontSize: 12, color: 'var(--fg4)', marginBottom: 4 }}>目录摘要（AI 索引可见）</div>
              {activeDoc.summary}
            </div>
          ) : null}
          <MarkdownView text={activeDoc.content} fontSize={14} />
        </div>

        {editorState ? (
          <KnowledgeEditorModal
            botRef={botRef}
            existingCategories={data?.categories ?? []}
            state={editorState}
            onClose={() => setEditorState(null)}
            onSaved={(saved) => {
              setEditorState(null)
              setActiveDoc(saved)
              void load()
            }}
          />
        ) : null}
      </div>
    )
  }

  // List View
  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', padding: 12, gap: 10 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
        <BotAvatar profile={bot} size={24} />
        <span style={{ fontSize: 14, color: 'var(--fg)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
          {bot.name}
        </span>
        {data ? (
          <span className="chip" style={{ marginLeft: 'auto', fontSize: 12 }}>
            {data.total} 篇 · {formatCharsCount(data.total_chars)}
          </span>
        ) : (
          <span style={{ marginLeft: 'auto' }} />
        )}
        <button type="button" className="icon-btn" style={{ width: 26, height: 26 }} title="刷新资料库" onClick={() => void load()}>
          <RefreshCw size={14} />
        </button>
        <button type="button" className="icon-btn" style={{ width: 26, height: 26 }} title="导入本地文档 (.md/.txt/.json)" onClick={() => void importLocalFile()}>
          <FileDown size={15} />
        </button>
        <button type="button" className="icon-btn" style={{ width: 26, height: 26 }} title="新建文档" onClick={() => setEditorState({ mode: 'create' })}>
          <Plus size={15} />
        </button>
      </div>

      <div className="search-box">
        <Search size={15} />
        <input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="搜索标题、标签或正文…" />
      </div>

      {data && data.categories.length > 0 ? (
        <div style={{ display: 'flex', gap: 6, overflowX: 'auto', paddingBottom: 2 }}>
          <button
            type="button"
            className={`chip is-btn ${category === '' ? 'is-on' : ''}`}
            onClick={() => setCategory('')}
          >
            全部
          </button>
          {data.categories.map((c) => (
            <button
              key={c}
              type="button"
              className={`chip is-btn ${category === c ? 'is-on' : ''}`}
              onClick={() => setCategory(c)}
            >
              {c}
            </button>
          ))}
        </div>
      ) : null}

      <div style={{ flex: 1, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 8 }}>
        {loading && !data ? (
          <div style={{ padding: 24, display: 'grid', placeItems: 'center' }}>
            <Spinner size={18} />
          </div>
        ) : !data || data.items.length === 0 ? (
          <div style={{ padding: '26px 12px', textAlign: 'center', color: 'var(--fg4)', display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 12 }}>
            <span style={{ fontSize: 13.5 }}>暂无资料库文档</span>
            <div style={{ display: 'flex', gap: 8 }}>
              <button type="button" className="pill-btn primary compact" onClick={() => setEditorState({ mode: 'create' })}>
                新建文档
              </button>
              <button type="button" className="pill-btn secondary compact" onClick={() => void importLocalFile()}>
                导入文件
              </button>
            </div>
          </div>
        ) : (
          data.items.map((doc) => (
            <div
              key={doc.id}
              className="card-box"
              style={{ padding: '10px 12px', cursor: 'pointer' }}
              onClick={() => void openDoc(doc.id)}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                <span style={{ fontSize: 14, color: 'var(--fg)', flex: 1, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {doc.title}
                </span>
                {doc.updated_by === 'bot' ? <span className="chip is-ok" style={{ height: 20, fontSize: 11.5 }}>AI</span> : null}
                {doc.category ? <span className="chip" style={{ height: 20, fontSize: 11.5 }}>{doc.category}</span> : null}
              </div>
              {doc.summary || doc.excerpt ? (
                <div
                  style={{
                    fontSize: 13,
                    color: 'var(--fg3)',
                    marginTop: 5,
                    display: '-webkit-box',
                    WebkitLineClamp: 2,
                    WebkitBoxOrient: 'vertical',
                    overflow: 'hidden'
                  }}
                >
                  {doc.summary || doc.excerpt}
                </div>
              ) : null}
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, marginTop: 6, fontSize: 12, color: 'var(--fg4)' }}>
                {doc.tags.slice(0, 3).map((t) => (
                  <span key={t}>#{t}</span>
                ))}
                <span style={{ marginLeft: 'auto' }}>
                  {formatCharsCount(doc.chars)} · {formatIsoListTime(doc.updated_at)}
                </span>
              </div>
            </div>
          ))
        )}
      </div>

      {editorState ? (
        <KnowledgeEditorModal
          botRef={botRef}
          existingCategories={data?.categories ?? []}
          state={editorState}
          onClose={() => setEditorState(null)}
          onSaved={() => {
            setEditorState(null)
            void load()
          }}
        />
      ) : null}
    </div>
  )
}

function KnowledgeEditorModal({
  botRef,
  existingCategories,
  state,
  onClose,
  onSaved
}: {
  botRef: BotRef
  existingCategories: string[]
  state: { mode: 'create'; initial?: Partial<KnowledgeDraftPayload> } | { mode: 'edit'; doc: KnowledgeDoc }
  onClose: () => void
  onSaved: (doc: KnowledgeDoc) => void
}) {
  const init = state.mode === 'edit' ? state.doc : state.initial
  const [title, setTitle] = useState(init?.title ?? '')
  const [category, setCategory] = useState(init?.category ?? '资料')
  const [tagsText, setTagsText] = useState((init?.tags ?? []).join(', '))
  const [summary, setSummary] = useState(init?.summary ?? '')
  const [content, setContent] = useState(init?.content ?? '')
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const suggested = Array.from(new Set([...SUGGESTED_CATEGORIES, ...existingCategories]))

  const save = async () => {
    if (!title.trim() || !content.trim()) return
    setSaving(true)
    setErr(null)
    const draft: KnowledgeDraftPayload = {
      title: title.trim(),
      category: category.trim() || '资料',
      tags: tagsText
        .split(/[,，、]/)
        .map((s) => s.trim())
        .filter(Boolean),
      summary: summary.trim(),
      content
    }
    try {
      const saved =
        state.mode === 'edit'
          ? await api.updateKnowledgeDoc(botRef.server, botRef.device, botRef.bot, state.doc.id, draft)
          : await api.createKnowledgeDoc(botRef.server, botRef.device, botRef.bot, draft)
      onSaved(saved)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  return (
    <div
      className="modal-backdrop"
      onClick={onClose}
      onKeyDown={(e) => {
        if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') {
          e.preventDefault()
          void save()
        }
      }}
    >
      <div className="modal-card" style={{ width: 620, height: 580 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h2>{state.mode === 'edit' ? '编辑资料库文档' : '新建资料库文档'}</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 11 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          <div>
            <label className="field-label">标题</label>
            <input className="text-input" value={title} onChange={(e) => setTitle(e.target.value)} autoFocus />
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
            <div>
              <label className="field-label">分类</label>
              <input className="text-input" value={category} onChange={(e) => setCategory(e.target.value)} />
              <div style={{ display: 'flex', gap: 4, flexWrap: 'wrap', marginTop: 5 }}>
                {suggested.slice(0, 6).map((c) => (
                  <button
                    key={c}
                    type="button"
                    className={`chip is-btn ${category === c ? 'is-on' : ''}`}
                    style={{ height: 22, fontSize: 11.5 }}
                    onClick={() => setCategory(c)}
                  >
                    {c}
                  </button>
                ))}
              </div>
            </div>
            <div>
              <label className="field-label">标签（逗号分隔）</label>
              <input className="text-input" value={tagsText} onChange={(e) => setTagsText(e.target.value)} placeholder="例如：规范, 发版" />
            </div>
          </div>

          <div>
            <label className="field-label">目录摘要（供 Bot 快速索引）</label>
            <input className="text-input" value={summary} onChange={(e) => setSummary(e.target.value)} placeholder="一句话概括文档用途…" />
          </div>

          <div style={{ flex: 1, display: 'flex', flexDirection: 'column', minHeight: 180 }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <label className="field-label">Markdown 正文</label>
              <span style={{ fontSize: 12, color: 'var(--fg4)' }}>{content.length} 字</span>
            </div>
            <textarea
              className="text-area mono"
              style={{ flex: 1, minHeight: 160, fontSize: 13 }}
              value={content}
              onChange={(e) => setContent(e.target.value)}
            />
          </div>
        </div>

        <div className="modal-foot">
          <span style={{ marginRight: 'auto', fontSize: 12, color: 'var(--fg4)' }}>Ctrl+S 保存</span>
          <button type="button" className="pill-btn quiet" onClick={onClose}>
            取消
          </button>
          <button
            type="button"
            className="pill-btn primary"
            disabled={saving || !title.trim() || !content.trim()}
            onClick={() => void save()}
          >
            {saving ? <Spinner size={12} /> : null}
            保存文档
          </button>
        </div>
      </div>
    </div>
  )
}
