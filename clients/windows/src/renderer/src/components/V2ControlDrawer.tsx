import React, { useEffect, useRef, useState } from 'react'
import {
  CheckCircle2,
  GitMerge,
  Globe,
  RefreshCw,
  RotateCcw,
  Shield,
  StopCircle,
  Terminal,
  Trash2
} from 'lucide-react'
import type { BotMemoryView, V2CLIDiffReport } from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import { Spinner } from './UIPrimitives'

type V2Tab = 'approvals' | 'verify' | 'logs' | 'memory' | 'peers'

export function V2ControlDrawer({
  anchorRect,
  server,
  botId,
  onClose
}: {
  anchorRect: DOMRect
  server: ServerRuntime
  botId: string
  onClose: () => void
}) {
  const { refreshV2Status, sendV2Frame } = useApp()
  const [tab, setTab] = useState<V2Tab>('approvals')
  const [activeVerifyId, setActiveVerifyId] = useState<string | null>(null)
  const [verifyText, setVerifyText] = useState('')
  const [selectedTaskId, setSelectedTaskId] = useState<string | null>(null)
  const [showDiff, setShowDiff] = useState(false)
  const [diffReport, setDiffReport] = useState<V2CLIDiffReport | null>(null)
  const [diffLoading, setDiffLoading] = useState(false)
  const [actionMsg, setActionMsg] = useState<string | null>(null)

  const [memory, setMemory] = useState<BotMemoryView | null>(null)
  const [focusDraft, setFocusDraft] = useState('')
  const [savingFocus, setSavingFocus] = useState(false)

  const dragStartRef = useRef<{ x: number; y: number; nx: number; ny: number } | null>(null)

  useEffect(() => {
    void refreshV2Status(server.config.id)
  }, [refreshV2Status, server.config.id])

  useEffect(() => {
    if (tab === 'memory') {
      void api
        .getBotMemory(server.config.id, botId)
        .then((m) => {
          setMemory(m)
          setFocusDraft(m.focus?.content ?? '')
        })
        .catch(() => {})
    }
  }, [botId, server.config.id, tab])

  useEffect(() => {
    if (tab === 'logs' && selectedTaskId) {
      void sendV2Frame(server.config.id, {
        type: 'cli.log.subscribe',
        payload: { task_id: selectedTaskId }
      })
    }
  }, [selectedTaskId, sendV2Frame, server.config.id, tab])

  const loadDiff = async (taskId: string) => {
    setDiffLoading(true)
    setShowDiff(true)
    try {
      const rep = await api.getCliTaskDiff(server.config.id, taskId)
      setDiffReport(rep)
    } catch (e) {
      setActionMsg(e instanceof Error ? e.message : String(e))
    } finally {
      setDiffLoading(false)
    }
  }

  const v2 = server.v2
  const activeTask = v2.cliTasks.find((t) => t.id === selectedTaskId) ?? v2.cliTasks[0] ?? null
  const activeVerify = v2.verifications.find((v) => v.id === activeVerifyId) ?? null
  const verifyFrameUrl = activeVerify ? v2.verifyFrames[activeVerify.id] : undefined

  const handleCanvasMouseDown = (e: React.MouseEvent<HTMLImageElement>) => {
    const rect = e.currentTarget.getBoundingClientRect()
    dragStartRef.current = {
      x: e.clientX,
      y: e.clientY,
      nx: Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width)),
      ny: Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height))
    }
  }

  const handleCanvasMouseUp = (e: React.MouseEvent<HTMLImageElement>) => {
    if (!activeVerify || !dragStartRef.current) return
    const rect = e.currentTarget.getBoundingClientRect()
    const nx = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width))
    const ny = Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height))
    const dist = Math.hypot(e.clientX - dragStartRef.current.x, e.clientY - dragStartRef.current.y)
    if (dist < 6) {
      void sendV2Frame(server.config.id, {
        type: 'verify.input',
        payload: { session_id: activeVerify.id, event: { type: 'click', x: nx, y: ny, normalized: true } }
      })
    } else {
      void sendV2Frame(server.config.id, {
        type: 'verify.input',
        payload: {
          session_id: activeVerify.id,
          event: {
            type: 'drag',
            x: dragStartRef.current.nx,
            y: dragStartRef.current.ny,
            end_x: nx,
            end_y: ny,
            normalized: true,
            duration_ms: 240
          }
        }
      })
    }
    dragStartRef.current = null
  }

  return (
    <>
      <div style={{ position: 'fixed', inset: 0, zIndex: 199 }} onClick={onClose} />
      <div
        className="popover-panel"
        style={{
          right: Math.max(12, window.innerWidth - anchorRect.right),
          top: anchorRect.bottom + 6,
          width: Math.min(640, window.innerWidth - 32),
          height: Math.min(520, window.innerHeight - 90),
          display: 'flex',
          flexDirection: 'column'
        }}
      >
        {/* Header */}
        <div
          style={{
            padding: '10px 14px',
            borderBottom: '1px solid var(--line)',
            display: 'flex',
            alignItems: 'center',
            gap: 10
          }}
        >
          <Shield size={15} />
          <strong style={{ fontSize: 13.5 }}>Frog V2 总控中心</strong>
          <span
            className="chip"
            style={{
              height: 20,
              fontSize: 11,
              color: v2.connected ? 'var(--ok)' : 'var(--warn)'
            }}
          >
            <span
              className="status-dot"
              style={{ background: v2.connected ? 'var(--ok)' : 'var(--warn-dot)' }}
            />
            {v2.nodeId || (v2.connected ? '已连接' : '重连中')}
          </span>
          <div style={{ flex: 1 }} />
          <button
            type="button"
            className="icon-btn"
            title="刷新状态"
            onClick={() => void refreshV2Status(server.config.id)}
          >
            <RefreshCw size={13} />
          </button>
        </div>

        {/* Tabs */}
        <div style={{ padding: '8px 14px', borderBottom: '1px solid var(--line)' }}>
          <div className="segmented" style={{ width: '100%', justifyContent: 'space-between' }}>
            {(
              [
                ['approvals', `审批 (${v2.approvals.length})`],
                ['verify', `过验证 (${v2.verifications.length})`],
                ['logs', `Agent 日志 (${v2.cliTasks.length})`],
                ['memory', '目标与记忆'],
                ['peers', `节点互联 (${v2.peers.length})`]
              ] as [V2Tab, string][]
            ).map(([id, label]) => (
              <button
                key={id}
                type="button"
                className={tab === id ? 'is-on' : ''}
                style={{ flex: 1 }}
                onClick={() => setTab(id)}
              >
                {label}
              </button>
            ))}
          </div>
        </div>

        {actionMsg ? (
          <div style={{ padding: '6px 14px 0' }}>
            <div className="banner info" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
              <span>{actionMsg}</span>
              <button type="button" className="pill-btn quiet compact" onClick={() => setActionMsg(null)}>
                知道了
              </button>
            </div>
          </div>
        ) : null}

        {/* Content */}
        <div style={{ flex: 1, minHeight: 0, overflowY: 'auto', padding: 14 }}>
          {tab === 'approvals' ? (
            v2.approvals.length === 0 ? (
              <div style={{ padding: 36, textAlign: 'center', color: 'var(--fg4)' }}>当前没有待处理的 V2 安全审批</div>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                {v2.approvals.map((card) => (
                  <div key={card.id} className="card-box is-warn">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 6 }}>
                      <strong style={{ fontSize: 13 }}>{card.action}</strong>
                      {card.tainted ? <span className="chip is-danger">含外部污点</span> : null}
                      {card.target_domain ? <span className="chip mono">{card.target_domain}</span> : null}
                      <span style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--fg3)' }}>{card.bot_id}</span>
                    </div>
                    <div style={{ fontSize: 12.5, color: 'var(--fg)' }}>{card.summary}</div>
                    {card.reason ? <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 4 }}>{card.reason}</div> : null}
                    <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 10 }}>
                      <button
                        type="button"
                        className="pill-btn danger compact"
                        onClick={() => {
                          void sendV2Frame(server.config.id, {
                            type: 'approval.decide',
                            payload: { card_id: card.id, choice: 'deny' }
                          })
                          setTimeout(() => void refreshV2Status(server.config.id), 400)
                        }}
                      >
                        拒绝
                      </button>
                      {card.can_whitelist && card.whitelist_domain ? (
                        <button
                          type="button"
                          className="pill-btn secondary compact"
                          onClick={() => {
                            void sendV2Frame(server.config.id, {
                              type: 'approval.decide',
                              payload: {
                                card_id: card.id,
                                choice: 'allow_whitelist',
                                whitelist_domain: card.whitelist_domain
                              }
                            })
                            setTimeout(() => void refreshV2Status(server.config.id), 400)
                          }}
                        >
                          批准并加白名单 ({card.whitelist_domain})
                        </button>
                      ) : null}
                      <button
                        type="button"
                        className="pill-btn primary compact"
                        onClick={() => {
                          void sendV2Frame(server.config.id, {
                            type: 'approval.decide',
                            payload: { card_id: card.id, choice: 'allow_once' }
                          })
                          setTimeout(() => void refreshV2Status(server.config.id), 400)
                        }}
                      >
                        批准一次
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )
          ) : null}

          {tab === 'verify' ? (
            activeVerify ? (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
                  <div>
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{activeVerify.reason}</div>
                    <div className="mono" style={{ fontSize: 11, color: 'var(--fg3)' }}>
                      {activeVerify.bot_id} · {activeVerify.url}
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 6 }}>
                    <button
                      type="button"
                      className="pill-btn primary compact"
                      onClick={() => {
                        void sendV2Frame(server.config.id, {
                          type: 'verify.complete',
                          payload: { session_id: activeVerify.id }
                        })
                        setActiveVerifyId(null)
                        setTimeout(() => void refreshV2Status(server.config.id), 500)
                      }}
                    >
                      <CheckCircle2 size={12} />
                      完成验证
                    </button>
                    <button
                      type="button"
                      className="pill-btn quiet compact"
                      onClick={() => {
                        void sendV2Frame(server.config.id, {
                          type: 'verify.cancel',
                          payload: { session_id: activeVerify.id }
                        })
                        setActiveVerifyId(null)
                      }}
                    >
                      关闭
                    </button>
                  </div>
                </div>

                <div
                  style={{
                    height: 270,
                    background: '#000',
                    borderRadius: 10,
                    border: '1px solid var(--line)',
                    display: 'grid',
                    placeItems: 'center',
                    overflow: 'hidden'
                  }}
                >
                  {verifyFrameUrl ? (
                    <img
                      src={verifyFrameUrl}
                      alt="CDP 远程画面"
                      draggable={false}
                      onMouseDown={handleCanvasMouseDown}
                      onMouseUp={handleCanvasMouseUp}
                      style={{ maxWidth: '100%', maxHeight: '100%', cursor: 'crosshair', objectFit: 'contain' }}
                    />
                  ) : (
                    <div style={{ color: '#aaa', display: 'flex', alignItems: 'center', gap: 8, fontSize: 12 }}>
                      <Spinner size={14} /> 等待远程浏览器画面…
                    </div>
                  )}
                </div>

                <div style={{ display: 'flex', gap: 8 }}>
                  <input
                    className="text-input"
                    value={verifyText}
                    onChange={(e) => setVerifyText(e.target.value)}
                    placeholder="输入验证码 / 短信码并发送…"
                    onKeyDown={(e) => {
                      if (e.key === 'Enter' && verifyText.trim()) {
                        void sendV2Frame(server.config.id, {
                          type: 'verify.input',
                          payload: { session_id: activeVerify.id, event: { type: 'text', text: verifyText } }
                        })
                        setVerifyText('')
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="pill-btn primary"
                    disabled={!verifyText.trim()}
                    onClick={() => {
                      void sendV2Frame(server.config.id, {
                        type: 'verify.input',
                        payload: { session_id: activeVerify.id, event: { type: 'text', text: verifyText } }
                      })
                      setVerifyText('')
                    }}
                  >
                    发送文本
                  </button>
                </div>
              </div>
            ) : v2.verifications.length === 0 ? (
              <div style={{ padding: 36, textAlign: 'center', color: 'var(--fg4)' }}>当前没有等待人工过验证的浏览器会话</div>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                {v2.verifications.map((vs) => (
                  <div key={vs.id} className="card-box" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12 }}>
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 600, fontSize: 13 }}>{vs.reason || '需要人工验证'}</div>
                      <div className="mono" style={{ fontSize: 11.5, color: 'var(--fg3)', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                        {vs.bot_id} · {vs.url}
                      </div>
                    </div>
                    <button
                      type="button"
                      className="pill-btn primary"
                      onClick={() => {
                        setActiveVerifyId(vs.id)
                        void sendV2Frame(server.config.id, {
                          type: 'verify.ready',
                          payload: { session_id: vs.id }
                        })
                      }}
                    >
                      我现在有空，开始验证
                    </button>
                  </div>
                ))}
              </div>
            )
          ) : null}

          {tab === 'logs' ? (
            v2.cliTasks.length === 0 ? (
              <div style={{ padding: 36, textAlign: 'center', color: 'var(--fg4)' }}>暂无 Agent CLI 协同任务记录</div>
            ) : (
              <div style={{ display: 'flex', gap: 12, height: '100%' }}>
                <div style={{ width: 200, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 5, flex: 'none' }}>
                  {v2.cliTasks.map((t) => {
                    const isSel = activeTask?.id === t.id
                    return (
                      <button
                        key={t.id}
                        type="button"
                        className="card-box"
                        style={{
                          textAlign: 'left',
                          padding: '8px 9px',
                          background: isSel ? 'var(--s3)' : 'var(--s2)'
                        }}
                        onClick={() => {
                          setSelectedTaskId(t.id)
                          setShowDiff(false)
                        }}
                      >
                        <div style={{ display: 'flex', alignItems: 'center', gap: 5, fontSize: 12, fontWeight: 600 }}>
                          <Terminal size={12} />
                          <span>{t.cli}</span>
                          {t.role ? <span className="chip" style={{ height: 16, fontSize: 10 }}>{t.role}</span> : null}
                        </div>
                        <div style={{ fontSize: 11, color: 'var(--fg3)', marginTop: 3 }}>
                          {t.status}
                          {t.branch ? ` · ${t.branch}` : ''}
                          {t.merged ? ' · 已合并' : ''}
                        </div>
                        {t.prompt_brief ? (
                          <div style={{ fontSize: 11, color: 'var(--fg4)', marginTop: 2, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                            {t.prompt_brief}
                          </div>
                        ) : null}
                      </button>
                    )
                  })}
                </div>

                {activeTask ? (
                  <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 8 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                      <button
                        type="button"
                        className="pill-btn secondary compact"
                        onClick={() => (showDiff ? setShowDiff(false) : void loadDiff(activeTask.id))}
                      >
                        {showDiff ? '看日志' : '查看 Diff'}
                      </button>
                      {activeTask.branch && !activeTask.merged ? (
                        <button
                          type="button"
                          className="pill-btn primary compact"
                          onClick={async () => {
                            try {
                              const res = await api.mergeCliTask(server.config.id, activeTask.id, true)
                              setActionMsg(res.summary || (res.merged ? '已合并分支' : '合并未完成'))
                              void refreshV2Status(server.config.id)
                            } catch (e) {
                              setActionMsg(e instanceof Error ? e.message : String(e))
                            }
                          }}
                        >
                          <GitMerge size={12} />
                          合并分支
                        </button>
                      ) : null}
                      <button
                        type="button"
                        className="pill-btn secondary compact"
                        onClick={async () => {
                          try {
                            await api.cleanupCliTask(server.config.id, activeTask.id)
                            setActionMsg('已清理 Worktree')
                            void refreshV2Status(server.config.id)
                          } catch (e) {
                            setActionMsg(e instanceof Error ? e.message : String(e))
                          }
                        }}
                      >
                        <Trash2 size={12} />
                        清理
                      </button>
                      <button
                        type="button"
                        className="pill-btn danger compact"
                        onClick={() => {
                          void sendV2Frame(server.config.id, {
                            type: 'cli.cancel',
                            payload: { task_id: activeTask.id }
                          })
                        }}
                      >
                        <StopCircle size={12} />
                        叫停
                      </button>
                    </div>

                    <pre
                      className="selectable"
                      style={{
                        flex: 1,
                        margin: 0,
                        padding: 10,
                        borderRadius: 9,
                        background: 'var(--code)',
                        border: '1px solid var(--line)',
                        fontSize: 11.5,
                        overflow: 'auto',
                        whiteSpace: 'pre-wrap'
                      }}
                    >
                      {showDiff
                        ? diffLoading
                          ? '正在加载 Diff…'
                          : `${diffReport?.stat ?? ''}\n\n${diffReport?.patch ?? '(无差异)'}`
                        : v2.cliLogs[activeTask.id] || '等待日志输出…'}
                    </pre>
                  </div>
                ) : null}
              </div>
            )
          ) : null}

          {tab === 'memory' ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <div className="card-box">
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 6 }}>
                  <strong style={{ fontSize: 12.5 }}>FOCUS.md（目标与规划）</strong>
                  <span className="mono" style={{ fontSize: 11, color: focusDraft.length > 600 ? 'var(--danger)' : 'var(--fg3)' }}>
                    {focusDraft.length} / {memory?.focus?.usage?.max_chars ?? 600}
                  </span>
                </div>
                <textarea
                  className="text-area"
                  rows={4}
                  value={focusDraft}
                  onChange={(e) => setFocusDraft(e.target.value)}
                />
                <div style={{ display: 'flex', gap: 6, marginTop: 8 }}>
                  <button
                    type="button"
                    className="pill-btn primary compact"
                    disabled={savingFocus || focusDraft.length > (memory?.focus?.usage?.max_chars ?? 600)}
                    onClick={async () => {
                      setSavingFocus(true)
                      try {
                        await api.saveBotFocus(server.config.id, botId, focusDraft)
                        setActionMsg('已保存目标与规划')
                      } finally {
                        setSavingFocus(false)
                      }
                    }}
                  >
                    保存目标与规划
                  </button>
                  <button type="button" className="pill-btn secondary compact" onClick={() => setFocusDraft('')}>
                    清空
                  </button>
                  <button
                    type="button"
                    className="pill-btn quiet compact"
                    style={{ marginLeft: 'auto' }}
                    onClick={async () => {
                      await api.resetBotBrain(server.config.id, botId)
                      setActionMsg('已重置大脑会话')
                    }}
                  >
                    <RotateCcw size={12} />
                    重置大脑会话
                  </button>
                </div>
              </div>

              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10 }}>
                <div className="card-box">
                  <div style={{ fontWeight: 600, fontSize: 12, marginBottom: 6 }}>关于你的记忆 (USER.md)</div>
                  <div className="selectable" style={{ fontSize: 12, color: 'var(--fg2)', display: 'flex', flexDirection: 'column', gap: 4 }}>
                    {(memory?.user?.entries ?? []).length === 0
                      ? '暂无条目'
                      : memory?.user?.entries?.map((e) => <div key={e.id}>• {e.content}</div>)}
                  </div>
                </div>
                <div className="card-box">
                  <div style={{ fontWeight: 600, fontSize: 12, marginBottom: 6 }}>长期记忆 (MEMORY.md)</div>
                  <div className="selectable" style={{ fontSize: 12, color: 'var(--fg2)', display: 'flex', flexDirection: 'column', gap: 4 }}>
                    {(memory?.memory?.entries ?? []).length === 0
                      ? '暂无条目'
                      : memory?.memory?.entries?.map((e) => <div key={e.id}>• {e.content}</div>)}
                  </div>
                </div>
              </div>
            </div>
          ) : null}

          {tab === 'peers' ? (
            v2.peers.length === 0 ? (
              <div style={{ padding: 36, textAlign: 'center', color: 'var(--fg4)' }}>当前没有已连接的 FrogLink Mesh 节点</div>
            ) : (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                {v2.peers.map((p) => (
                  <div key={p.node_id} className="card-box" style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <span className={`status-dot ${p.online ? 'online' : 'offline'}`} />
                    <Globe size={15} style={{ color: 'var(--fg3)' }} />
                    <div style={{ flex: 1 }}>
                      <div style={{ fontWeight: 600, fontSize: 13 }}>{p.name || p.node_id}</div>
                      <div className="mono" style={{ fontSize: 11, color: 'var(--fg3)' }}>
                        {p.node_id} {p.network_tag ? `· ${p.network_tag}` : ''} {p.connected_via ? `· ${p.connected_via}` : ''}
                      </div>
                    </div>
                    {p.bots && p.bots.length > 0 ? <span className="chip">{p.bots.length} Bot</span> : null}
                  </div>
                ))}
              </div>
            )
          ) : null}
        </div>
      </div>
    </>
  )
}
