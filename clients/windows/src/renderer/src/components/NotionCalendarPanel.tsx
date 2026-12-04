import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  Check,
  ChevronLeft,
  ChevronRight,
  Maximize2,
  Plus,
  RefreshCw,
  X
} from 'lucide-react'
import type { CalendarEventColor, PersonalCalendarEvent } from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import { addDaysIso, getWeekDatesMonToSun, todayIsoDate, weekdayShortZh } from '../core/format'
import { Spinner } from './UIPrimitives'

type CalendarViewSpan = 'day' | '3day' | 'week'

const MONTH_ZH = ['一月', '二月', '三月', '四月', '五月', '六月', '七月', '八月', '九月', '十月', '十一月', '十二月']
const WEEKDAY_FULL_ZH = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六']

const COLOR_KEYS: { id: CalendarEventColor; label: string; dot: string }[] = [
  { id: 'blue', label: '天空蓝', dot: '#5bb4ec' },
  { id: 'green', label: '薄荷绿', dot: '#5fc979' },
  { id: 'amber', label: '暖琥珀', dot: '#e0a23b' },
  { id: 'purple', label: '柔和紫', dot: '#9876e0' },
  { id: 'rose', label: '浅玫瑰', dot: '#de6b7f' },
  { id: 'gray', label: '中性灰', dot: '#8d8d94' }
]

interface ColorTheme {
  bg: string
  bar: string
  title: string
  meta: string
}

function getEventTheme(color: string | undefined, isDark: boolean): ColorTheme {
  const c = (color || 'blue') as CalendarEventColor
  if (!isDark) {
    switch (c) {
      case 'green':
        return { bg: '#ddf7e1', bar: '#6fd184', title: '#265c34', meta: '#558761' }
      case 'amber':
        return { bg: '#fdefd2', bar: '#e2a542', title: '#6b4710', meta: '#97743f' }
      case 'purple':
        return { bg: '#eee5fc', bar: '#9a7ae6', title: '#482d7d', meta: '#7a63a8' }
      case 'rose':
        return { bg: '#fce3e7', bar: '#e07285', title: '#732635', meta: '#a15b69' }
      case 'gray':
        return { bg: '#ebebe6', bar: '#9a9992', title: '#37352f', meta: '#787774' }
      default:
        return { bg: '#dff2fc', bar: '#6cbcf0', title: '#235170', meta: '#5c849f' }
    }
  }
  switch (c) {
    case 'green':
      return { bg: 'rgba(79, 173, 118, 0.2)', bar: '#56b87f', title: '#b7e8c9', meta: '#7fae91' }
    case 'amber':
      return { bg: 'rgba(214, 155, 56, 0.2)', bar: '#d9a043', title: '#f0d5a4', meta: '#b39a6e' }
    case 'purple':
      return { bg: 'rgba(150, 118, 220, 0.21)', bar: '#9b7de0', title: '#d7c8f5', meta: '#9d8ec0' }
    case 'rose':
      return { bg: 'rgba(220, 108, 128, 0.2)', bar: '#df7286', title: '#f2c2cb', meta: '#b8828d' }
    case 'gray':
      return { bg: 'rgba(158, 158, 166, 0.18)', bar: '#8a8a93', title: '#d4d4d8', meta: '#94949c' }
    default:
      return { bg: 'rgba(84, 158, 206, 0.2)', bar: '#5ca7d6', title: '#b9def5', meta: '#7fa6c0' }
  }
}

function getIsoWeekNumber(isoDate: string): number {
  const [y, m, d] = isoDate.split('-').map(Number)
  const dt = new Date(Date.UTC(y, (m || 1) - 1, d || 1))
  const dayNum = dt.getUTCDay() || 7
  dt.setUTCDate(dt.getUTCDate() + 4 - dayNum)
  const yearStart = new Date(Date.UTC(dt.getUTCFullYear(), 0, 1))
  return Math.ceil(((dt.getTime() - yearStart.getTime()) / 86400000 + 1) / 7)
}

function getLocalGmtLabel(): string {
  const offsetMin = -new Date().getTimezoneOffset()
  const sign = offsetMin >= 0 ? '+' : '-'
  const abs = Math.abs(offsetMin)
  const h = Math.floor(abs / 60)
  const m = abs % 60
  return m ? `GMT${sign}${h}:${String(m).padStart(2, '0')}` : `GMT${sign}${h}`
}

function formatMinToHHMM(totalMin: number): string {
  const clamped = Math.max(0, Math.min(24 * 60, Math.round(totalMin)))
  const h = Math.floor(clamped / 60)
  const m = clamped % 60
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`
}

function snapMinutes(min: number, step = 15): number {
  return Math.round(min / step) * step
}

interface EventInstance {
  key: string
  date: string
  startMin: number
  endMin: number
  event: PersonalCalendarEvent
  col: number
  cols: number
}

function matchEventOnDate(ev: PersonalCalendarEvent, iso: string): boolean {
  const [y, m, d] = iso.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  const wd = dt.getDay()
  const isWeekday = wd >= 1 && wd <= 5
  if (ev.repeat_rule === 'daily') return ev.date <= iso
  if (ev.repeat_rule === 'weekdays') return ev.date <= iso && isWeekday
  if (ev.repeat_rule === 'weekly') {
    const [py, pm, pd] = ev.date.split('-').map(Number)
    const pdt = new Date(py, (pm || 1) - 1, pd || 1)
    return ev.date <= iso && pdt.getDay() === wd
  }
  return ev.date === iso
}

function layoutDayEvents(events: PersonalCalendarEvent[], iso: string): EventInstance[] {
  const raw = events
    .filter((ev) => matchEventOnDate(ev, iso))
    .map((ev) => {
      const startMin = (ev.start_hour ?? 9) * 60 + (ev.start_minute ?? 0)
      const dur = Math.max(15, ev.duration_minutes || 30)
      const endMin = Math.min(24 * 60, startMin + dur)
      return {
        key: `${ev.id}@${iso}`,
        date: iso,
        startMin,
        endMin,
        event: ev,
        col: 0,
        cols: 1
      }
    })
    .sort((a, b) => a.startMin - b.startMin || b.endMin - a.endMin)

  // Partition into overlapping clusters and assign columns greedily (Notion Calendar style)
  let idx = 0
  while (idx < raw.length) {
    const cluster: EventInstance[] = [raw[idx]]
    let maxEnd = raw[idx].endMin
    idx++
    while (idx < raw.length && raw[idx].startMin < maxEnd) {
      cluster.push(raw[idx])
      if (raw[idx].endMin > maxEnd) maxEnd = raw[idx].endMin
      idx++
    }
    const colEnds: number[] = []
    for (const item of cluster) {
      let placed = -1
      for (let c = 0; c < colEnds.length; c++) {
        if (colEnds[c] <= item.startMin) {
          placed = c
          colEnds[c] = item.endMin
          break
        }
      }
      if (placed === -1) {
        placed = colEnds.length
        colEnds.push(item.endMin)
      }
      item.col = placed
    }
    const totalCols = Math.max(1, colEnds.length)
    for (const item of cluster) item.cols = totalCols
  }

  return raw
}

type DraftEvent = {
  date: string
  startHour: number
  startMinute: number
  durationMinutes: number
}

export function NotionCalendarPanel({ server }: { server: ServerRuntime | null }) {
  const [events, setEvents] = useState<PersonalCalendarEvent[]>([])
  const [loading, setLoading] = useState(false)
  const [selectedDate, setSelectedDate] = useState(todayIsoDate())
  const [expanded, setExpanded] = useState(false)
  const [editing, setEditing] = useState<
    | null
    | { kind: 'new'; draft: DraftEvent }
    | { kind: 'edit'; item: PersonalCalendarEvent }
  >(null)

  const load = async () => {
    if (!server || server.status.kind !== 'online') return
    setLoading(true)
    try {
      const list = await api.getCalendarEvents(server.config.id).catch(() => [])
      setEvents(list)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [server?.config.id, server?.status.kind])

  const patchEvent = async (ev: PersonalCalendarEvent, patch: Partial<PersonalCalendarEvent>) => {
    if (!server) return
    const next: PersonalCalendarEvent = { ...ev, ...patch }
    setEvents((prev) => prev.map((x) => (x.id === ev.id ? next : x)))
    try {
      const saved = await api.updateCalendarEvent(server.config.id, ev.id, next)
      setEvents((prev) => prev.map((x) => (x.id === ev.id ? saved : x)))
    } catch {
      void load()
    }
  }

  return (
    <>
      <NotionCalendarGrid
        isModal={false}
        server={server}
        events={events}
        loading={loading}
        selectedDate={selectedDate}
        onSelectDate={setSelectedDate}
        onRefresh={() => void load()}
        onExpand={() => setExpanded(true)}
        onOpenNew={(draft) => setEditing({ kind: 'new', draft })}
        onOpenEdit={(item) => setEditing({ kind: 'edit', item })}
        onPatchEvent={(ev, patch) => void patchEvent(ev, patch)}
      />

      {expanded ? (
        <div className="modal-backdrop" onClick={() => setExpanded(false)}>
          <div
            className="modal-card"
            style={{ width: 'min(1220px, calc(100vw - 36px))', height: 'min(820px, calc(100vh - 36px))' }}
            onClick={(e) => e.stopPropagation()}
          >
            <NotionCalendarGrid
              isModal
              server={server}
              events={events}
              loading={loading}
              selectedDate={selectedDate}
              onSelectDate={setSelectedDate}
              onRefresh={() => void load()}
              onClose={() => setExpanded(false)}
              onOpenNew={(draft) => setEditing({ kind: 'new', draft })}
              onOpenEdit={(item) => setEditing({ kind: 'edit', item })}
              onPatchEvent={(ev, patch) => void patchEvent(ev, patch)}
            />
          </div>
        </div>
      ) : null}

      {editing && server ? (
        <NotionEventModal
          server={server}
          editing={editing}
          onClose={() => setEditing(null)}
          onSaved={() => {
            setEditing(null)
            void load()
          }}
        />
      ) : null}
    </>
  )
}

interface DragCreateState {
  kind: 'create'
  date: string
  anchorMin: number
  currentMin: number
}

interface DragMoveState {
  kind: 'move'
  event: PersonalCalendarEvent
  originDate: string
  originStartMin: number
  durationMin: number
  startX: number
  startY: number
  grabOffsetMin: number
  targetDate: string
  targetStartMin: number
  moved: boolean
}

interface DragResizeState {
  kind: 'resize'
  event: PersonalCalendarEvent
  originDate: string
  startMin: number
  startY: number
  originDur: number
  targetDur: number
  moved: boolean
}

type DragState = DragCreateState | DragMoveState | DragResizeState

function NotionCalendarGrid({
  isModal,
  server,
  events,
  loading,
  selectedDate,
  onSelectDate,
  onRefresh,
  onExpand,
  onClose,
  onOpenNew,
  onOpenEdit,
  onPatchEvent
}: {
  isModal: boolean
  server: ServerRuntime | null
  events: PersonalCalendarEvent[]
  loading: boolean
  selectedDate: string
  onSelectDate: (iso: string) => void
  onRefresh: () => void
  onExpand?: () => void
  onClose?: () => void
  onOpenNew: (draft: DraftEvent) => void
  onOpenEdit: (item: PersonalCalendarEvent) => void
  onPatchEvent: (ev: PersonalCalendarEvent, patch: Partial<PersonalCalendarEvent>) => void
}) {
  const { resolvedTheme } = useApp()
  const isDark = resolvedTheme === 'dark'

  const [span, setSpan] = useState<CalendarViewSpan>(isModal ? 'week' : 'day')
  const [nowDate, setNowDate] = useState(() => new Date())
  const [drag, setDrag] = useState<DragState | null>(null)
  const dragRef = useRef<DragState | null>(null)
  dragRef.current = drag

  const scrollRef = useRef<HTMLDivElement>(null)
  const colsContainerRef = useRef<HTMLDivElement>(null)
  const didInitialScroll = useRef(false)

  const HOUR_H = isModal ? 54 : 46
  const GUTTER_W = isModal ? 58 : 48
  const TOTAL_H = 24 * HOUR_H
  const today = todayIsoDate()
  const gmtLabel = useMemo(() => getLocalGmtLabel(), [])

  // Update live red current-time bar every 30s
  useEffect(() => {
    const t = setInterval(() => setNowDate(new Date()), 30_000)
    return () => clearInterval(t)
  }, [])

  // Auto-scroll to ~2 hours before current time (or 07:30) on mount
  useEffect(() => {
    if (didInitialScroll.current) return
    const el = scrollRef.current
    if (!el) return
    const curMin = nowDate.getHours() * 60 + nowDate.getMinutes()
    const targetMin = Math.max(0, curMin - 150)
    el.scrollTop = (targetMin / 60) * HOUR_H
    didInitialScroll.current = true
  }, [HOUR_H, nowDate])

  const visibleDates = useMemo(() => {
    if (span === 'week') return getWeekDatesMonToSun(selectedDate)
    if (span === '3day') return [selectedDate, addDaysIso(selectedDate, 1), addDaysIso(selectedDate, 2)]
    return [selectedDate]
  }, [selectedDate, span])

  const weekStripDates = useMemo(() => getWeekDatesMonToSun(selectedDate), [selectedDate])

  const anchorIso = visibleDates[Math.floor(visibleDates.length / 2)] || selectedDate
  const [anchorY, anchorM] = anchorIso.split('-').map(Number)
  const monthLabel = isModal ? `${MONTH_ZH[(anchorM || 1) - 1]} ${anchorY}` : `${anchorM}月 ${anchorY}`
  const weekNum = getIsoWeekNumber(anchorIso)

  const stepRange = (dir: -1 | 1) => {
    const delta = span === 'week' ? 7 * dir : span === '3day' ? 3 * dir : dir
    onSelectDate(addDaysIso(selectedDate, delta))
  }

  const nowMin = nowDate.getHours() * 60 + nowDate.getMinutes()
  const nowTopPx = (nowMin / 60) * HOUR_H
  const nowLabel = formatMinToHHMM(nowMin)

  // Global mousemove / mouseup handler for smooth drag-to-create, move, and resize
  useEffect(() => {
    if (!drag) return

    const onMove = (e: MouseEvent) => {
      const cur = dragRef.current
      if (!cur) return
      const container = colsContainerRef.current
      if (!container) return
      const rect = container.getBoundingClientRect()
      const relY = e.clientY - rect.top
      const minAtCursor = Math.max(0, Math.min(24 * 60, (relY / HOUR_H) * 60))

      if (cur.kind === 'create') {
        const snapped = Math.max(0, Math.min(24 * 60, snapMinutes(minAtCursor, 15)))
        setDrag({ ...cur, currentMin: snapped })
      } else if (cur.kind === 'move') {
        const dx = Math.abs(e.clientX - cur.startX)
        const dy = Math.abs(e.clientY - cur.startY)
        const moved = cur.moved || dx > 4 || dy > 4
        if (!moved) return

        let targetDate = cur.originDate
        if (visibleDates.length > 1 && rect.width > 0) {
          const colW = rect.width / visibleDates.length
          const colIdx = Math.max(0, Math.min(visibleDates.length - 1, Math.floor((e.clientX - rect.left) / colW)))
          targetDate = visibleDates[colIdx]
        }
        const rawStart = minAtCursor - cur.grabOffsetMin
        const maxStart = Math.max(0, 24 * 60 - cur.durationMin)
        const targetStartMin = Math.max(0, Math.min(maxStart, snapMinutes(rawStart, 15)))
        setDrag({ ...cur, moved: true, targetDate, targetStartMin })
      } else if (cur.kind === 'resize') {
        const dy = e.clientY - cur.startY
        const moved = cur.moved || Math.abs(dy) > 3
        if (!moved) return
        const deltaMin = (dy / HOUR_H) * 60
        const maxDur = 24 * 60 - cur.startMin
        const targetDur = Math.max(15, Math.min(maxDur, snapMinutes(cur.originDur + deltaMin, 15)))
        setDrag({ ...cur, moved: true, targetDur })
      }
    }

    const onUp = () => {
      const cur = dragRef.current
      setDrag(null)
      if (!cur) return

      if (cur.kind === 'create') {
        const lo = Math.min(cur.anchorMin, cur.currentMin)
        const hi = Math.max(cur.anchorMin, cur.currentMin)
        const dur = hi - lo >= 15 ? hi - lo : 60
        const startMin = Math.min(lo, 24 * 60 - 15)
        onOpenNew({
          date: cur.date,
          startHour: Math.floor(startMin / 60),
          startMinute: startMin % 60,
          durationMinutes: Math.min(dur, 24 * 60 - startMin)
        })
      } else if (cur.kind === 'move') {
        if (!cur.moved) {
          onOpenEdit(cur.event)
        } else if (cur.targetDate !== cur.originDate || cur.targetStartMin !== cur.originStartMin) {
          onPatchEvent(cur.event, {
            date: cur.targetDate,
            start_hour: Math.floor(cur.targetStartMin / 60),
            start_minute: cur.targetStartMin % 60
          })
        }
      } else if (cur.kind === 'resize') {
        if (cur.moved && cur.targetDur !== cur.originDur) {
          onPatchEvent(cur.event, { duration_minutes: cur.targetDur })
        }
      }
    }

    window.addEventListener('mousemove', onMove)
    window.addEventListener('mouseup', onUp)
    return () => {
      window.removeEventListener('mousemove', onMove)
      window.removeEventListener('mouseup', onUp)
    }
  }, [Boolean(drag), HOUR_H, visibleDates])

  const beginCreate = (e: React.MouseEvent, iso: string) => {
    if (e.button !== 0 || !server || server.status.kind !== 'online') return
    const container = colsContainerRef.current
    if (!container) return
    const rect = container.getBoundingClientRect()
    const relY = e.clientY - rect.top
    const clickedMin = Math.max(0, Math.min(23 * 60 + 45, snapMinutes((relY / HOUR_H) * 60, 15)))
    setDrag({ kind: 'create', date: iso, anchorMin: clickedMin, currentMin: clickedMin })
  }

  const beginMove = (e: React.MouseEvent, inst: EventInstance) => {
    if (e.button !== 0) return
    e.stopPropagation()
    const container = colsContainerRef.current
    if (!container) return
    const rect = container.getBoundingClientRect()
    const cursorMin = ((e.clientY - rect.top) / HOUR_H) * 60
    setDrag({
      kind: 'move',
      event: inst.event,
      originDate: inst.date,
      originStartMin: inst.startMin,
      durationMin: inst.endMin - inst.startMin,
      startX: e.clientX,
      startY: e.clientY,
      grabOffsetMin: Math.max(0, cursorMin - inst.startMin),
      targetDate: inst.date,
      targetStartMin: inst.startMin,
      moved: false
    })
  }

  const beginResize = (e: React.MouseEvent, inst: EventInstance) => {
    if (e.button !== 0) return
    e.stopPropagation()
    setDrag({
      kind: 'resize',
      event: inst.event,
      originDate: inst.date,
      startMin: inst.startMin,
      startY: e.clientY,
      originDur: inst.endMin - inst.startMin,
      targetDur: inst.endMin - inst.startMin,
      moved: false
    })
  }

  // Apply live drag preview to events list for smooth visual feedback
  const previewEvents = useMemo(() => {
    if (!drag || (drag.kind === 'move' && !drag.moved) || (drag.kind === 'resize' && !drag.moved)) {
      return events
    }
    if (drag.kind === 'move') {
      return events.map((ev) =>
        ev.id === drag.event.id
          ? {
              ...ev,
              date: drag.targetDate,
              start_hour: Math.floor(drag.targetStartMin / 60),
              start_minute: drag.targetStartMin % 60
            }
          : ev
      )
    }
    if (drag.kind === 'resize') {
      return events.map((ev) => (ev.id === drag.event.id ? { ...ev, duration_minutes: drag.targetDur } : ev))
    }
    return events
  }, [drag, events])

  const dayColumns = useMemo(
    () => visibleDates.map((iso) => ({ iso, items: layoutDayEvents(previewEvents, iso) })),
    [previewEvents, visibleDates]
  )

  return (
    <div
      style={{
        flex: 1,
        minHeight: 0,
        display: 'flex',
        flexDirection: 'column',
        background: isModal ? 'var(--canvas)' : 'var(--inspector)',
        userSelect: 'none'
      }}
    >
      {/* Notion Calendar Header */}
      <div
        style={{
          padding: isModal ? '12px 18px 10px' : '8px 10px 6px',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: 6,
          flex: 'none'
        }}
      >
        <div style={{ display: 'flex', alignItems: 'baseline', gap: 7, minWidth: 0, overflow: 'hidden' }}>
          <span style={{ fontSize: isModal ? 19 : 14, fontWeight: 500, color: 'var(--fg)', whiteSpace: 'nowrap' }}>
            {monthLabel}
          </span>
          {isModal ? (
            <span style={{ fontSize: 12.5, color: 'var(--fg4)', whiteSpace: 'nowrap' }}>
              第 {weekNum} 周
            </span>
          ) : null}
          {loading ? <Spinner size={12} /> : null}
        </div>

        <div style={{ display: 'inline-flex', alignItems: 'center', gap: 3, flex: 'none' }}>
          <div className="segmented" style={{ padding: 2, borderRadius: 7 }}>
            {(
              isModal
                ? ([
                    ['day', '日'],
                    ['3day', '3天'],
                    ['week', '周']
                  ] as const)
                : ([
                    ['day', '日'],
                    ['3day', '3天']
                  ] as const)
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                className={span === id ? 'is-on' : ''}
                style={{ padding: '0 6px', height: 22, fontSize: 12, borderRadius: 5 }}
                onClick={() => setSpan(id)}
              >
                {label}
              </button>
            ))}
          </div>

          <div className="segmented" style={{ padding: 2, borderRadius: 7 }}>
            <button type="button" style={{ padding: '0 4px', height: 22, borderRadius: 5 }} onClick={() => stepRange(-1)}>
              <ChevronLeft size={13} />
            </button>
            <button
              type="button"
              style={{ padding: '0 6px', height: 22, fontSize: 12, borderRadius: 5 }}
              onClick={() => onSelectDate(today)}
            >
              今天
            </button>
            <button type="button" style={{ padding: '0 4px', height: 22, borderRadius: 5 }} onClick={() => stepRange(1)}>
              <ChevronRight size={13} />
            </button>
          </div>

          {isModal ? (
            <button type="button" className="icon-btn" style={{ width: 24, height: 24 }} title="刷新" onClick={onRefresh}>
              <RefreshCw size={13} />
            </button>
          ) : null}

          <button
            type="button"
            className="icon-btn"
            style={{ width: 24, height: 24 }}
            title="新建个人日程"
            disabled={!server || server.status.kind !== 'online'}
            onClick={() =>
              onOpenNew({
                date: selectedDate,
                startHour: Math.min(22, nowDate.getHours() + 1),
                startMinute: 0,
                durationMinutes: 60
              })
            }
          >
            <Plus size={14} />
          </button>

          {!isModal && onExpand ? (
            <button
              type="button"
              className="icon-btn"
              style={{ width: 24, height: 24 }}
              title="展开完整周视图"
              onClick={onExpand}
            >
              <Maximize2 size={13} />
            </button>
          ) : null}

          {isModal && onClose ? (
            <button type="button" className="icon-btn" style={{ width: 28, height: 28 }} title="关闭" onClick={onClose}>
              <X size={16} />
            </button>
          ) : null}
        </div>
      </div>

      {/* Compact 7-Day Selector Strip in Docked Single-Day Mode */}
      {!isModal && span === 'day' ? (
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(7, 1fr)',
            gap: 2,
            padding: '2px 8px 6px',
            borderBottom: '1px solid var(--line)',
            flex: 'none'
          }}
        >
          {weekStripDates.map((iso) => {
            const dNum = Number(iso.slice(8, 10))
            const isT = iso === today
            const isS = iso === selectedDate
            const hasEv = events.some((ev) => matchEventOnDate(ev, iso))
            return (
              <button
                key={iso}
                type="button"
                onClick={() => onSelectDate(iso)}
                style={{
                  border: 0,
                  background: 'transparent',
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  gap: 2,
                  padding: '2px 0'
                }}
              >
                <span style={{ fontSize: 11, color: isT ? 'var(--notion-red)' : 'var(--fg4)' }}>
                  {weekdayShortZh(iso)}
                </span>
                <span
                  style={{
                    width: 26,
                    height: 26,
                    borderRadius: 7,
                    display: 'grid',
                    placeItems: 'center',
                    fontSize: 12.5,
                    background: isT ? 'var(--notion-red)' : isS ? 'var(--ctrl-active)' : 'transparent',
                    color: isT ? '#fff' : 'var(--fg)'
                  }}
                >
                  {dNum}
                </span>
                <span
                  style={{
                    width: 4,
                    height: 4,
                    borderRadius: 99,
                    background: hasEv ? '#5ca7d6' : 'transparent'
                  }}
                />
              </button>
            )
          })}
        </div>
      ) : null}

      {/* Column Headers Row (GMT+8 + Day Names) */}
      <div
        style={{
          display: 'flex',
          alignItems: 'stretch',
          borderBottom: '1px solid var(--line)',
          flex: 'none',
          paddingRight: 7 // align with scrollbar width
        }}
      >
        <div
          style={{
            width: GUTTER_W,
            flex: 'none',
            padding: '6px 6px 6px 8px',
            fontSize: 10.5,
            color: 'var(--fg4)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'flex-end'
          }}
        >
          {gmtLabel}
        </div>
        <div
          style={{
            flex: 1,
            display: 'grid',
            gridTemplateColumns: `repeat(${visibleDates.length}, 1fr)`
          }}
        >
          {visibleDates.map((iso) => {
            const [y, m, d] = iso.split('-').map(Number)
            const wd = new Date(y, (m || 1) - 1, d || 1).getDay()
            const isT = iso === today
            return (
              <div
                key={iso}
                style={{
                  borderLeft: '1px solid var(--line)',
                  padding: isModal ? '7px 8px' : '5px 6px',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  gap: 6,
                  fontSize: isModal ? 13 : 12,
                  color: isT ? 'var(--notion-red)' : 'var(--fg3)'
                }}
              >
                <span>{isModal || visibleDates.length === 1 ? WEEKDAY_FULL_ZH[wd] : `周${weekdayShortZh(iso)}`}</span>
                <span
                  style={{
                    minWidth: 22,
                    height: 22,
                    padding: '0 5px',
                    borderRadius: 6,
                    display: 'inline-grid',
                    placeItems: 'center',
                    background: isT ? 'var(--notion-red)' : 'transparent',
                    color: isT ? '#fff' : 'var(--fg)',
                    fontSize: isModal ? 13 : 12
                  }}
                >
                  {d}
                </span>
              </div>
            )
          })}
        </div>
      </div>

      {/* All-day row in expanded Notion Calendar modal */}
      {isModal ? (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            height: 28,
            borderBottom: '1px solid var(--line)',
            flex: 'none',
            paddingRight: 7
          }}
        >
          <div
            style={{
              width: GUTTER_W,
              flex: 'none',
              paddingRight: 8,
              textAlign: 'right',
              fontSize: 11,
              color: 'var(--fg4)'
            }}
          >
            全天
          </div>
          <div
            style={{
              flex: 1,
              height: '100%',
              display: 'grid',
              gridTemplateColumns: `repeat(${visibleDates.length}, 1fr)`
            }}
          >
            {visibleDates.map((iso) => (
              <div key={iso} style={{ borderLeft: '1px solid var(--line)', height: '100%' }} />
            ))}
          </div>
        </div>
      ) : null}

      {/* Scrollable 24-Hour Notion Time Grid */}
      <div
        ref={scrollRef}
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          overflowX: 'hidden',
          position: 'relative'
        }}
      >
        <div style={{ display: 'flex', height: TOTAL_H, position: 'relative' }}>
          {/* Time Axis Gutter (01:00 .. 23:00 + Red Current-Time Pill) */}
          <div style={{ width: GUTTER_W, flex: 'none', position: 'relative', height: TOTAL_H }}>
            {Array.from({ length: 23 }, (_, i) => i + 1).map((h) => {
              if (Math.abs(h * HOUR_H - nowTopPx) < 14) return null
              return (
                <span
                  key={h}
                  className="mono"
                  style={{
                    position: 'absolute',
                    top: h * HOUR_H - 7,
                    right: 8,
                    fontSize: 10.5,
                    color: 'var(--fg4)',
                    lineHeight: 1
                  }}
                >
                  {String(h).padStart(2, '0')}:00
                </span>
              )
            })}

            {/* Red Current-Time Pill (Notion Calendar Signature!) */}
            <div
              className="mono"
              style={{
                position: 'absolute',
                top: nowTopPx - 9,
                right: 4,
                height: 18,
                padding: '0 5px',
                borderRadius: 4,
                background: '#e0483e',
                color: '#ffffff',
                fontSize: 10.5,
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                zIndex: 15,
                pointerEvents: 'none'
              }}
            >
              {nowLabel}
            </div>
          </div>

          {/* Day Columns Grid */}
          <div
            ref={colsContainerRef}
            style={{
              flex: 1,
              position: 'relative',
              height: TOTAL_H,
              display: 'grid',
              gridTemplateColumns: `repeat(${visibleDates.length}, 1fr)`
            }}
          >
            {/* Horizontal 24-hour Grid Lines */}
            {Array.from({ length: 24 }, (_, h) => (
              <React.Fragment key={h}>
                {h > 0 ? (
                  <div
                    style={{
                      position: 'absolute',
                      left: 0,
                      right: 0,
                      top: h * HOUR_H,
                      height: 1,
                      background: 'var(--line)',
                      pointerEvents: 'none'
                    }}
                  />
                ) : null}
                {/* Subtle half-hour guide */}
                <div
                  style={{
                    position: 'absolute',
                    left: 0,
                    right: 0,
                    top: h * HOUR_H + HOUR_H / 2,
                    borderTop: '1px dashed var(--line)',
                    opacity: 0.35,
                    pointerEvents: 'none'
                  }}
                />
              </React.Fragment>
            ))}

            {/* Live Red Current-Time Horizontal Line */}
            <div
              style={{
                position: 'absolute',
                left: 0,
                right: 0,
                top: nowTopPx,
                height: 1.5,
                background: '#e0483e',
                zIndex: 14,
                pointerEvents: 'none'
              }}
            >
              <span
                style={{
                  position: 'absolute',
                  left: -3,
                  top: -2.5,
                  width: 6,
                  height: 6,
                  borderRadius: 99,
                  background: '#e0483e'
                }}
              />
            </div>

            {/* Day Columns + Interactive Event Blocks */}
            {dayColumns.map(({ iso, items }) => {
              const createPreview =
                drag?.kind === 'create' && drag.date === iso
                  ? {
                      startMin: Math.min(drag.anchorMin, drag.currentMin),
                      endMin: Math.max(
                        Math.min(drag.anchorMin, drag.currentMin) + 30,
                        Math.max(drag.anchorMin, drag.currentMin)
                      )
                    }
                  : null

              return (
                <div
                  key={iso}
                  style={{
                    position: 'relative',
                    height: TOTAL_H,
                    borderLeft: '1px solid var(--line)',
                    cursor: server?.status.kind === 'online' ? 'cell' : 'default'
                  }}
                  onMouseDown={(e) => beginCreate(e, iso)}
                >
                  {/* Drag-to-create translucent selection block */}
                  {createPreview ? (
                    <div
                      style={{
                        position: 'absolute',
                        left: 3,
                        right: 3,
                        top: (createPreview.startMin / 60) * HOUR_H,
                        height: Math.max(20, ((createPreview.endMin - createPreview.startMin) / 60) * HOUR_H),
                        borderRadius: 6,
                        background: isDark ? 'rgba(92, 167, 214, 0.28)' : 'rgba(108, 188, 240, 0.32)',
                        border: '1px solid #5ca7d6',
                        padding: '3px 7px',
                        fontSize: 11.5,
                        color: isDark ? '#d0ecfc' : '#1b4a69',
                        zIndex: 20,
                        pointerEvents: 'none'
                      }}
                    >
                      新日程 · {formatMinToHHMM(createPreview.startMin)} – {formatMinToHHMM(createPreview.endMin)}
                    </div>
                  ) : null}

                  {/* Scheduled Event Blocks */}
                  {items.map((inst) => {
                    const theme = getEventTheme(inst.event.color, isDark)
                    const topPx = (inst.startMin / 60) * HOUR_H
                    const heightPx = Math.max(22, ((inst.endMin - inst.startMin) / 60) * HOUR_H - 2)
                    const isDraggingThis =
                      (drag?.kind === 'move' && drag.moved && drag.event.id === inst.event.id) ||
                      (drag?.kind === 'resize' && drag.moved && drag.event.id === inst.event.id)

                    const widthPct = 100 / inst.cols
                    const leftPct = inst.col * widthPct
                    const compact = heightPx < 38
                    const done = Boolean(inst.event.completed)

                    return (
                      <div
                        key={inst.key}
                        onMouseDown={(e) => beginMove(e, inst)}
                        style={{
                          position: 'absolute',
                          top: topPx + 1,
                          height: heightPx,
                          left: `calc(${leftPct}% + 2px)`,
                          width: `calc(${widthPct}% - 4px)`,
                          borderRadius: 6,
                          background: theme.bg,
                          border: `1px solid ${isModal ? 'var(--canvas)' : 'var(--inspector)'}`,
                          borderLeft: `3.5px solid ${theme.bar}`,
                          padding: compact ? '2px 7px' : '5px 8px',
                          overflow: 'hidden',
                          cursor: isDraggingThis ? 'grabbing' : 'pointer',
                          opacity: done ? 0.52 : isDraggingThis ? 0.88 : 1,
                          zIndex: isDraggingThis ? 25 : 4 + inst.col,
                          boxShadow: isDraggingThis ? '0 6px 18px var(--shadow)' : 'none',
                          display: 'flex',
                          flexDirection: compact ? 'row' : 'column',
                          alignItems: compact ? 'center' : 'flex-start',
                          gap: compact ? 6 : 2
                        }}
                        title={`${inst.event.title}\n${formatMinToHHMM(inst.startMin)} – ${formatMinToHHMM(inst.endMin)}${inst.event.note ? '\n' + inst.event.note : ''}`}
                      >
                        <div
                          style={{
                            fontSize: 12.5,
                            color: theme.title,
                            lineHeight: 1.28,
                            textDecoration: done ? 'line-through' : 'none',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                            whiteSpace: 'nowrap',
                            maxWidth: '100%'
                          }}
                        >
                          {inst.event.title}
                        </div>
                        <div
                          className="mono"
                          style={{
                            fontSize: 11,
                            color: theme.meta,
                            lineHeight: 1.2,
                            whiteSpace: 'nowrap'
                          }}
                        >
                          {formatMinToHHMM(inst.startMin)} – {formatMinToHHMM(inst.endMin)}
                        </div>
                        {!compact && heightPx >= 64 && inst.event.note ? (
                          <div
                            style={{
                              fontSize: 11.5,
                              color: theme.meta,
                              opacity: 0.85,
                              marginTop: 2,
                              overflow: 'hidden',
                              textOverflow: 'ellipsis',
                              display: '-webkit-box',
                              WebkitLineClamp: 2,
                              WebkitBoxOrient: 'vertical'
                            }}
                          >
                            {inst.event.note}
                          </div>
                        ) : null}

                        {/* Bottom Resize Handle (drag vertically to change duration) */}
                        <div
                          onMouseDown={(e) => beginResize(e, inst)}
                          style={{
                            position: 'absolute',
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 7,
                            cursor: 'ns-resize'
                          }}
                        />
                      </div>
                    )
                  })}
                </div>
              )
            })}
          </div>
        </div>
      </div>
    </div>
  )
}

function NotionEventModal({
  server,
  editing,
  onClose,
  onSaved
}: {
  server: ServerRuntime
  editing:
    | { kind: 'new'; draft: DraftEvent }
    | { kind: 'edit'; item: PersonalCalendarEvent }
  onClose: () => void
  onSaved: () => void
}) {
  const initItem = editing.kind === 'edit' ? editing.item : null
  const initDraft = editing.kind === 'new' ? editing.draft : null

  const [title, setTitle] = useState(initItem?.title ?? '')
  const [date, setDate] = useState(initItem?.date ?? initDraft?.date ?? todayIsoDate())
  const [startTime, setStartTime] = useState(() => {
    const h = initItem ? initItem.start_hour : initDraft?.startHour ?? 9
    const m = initItem ? initItem.start_minute : initDraft?.startMinute ?? 0
    return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`
  })
  const [endTime, setEndTime] = useState(() => {
    const h = initItem ? initItem.start_hour : initDraft?.startHour ?? 9
    const m = initItem ? initItem.start_minute : initDraft?.startMinute ?? 0
    const dur = initItem ? initItem.duration_minutes : initDraft?.durationMinutes ?? 60
    return formatMinToHHMM(Math.min(23 * 60 + 55, h * 60 + m + dur))
  })
  const [repeat, setRepeat] = useState<'once' | 'daily' | 'weekdays' | 'weekly'>(initItem?.repeat_rule ?? 'once')
  const [color, setColor] = useState<CalendarEventColor>((initItem?.color as CalendarEventColor) || 'blue')
  const [note, setNote] = useState(initItem?.note ?? '')
  const [completed, setCompleted] = useState(Boolean(initItem?.completed))
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const computedDuration = useMemo(() => {
    const [sh, sm] = startTime.split(':').map((n) => Number(n) || 0)
    const [eh, em] = endTime.split(':').map((n) => Number(n) || 0)
    const diff = eh * 60 + em - (sh * 60 + sm)
    return diff >= 15 ? diff : 30
  }, [endTime, startTime])

  const save = async () => {
    if (!title.trim()) return
    const [sh, sm] = startTime.split(':').map((n) => Number(n) || 0)
    const [eh, em] = endTime.split(':').map((n) => Number(n) || 0)
    const dur = eh * 60 + em - (sh * 60 + sm)
    if (dur < 15) {
      setErr('结束时间需晚于开始时间至少 15 分钟')
      return
    }

    setSaving(true)
    setErr(null)
    try {
      const payload: Omit<PersonalCalendarEvent, 'id'> = {
        title: title.trim(),
        date,
        start_hour: sh,
        start_minute: sm,
        duration_minutes: dur,
        repeat_rule: repeat,
        color,
        note: note.trim(),
        completed
      }
      if (editing.kind === 'edit') {
        await api.updateCalendarEvent(server.config.id, editing.item.id, { ...editing.item, ...payload })
      } else {
        await api.createCalendarEvent(server.config.id, payload)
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
      <div className="modal-card" style={{ width: 430 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h2>{editing.kind === 'new' ? '新建个人日程' : '编辑个人日程'}</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          <div>
            <label className="field-label">日程标题</label>
            <input
              className="text-input"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="例如：项目周会、深度开发、健身"
              autoFocus
              onKeyDown={(e) => {
                if (e.key === 'Enter') {
                  e.preventDefault()
                  void save()
                }
              }}
            />
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1.2fr 1fr 1fr', gap: 8 }}>
            <div>
              <label className="field-label">日期</label>
              <input type="date" className="text-input" value={date} onChange={(e) => setDate(e.target.value)} />
            </div>
            <div>
              <label className="field-label">开始</label>
              <input type="time" className="text-input" value={startTime} onChange={(e) => setStartTime(e.target.value)} />
            </div>
            <div>
              <label className="field-label">结束（{computedDuration}m）</label>
              <input type="time" className="text-input" value={endTime} onChange={(e) => setEndTime(e.target.value)} />
            </div>
          </div>

          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
            <div>
              <label className="field-label">重复</label>
              <select
                className="select-input"
                value={repeat}
                onChange={(e) => setRepeat(e.target.value as 'once' | 'daily' | 'weekdays' | 'weekly')}
              >
                <option value="once">不重复</option>
                <option value="daily">每天</option>
                <option value="weekdays">工作日</option>
                <option value="weekly">每周</option>
              </select>
            </div>
            <div>
              <label className="field-label">颜色标签</label>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, height: 36 }}>
                {COLOR_KEYS.map((c) => {
                  const selected = color === c.id
                  return (
                    <button
                      key={c.id}
                      type="button"
                      title={c.label}
                      onClick={() => setColor(c.id)}
                      style={{
                        width: 22,
                        height: 22,
                        borderRadius: 99,
                        border: selected ? '2px solid var(--fg)' : '2px solid transparent',
                        background: c.dot,
                        display: 'grid',
                        placeItems: 'center',
                        padding: 0
                      }}
                    >
                      {selected ? <Check size={12} color="#fff" strokeWidth={2.5} /> : null}
                    </button>
                  )
                })}
              </div>
            </div>
          </div>

          <div>
            <label className="field-label">备注</label>
            <textarea
              className="text-area"
              rows={3}
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder="会议链接、地点或要点…"
            />
          </div>

          {editing.kind === 'edit' ? (
            <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 13.5, color: 'var(--fg2)', cursor: 'pointer' }}>
              <input type="checkbox" checked={completed} onChange={(e) => setCompleted(e.target.checked)} />
              标记为已完成
            </label>
          ) : null}
        </div>

        <div className="modal-foot" style={{ justifyContent: 'space-between' }}>
          <div>
            {editing.kind === 'edit' ? (
              <button
                type="button"
                className="pill-btn danger"
                onClick={async () => {
                  await api.deleteCalendarEvent(server.config.id, editing.item.id)
                  onSaved()
                }}
              >
                删除
              </button>
            ) : null}
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="pill-btn quiet" onClick={onClose}>
              取消
            </button>
            <button type="button" className="pill-btn primary" disabled={saving || !title.trim()} onClick={() => void save()}>
              {saving ? <Spinner size={12} /> : null}
              保存
            </button>
          </div>
        </div>
      </div>
    </div>
  )
}
