import React, { useEffect, useState } from 'react'
import {
  ArrowUpToLine,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  ChevronUp,
  Clock,
  FileCode,
  GitMerge,
  Pause,
  Play,
  RotateCcw,
  StopCircle,
  Trash2,
  XCircle
} from 'lucide-react'
import type { BotRef, BotTask, V2CLIDiffReport } from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import type { BotSessionSnapshot } from '../core/botSession'
import { extractToolTarget, formatDuration, formatToolVerb } from '../core/format'
import { AgentIcon, Spinner, TypingDots } from './UIPrimitives'

function TaskStatusIcon({ status }: { status: BotTask['status'] }) {
  if (status === 'running') return <Spinner size={14} />
  if (status === 'queued') return <Clock size={14} style={{ color: 'var(--fg3)' }} />
  if (status === 'paused') return <Pause size={14} style={{ color: 'var(--warn)' }} />
  if (status === 'completed') return <CheckCircle2 size={14} style={{ color: 'var(--ok)' }} />
  if (status === 'failed') return <XCircle size={14} style={{ color: 'var(--danger)' }} />
  return <StopCircle size={14} style={{ color: 'var(--fg4)' }} />
}

export function TaskCard({
  task,
  botRef,
  stallMs = 180_000,
  onOpenFile
}: {
  task: BotTask
  botRef: BotRef
  stallMs?: number
  onOpenFile?: (path: string) => void
}) {
  const isLive = task.status === 'running' || task.status === 'queued'
  const [expanded, setExpanded] = useState(isLive || task.awaiting > 0)
  const [openSteps, setOpenSteps] = useState<Record<string, boolean>>({})
  const [now, setNow] = useState(Date.now())

  useEffect(() => {
    if (!isLive) return
    const t = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(t)
  }, [isLive])

  const elapsed = task.duration ?? task.activeMs + (task.started ? Math.max(0, now - task.started) : 0)
  const quietMs = task.status === 'running' ? Math.max(0, now - Math.max(task.lastEvent, task.lastBeat)) : 0
  const isStalled = task.status === 'running' && quietMs > stallMs

  const act = (action: string) => {
    void api.taskAction(botRef.server, botRef.device, botRef.bot, task.id, action)
  }

  return (
    <div className={`card-box ${task.awaiting > 0 ? 'is-warn' : ''}`} style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <TaskStatusIcon status={task.status} />
        <button
          type="button"
          style={{
            border: 0,
            background: 'transparent',
            textAlign: 'left',
            flex: 1,
            minWidth: 0,
            padding: 0
          }}
          onClick={() => setExpanded((v) => !v)}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <strong style={{ fontSize: 13, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
              {task.title}
            </strong>
            {task.awaiting > 0 ? <span className="chip is-warn">等你确认</span> : null}
          </div>
          <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 2 }}>
            {formatDuration(elapsed)} · {task.steps.length} 步
            {task.files.length > 0 ? ` · ${task.files.length} 文件` : ''}
            {task.pausing ? ' · 正在暂停…' : ''}
          </div>
        </button>

        <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
          {task.status === 'running' ? (
            <button type="button" className="icon-btn" title="暂停" onClick={() => act('pause')}>
              <Pause size={13} />
            </button>
          ) : null}
          {task.status === 'paused' ? (
            <button type="button" className="icon-btn" title="继续" onClick={() => act('resume')}>
              <Play size={13} />
            </button>
          ) : null}
          {task.status === 'queued' ? (
            <button type="button" className="icon-btn" title="下一个做" onClick={() => act('top')}>
              <ArrowUpToLine size={13} />
            </button>
          ) : null}
          {task.status === 'running' || task.status === 'queued' || task.status === 'paused' ? (
            <button type="button" className="icon-btn" title="取消任务" onClick={() => act('cancel')}>
              <StopCircle size={13} />
            </button>
          ) : null}
          {task.status === 'failed' || task.status === 'cancelled' ? (
            <button type="button" className="icon-btn" title="重试" onClick={() => act('retry')}>
              <RotateCcw size={13} />
            </button>
          ) : null}
          <button type="button" className="icon-btn" onClick={() => setExpanded((v) => !v)}>
            {expanded ? <ChevronDown size={14} /> : <ChevronRight size={14} />}
          </button>
        </div>
      </div>

      {task.status === 'running' && quietMs > 15_000 && !isStalled ? (
        <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 11.5, color: 'var(--fg3)' }}>
          <TypingDots /> 仍在工作…
        </div>
      ) : null}

      {isStalled ? (
        <div className="banner warn" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
          <span>任务长时间无新输出，可能已卡住</span>
          <div style={{ display: 'flex', gap: 6 }}>
            <button type="button" className="pill-btn compact secondary" onClick={() => act('cancel')}>
              停止
            </button>
            <button type="button" className="pill-btn compact primary" onClick={() => act('retry')}>
              停止并重试
            </button>
          </div>
        </div>
      ) : null}

      {expanded ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 7, borderTop: '1px solid var(--line)', paddingTop: 8 }}>
          {task.input ? (
            <div style={{ fontSize: 12, color: 'var(--fg3)' }}>要求：{task.input}</div>
          ) : null}

          {task.steps.length > 0 ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
              {task.steps.map((s) => {
                const isOpen = Boolean(openSteps[s.id])
                const target = extractToolTarget(s.args)
                return (
                  <div key={s.id} style={{ background: 'var(--canvas)', border: '1px solid var(--line)', borderRadius: 8, padding: '5px 8px' }}>
                    <button
                      type="button"
                      style={{
                        width: '100%',
                        border: 0,
                        background: 'transparent',
                        display: 'flex',
                        alignItems: 'center',
                        gap: 6,
                        padding: 0,
                        fontSize: 12,
                        textAlign: 'left'
                      }}
                      onClick={() => setOpenSteps((m) => ({ ...m, [s.id]: !m[s.id] }))}
                    >
                      {!s.done ? (
                        <Spinner size={11} />
                      ) : s.error || s.denied ? (
                        <XCircle size={12} style={{ color: 'var(--danger)' }} />
                      ) : (
                        <CheckCircle2 size={12} style={{ color: 'var(--ok)' }} />
                      )}
                      <span style={{ fontWeight: 500 }}>{formatToolVerb(s.tool)}</span>
                      {target ? (
                        <span className="mono" style={{ flex: 1, color: 'var(--fg3)', fontSize: 11, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                          {target}
                        </span>
                      ) : (
                        <span style={{ flex: 1 }} />
                      )}
                      {s.done && s.doneAt ? (
                        <span style={{ fontSize: 10.5, color: 'var(--fg4)' }}>{formatDuration(s.doneAt - s.at)}</span>
                      ) : null}
                      {s.output ? (isOpen ? <ChevronDown size={12} /> : <ChevronRight size={12} />) : null}
                    </button>
                    {isOpen && s.output ? (
                      <pre
                        className="selectable"
                        style={{
                          margin: '6px 0 0',
                          padding: 8,
                          borderRadius: 6,
                          background: 'var(--code)',
                          fontSize: 11,
                          maxHeight: 220,
                          overflow: 'auto',
                          whiteSpace: 'pre-wrap'
                        }}
                      >
                        {s.output}
                      </pre>
                    ) : null}
                  </div>
                )
              })}
            </div>
          ) : null}

          {task.thinking ? (
            <div style={{ fontSize: 11.5, fontStyle: 'italic', color: 'var(--fg4)', whiteSpace: 'pre-wrap' }}>
              {task.thinking}
            </div>
          ) : null}

          {task.text ? (
            <div style={{ fontSize: 12.5, color: 'var(--fg2)', whiteSpace: 'pre-wrap' }}>{task.text}</div>
          ) : null}

          {task.error ? (
            <div className="banner danger" style={{ marginBottom: 0 }}>
              {task.error}
            </div>
          ) : null}

          {task.summary ? (
            <div style={{ fontSize: 12.5, color: 'var(--fg)', whiteSpace: 'pre-wrap' }}>{task.summary}</div>
          ) : null}

          {task.files.length > 0 ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
              {task.files.map((f) => (
                <button
                  key={f}
                  type="button"
                  className="chip is-btn mono"
                  onClick={() => onOpenFile?.(f)}
                >
                  <FileCode size={11} />
                  {f}
                </button>
              ))}
            </div>
          ) : null}
        </div>
      ) : null}
    </div>
  )
}

export function TaskDock({
  snapshot,
  onOpenTray
}: {
  snapshot: BotSessionSnapshot
  onOpenTray: () => void
}) {
  const all = Object.values(snapshot.tasks)
  const openTasks = all.filter((t) => t.status === 'running' || t.status === 'queued' || t.status === 'paused')
  if (openTasks.length === 0) return null

  const awaiting = openTasks.reduce((acc, t) => acc + t.awaiting, 0)
  const lead =
    openTasks.find((t) => t.awaiting > 0) ??
    openTasks.find((t) => t.status === 'running') ??
    openTasks[0]

  return (
    <button
      type="button"
      onClick={onOpenTray}
      style={{
        height: 32,
        padding: '0 12px',
        borderRadius: 10,
        border: '1px solid var(--line)',
        background: awaiting > 0 ? 'var(--warn-soft)' : 'var(--s2)',
        color: awaiting > 0 ? 'var(--warn)' : 'var(--fg)',
        display: 'flex',
        alignItems: 'center',
        gap: 8,
        fontSize: 12
      }}
    >
      {lead.status === 'running' ? <Spinner size={12} /> : <span className="status-dot online" />}
      <span style={{ fontWeight: 500, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
        {lead.title}
      </span>
      <span style={{ color: 'var(--fg3)', fontSize: 11.5 }}>
        {lead.steps.length} 步{openTasks.length > 1 ? ` · 共 ${openTasks.length} 个任务` : ''}
      </span>
      <ChevronUp size={13} style={{ marginLeft: 'auto', color: 'var(--fg3)' }} />
    </button>
  )
}

export function TaskTrayPopover({
  anchorRect,
  server,
  botRef,
  snapshot,
  onClose
}: {
  anchorRect: DOMRect
  server: ServerRuntime
  botRef: BotRef
  snapshot: BotSessionSnapshot
  onClose: () => void
}) {
  const { refreshV2Status, sendV2Frame } = useApp()
  const [diffByTask, setDiffByTask] = useState<Record<string, V2CLIDiffReport>>({})
  const [openDiff, setOpenDiff] = useState<Record<string, boolean>>({})

  const cliTasks = server.v2.cliTasks.filter((t) => !t.bot_id || t.bot_id === botRef.bot)
  const tasks = Object.values(snapshot.tasks)
  const awaiting = tasks.filter((t) => t.awaiting > 0)
  const running = tasks.filter((t) => t.status === 'running' && t.awaiting === 0)
  const queued = tasks.filter((t) => t.status === 'queued')
  const paused = tasks.filter((t) => t.status === 'paused')
  const recent = tasks
    .filter((t) => (t.status === 'completed' || t.status === 'failed' || t.status === 'cancelled') && Date.now() - (t.ended ?? t.created) < 30 * 60_000)
    .slice(-3)

  const toggleDiff = async (taskId: string) => {
    if (openDiff[taskId]) {
      setOpenDiff((m) => ({ ...m, [taskId]: false }))
      return
    }
    setOpenDiff((m) => ({ ...m, [taskId]: true }))
    if (!diffByTask[taskId]) {
      try {
        const rep = await api.getCliTaskDiff(server.config.id, taskId)
        setDiffByTask((m) => ({ ...m, [taskId]: rep }))
      } catch {
        // ignore
      }
    }
  }

  const renderSection = (title: string, list: BotTask[]) => {
    if (list.length === 0) return null
    return (
      <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
        <div style={{ fontSize: 11.5, fontWeight: 600, color: 'var(--fg3)' }}>
          {title} ({list.length})
        </div>
        {list.map((t) => (
          <TaskCard key={t.id} task={t} botRef={botRef} />
        ))}
      </div>
    )
  }

  const isEmpty = cliTasks.length === 0 && awaiting.length === 0 && running.length === 0 && queued.length === 0 && paused.length === 0 && recent.length === 0

  return (
    <>
      <div style={{ position: 'fixed', inset: 0, zIndex: 199 }} onClick={onClose} />
      <div
        className="popover-panel"
        style={{
          right: Math.max(12, window.innerWidth - anchorRect.right),
          top: anchorRect.bottom + 6,
          width: 460,
          maxHeight: 480,
          display: 'flex',
          flexDirection: 'column'
        }}
      >
        <div style={{ padding: '10px 14px', borderBottom: '1px solid var(--line)', display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
          <strong style={{ fontSize: 13 }}>后台任务与 Agent 协同</strong>
          <button type="button" className="pill-btn quiet compact" onClick={onClose}>
            关闭
          </button>
        </div>

        <div style={{ flex: 1, overflowY: 'auto', padding: 12, display: 'flex', flexDirection: 'column', gap: 12 }}>
          {isEmpty ? (
            <div style={{ padding: 28, textAlign: 'center', color: 'var(--fg4)', fontSize: 12.5 }}>
              当前没有活跃的后台任务
            </div>
          ) : null}

          {cliTasks.length > 0 ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
              <div style={{ fontSize: 11.5, fontWeight: 600, color: 'var(--fg3)' }}>
                Agent 协同任务 ({cliTasks.length})
              </div>
              {cliTasks.map((ct) => (
                <div key={ct.id} className="card-box" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 7 }}>
                    <AgentIcon id={ct.cli} size={16} />
                    <strong style={{ fontSize: 12.5 }}>{ct.cli}</strong>
                    {ct.role ? <span className="chip">{ct.role}</span> : null}
                    {ct.branch ? <span className="chip mono">{ct.branch}</span> : null}
                    <span style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--fg3)' }}>{ct.status}</span>
                  </div>
                  {ct.prompt_brief ? <div style={{ fontSize: 12, color: 'var(--fg2)' }}>{ct.prompt_brief}</div> : null}
                  <div style={{ display: 'flex', gap: 6 }}>
                    <button type="button" className="pill-btn secondary compact" onClick={() => void toggleDiff(ct.id)}>
                      {openDiff[ct.id] ? '隐藏 Diff' : 'Diff'}
                    </button>
                    {ct.branch && !ct.merged ? (
                      <button
                        type="button"
                        className="pill-btn primary compact"
                        onClick={async () => {
                          await api.mergeCliTask(server.config.id, ct.id, true)
                          void refreshV2Status(server.config.id)
                        }}
                      >
                        <GitMerge size={11} /> 合并分支
                      </button>
                    ) : null}
                    <button
                      type="button"
                      className="pill-btn secondary compact"
                      onClick={async () => {
                        await api.cleanupCliTask(server.config.id, ct.id)
                        void refreshV2Status(server.config.id)
                      }}
                    >
                      <Trash2 size={11} /> 清理
                    </button>
                    <button
                      type="button"
                      className="pill-btn danger compact"
                      onClick={() =>
                        void sendV2Frame(server.config.id, { type: 'cli.cancel', payload: { task_id: ct.id } })
                      }
                    >
                      叫停
                    </button>
                  </div>
                  {openDiff[ct.id] ? (
                    <pre
                      className="selectable"
                      style={{
                        margin: 0,
                        padding: 8,
                        borderRadius: 7,
                        background: 'var(--code)',
                        fontSize: 11,
                        maxHeight: 160,
                        overflow: 'auto'
                      }}
                    >
                      {diffByTask[ct.id]?.patch || diffByTask[ct.id]?.stat || '加载中…'}
                    </pre>
                  ) : null}
                </div>
              ))}
            </div>
          ) : null}

          {renderSection('等你确认', awaiting)}
          {renderSection('运行中', running)}
          {renderSection('排队中', queued)}
          {renderSection('已暂停 / 待办', paused)}
          {renderSection('最近完成', recent)}
        </div>
      </div>
    </>
  )
}
