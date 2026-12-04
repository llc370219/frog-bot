import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { ArrowLeft, Lock, PenLine, Pin, Plus, Search, StickyNote, Trash2 } from 'lucide-react'
import type { Memo, MemoAccess, MemoDraft } from '@shared/types'
import { api } from '../core/api'
import type { ServerRuntime } from '../core/appStore'
import { formatIsoListTime } from '../core/format'
import { Spinner } from './UIPrimitives'

/**
 * 右下角备忘录：宿主机全局笔记，所有 Bot 都能主动读取（list_memos / read_memo）。
 * 每条备忘录的权限由用户决定：只读（AI 只能看）或可读写（AI 可用 update_memo 修改）。
 */
export function RightMemoPanel({ server, refreshKey }: { server: ServerRuntime | null; refreshKey: number }) {
  const serverId = server?.config.id ?? ''
  const online = server?.status.kind === 'online'

  const [memos, setMemos] = useState<Memo[]>([])
  const [loading, setLoading] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [search, setSearch] = useState('')
  // null = 列表视图；'new' = 尚未保存的新备忘录；其他为备忘录 ID
  const [openId, setOpenIdRaw] = useState<string | null>(null)
  const [editorKey, setEditorKey] = useState(0)
  const setOpenId = (id: string | null) => {
    setOpenIdRaw(id)
    setEditorKey((k) => k + 1)
  }

  const load = useCallback(async () => {
    if (!serverId || !online) return
    setLoading(true)
    try {
      setMemos(await api.listMemos(serverId))
      setErr(null)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }, [serverId, online])

  useEffect(() => {
    void load()
  }, [load, refreshKey])

  useEffect(() => {
    setOpenId(null)
  }, [serverId])

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase()
    if (!q) return memos
    return memos.filter((m) => `${m.title}\n${m.content}`.toLowerCase().includes(q))
  }, [memos, search])

  const upsertLocal = (m: Memo) =>
    setMemos((list) => {
      const idx = list.findIndex((x) => x.id === m.id)
      const next = idx >= 0 ? list.map((x) => (x.id === m.id ? m : x)) : [m, ...list]
      return sortMemos(next)
    })

  const toggleAccess = async (m: Memo) => {
    const access: MemoAccess = m.access === 'readwrite' ? 'read' : 'readwrite'
    upsertLocal({ ...m, access })
    try {
      upsertLocal(await api.updateMemo(serverId, m.id, { title: m.title, content: m.content, access, pinned: m.pinned }))
    } catch (e) {
      upsertLocal(m)
      setErr(e instanceof Error ? e.message : String(e))
    }
  }

  if (openId) {
    const memo = openId === 'new' ? null : memos.find((m) => m.id === openId) ?? null
    return (
      <MemoEditor
        key={editorKey}
        serverId={serverId}
        memo={memo}
        onSaved={(m) => {
          upsertLocal(m)
          // 新建后切换到真实 ID，但保持同一个编辑器实例（不丢焦点）
          if (openId === 'new') setOpenIdRaw(m.id)
        }}
        onDeleted={(id) => {
          setMemos((list) => list.filter((x) => x.id !== id))
          setOpenId(null)
        }}
        onBack={() => setOpenId(null)}
      />
    )
  }

  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', background: 'var(--inspector)' }}>
      <div style={headerStyle}>
        <StickyNote size={15} style={{ color: 'var(--fg3)' }} />
        <strong style={{ fontSize: 14, fontWeight: 500 }}>备忘录</strong>
        <span className="mono" style={{ fontSize: 12, color: 'var(--fg4)' }}>
          {memos.length}
        </span>
        {loading ? <Spinner size={12} /> : null}
        <div style={{ marginLeft: 'auto', display: 'inline-flex', alignItems: 'center', gap: 6 }}>
          <button
            type="button"
            className="icon-btn"
            style={{ width: 28, height: 28 }}
            title="新建备忘录"
            disabled={!online}
            onClick={() => setOpenId('new')}
          >
            <Plus size={15} />
          </button>
        </div>
      </div>

      <div style={{ padding: '8px 10px 4px', flex: 'none' }}>
        <div className="search-box" style={{ height: 30 }}>
          <Search size={14} />
          <input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="搜索备忘录…" />
        </div>
      </div>

      {err ? (
        <div className="banner danger" style={{ margin: '4px 10px', fontSize: 12.5 }}>
          {err}
        </div>
      ) : null}

      <div style={{ flex: 1, minHeight: 0, overflowY: 'auto', padding: '4px 6px 8px' }}>
        {!online ? (
          <div style={emptyStyle}>主机离线，无法读取备忘录</div>
        ) : filtered.length === 0 ? (
          <div style={emptyStyle}>
            <span>{search ? '没有匹配的备忘录' : '还没有备忘录'}</span>
            {!search ? (
              <span style={{ fontSize: 12, color: 'var(--fg4)' }}>记下的内容所有 Bot 都能主动读取</span>
            ) : null}
            {!search ? (
              <button type="button" className="pill-btn secondary compact" onClick={() => setOpenId('new')}>
                新建备忘录
              </button>
            ) : null}
          </div>
        ) : (
          filtered.map((m) => (
            <div
              key={m.id}
              className="memo-row"
              role="button"
              tabIndex={0}
              onClick={() => setOpenId(m.id)}
              onKeyDown={(e) => {
                if (e.key === 'Enter') setOpenId(m.id)
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, minWidth: 0 }}>
                {m.pinned ? <Pin size={12} style={{ color: 'var(--fg3)', flex: 'none' }} /> : null}
                <span style={rowTitleStyle}>{m.title || '未命名备忘录'}</span>
                <AccessBadge
                  access={m.access}
                  onClick={(e) => {
                    e.stopPropagation()
                    void toggleAccess(m)
                  }}
                />
              </div>
              <div style={{ display: 'flex', gap: 8, marginTop: 3, fontSize: 12.5, color: 'var(--fg4)', minWidth: 0 }}>
                <span style={{ flex: 'none' }}>{formatIsoListTime(m.updated_at)}</span>
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', color: 'var(--fg3)' }}>
                  {previewOf(m) || '无内容'}
                </span>
                {m.updated_by && m.updated_by !== 'user' ? (
                  <span className="chip is-ok" style={{ height: 18, fontSize: 11, marginLeft: 'auto', flex: 'none' }} title={`最近由 ${m.updated_by} 修改`}>
                    AI
                  </span>
                ) : null}
              </div>
            </div>
          ))
        )}
      </div>
    </div>
  )
}

function MemoEditor({
  serverId,
  memo,
  onSaved,
  onDeleted,
  onBack
}: {
  serverId: string
  memo: Memo | null
  onSaved: (m: Memo) => void
  onDeleted: (id: string) => void
  onBack: () => void
}) {
  const [title, setTitle] = useState(memo?.title ?? '')
  const [content, setContent] = useState(memo?.content ?? '')
  const [access, setAccess] = useState<MemoAccess>(memo?.access ?? 'read')
  const [pinned, setPinned] = useState(Boolean(memo?.pinned))
  const [status, setStatus] = useState<'idle' | 'dirty' | 'saving' | 'saved' | 'error'>('idle')
  const [err, setErr] = useState<string | null>(null)

  const idRef = useRef<string | null>(memo?.id ?? null)
  const dirtyRef = useRef(false)
  const chainRef = useRef<Promise<void>>(Promise.resolve())
  const timerRef = useRef<number | null>(null)
  const draftRef = useRef<MemoDraft>({ title, content, access, pinned })
  draftRef.current = { title, content, access, pinned }
  const onSavedRef = useRef(onSaved)
  onSavedRef.current = onSaved

  // AI（或其他客户端）在编辑期间修改了这条备忘录：本地没有未保存改动时同步最新内容。
  useEffect(() => {
    if (!memo || dirtyRef.current) return
    setTitle(memo.title)
    setContent(memo.content)
    setAccess(memo.access)
    setPinned(Boolean(memo.pinned))
  }, [memo?.updated_at]) // eslint-disable-line react-hooks/exhaustive-deps

  const flush = useCallback((): Promise<void> => {
    if (timerRef.current) {
      window.clearTimeout(timerRef.current)
      timerRef.current = null
    }
    chainRef.current = chainRef.current.then(async () => {
      if (!dirtyRef.current) return
      const draft = draftRef.current
      // 新备忘录在有内容前不创建，避免产生空白条目
      if (!idRef.current && !draft.title.trim() && !draft.content.trim()) {
        dirtyRef.current = false
        return
      }
      dirtyRef.current = false
      setStatus('saving')
      try {
        const saved = idRef.current
          ? await api.updateMemo(serverId, idRef.current, draft)
          : await api.createMemo(serverId, draft)
        idRef.current = saved.id
        onSavedRef.current(saved)
        setErr(null)
        setStatus(dirtyRef.current ? 'dirty' : 'saved')
      } catch (e) {
        dirtyRef.current = true
        setErr(e instanceof Error ? e.message : String(e))
        setStatus('error')
      }
    })
    return chainRef.current
  }, [serverId])

  const markDirty = (immediate = false) => {
    dirtyRef.current = true
    setStatus('dirty')
    if (timerRef.current) window.clearTimeout(timerRef.current)
    timerRef.current = window.setTimeout(() => void flush(), immediate ? 0 : 700)
  }

  const flushRef = useRef(flush)
  flushRef.current = flush
  // 卸载（切换 Bot / 返回列表）时把未保存的改动落盘
  useEffect(() => () => void flushRef.current(), [])

  const back = async () => {
    await flush()
    onBack()
  }

  const remove = async () => {
    const id = idRef.current
    if (!id) {
      dirtyRef.current = false
      onBack()
      return
    }
    if (!window.confirm(`删除备忘录「${title || '未命名备忘录'}」？`)) return
    dirtyRef.current = false
    if (timerRef.current) window.clearTimeout(timerRef.current)
    try {
      await api.deleteMemo(serverId, id)
      onDeleted(id)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    }
  }

  const statusText =
    status === 'saving' ? '保存中…' : status === 'saved' ? '已保存' : status === 'dirty' ? '编辑中' : status === 'error' ? '保存失败' : ''

  return (
    <div
      style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', background: 'var(--inspector)' }}
      onKeyDown={(e) => {
        if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') {
          e.preventDefault()
          void flush()
        } else if (e.key === 'Escape') {
          void back()
        }
      }}
    >
      <div style={headerStyle}>
        <button type="button" className="icon-btn" style={{ width: 28, height: 28 }} title="返回列表 (Esc)" onClick={() => void back()}>
          <ArrowLeft size={15} />
        </button>
        <div className="segmented" style={{ padding: 2 }} title="AI 对这条备忘录的权限">
          <button
            type="button"
            className={access === 'read' ? 'is-on' : ''}
            style={{ padding: '0 8px', height: 24, fontSize: 12, display: 'inline-flex', alignItems: 'center', gap: 4 }}
            title="AI 只能读取，不能修改"
            onClick={() => {
              setAccess('read')
              markDirty(true)
            }}
          >
            <Lock size={11} />
            只读
          </button>
          <button
            type="button"
            className={access === 'readwrite' ? 'is-on' : ''}
            style={{ padding: '0 8px', height: 24, fontSize: 12, display: 'inline-flex', alignItems: 'center', gap: 4 }}
            title="AI 可以读取并修改"
            onClick={() => {
              setAccess('readwrite')
              markDirty(true)
            }}
          >
            <PenLine size={11} />
            读写
          </button>
        </div>
        <span style={{ marginLeft: 'auto', fontSize: 12, color: status === 'error' ? 'var(--danger, #d33)' : 'var(--fg4)' }}>
          {statusText}
        </span>
        <button
          type="button"
          className={`icon-btn ${pinned ? 'is-active' : ''}`}
          style={{ width: 28, height: 28 }}
          title={pinned ? '取消置顶' : '置顶（置顶内容会直接提供给 AI）'}
          onClick={() => {
            setPinned((v) => !v)
            markDirty(true)
          }}
        >
          <Pin size={14} />
        </button>
        <button type="button" className="icon-btn" style={{ width: 28, height: 28 }} title="删除备忘录" onClick={() => void remove()}>
          <Trash2 size={14} />
        </button>
      </div>

      {err ? (
        <div className="banner danger" style={{ margin: '6px 10px 0', fontSize: 12.5 }}>
          {err}
        </div>
      ) : null}

      <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', padding: '8px 14px 10px' }}>
        <input
          className="memo-title-input"
          value={title}
          placeholder="标题（留空则取首行）"
          autoFocus={!memo}
          onChange={(e) => {
            setTitle(e.target.value)
            markDirty()
          }}
        />
        <div style={{ fontSize: 11.5, color: 'var(--fg4)', margin: '2px 0 6px' }}>
          {memo?.updated_at ? `${formatIsoListTime(memo.updated_at)} · ` : ''}
          {content.length} 字 · {access === 'readwrite' ? 'AI 可读写' : 'AI 只读'}
          {memo?.updated_by && memo.updated_by !== 'user' ? ` · 最近由 ${memo.updated_by} 修改` : ''}
        </div>
        <textarea
          className="memo-body-input"
          value={content}
          placeholder="写点什么…所有 Bot 都能在需要时读取这里的内容"
          onChange={(e) => {
            setContent(e.target.value)
            markDirty()
          }}
          onBlur={() => void flush()}
        />
      </div>
    </div>
  )
}

function AccessBadge({ access, onClick }: { access: MemoAccess; onClick: (e: React.MouseEvent) => void }) {
  const rw = access === 'readwrite'
  return (
    <button
      type="button"
      className={`chip is-btn ${rw ? 'is-on' : ''}`}
      style={{ height: 20, fontSize: 11.5, gap: 3, marginLeft: 'auto', flex: 'none' }}
      title={rw ? 'AI 可读写（点击改为只读）' : 'AI 只读（点击改为可读写）'}
      onClick={onClick}
    >
      {rw ? <PenLine size={10} /> : <Lock size={10} />}
      {rw ? '读写' : '只读'}
    </button>
  )
}

function previewOf(m: Memo): string {
  const lines = m.content
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean)
  // 首行通常就是标题，跳过以显示更多信息
  if (lines.length > 1 && lines[0].replace(/^[#\-*\s]+/, '') === m.title) return lines[1]
  return lines[0] ?? ''
}

function sortMemos(list: Memo[]): Memo[] {
  return [...list].sort((a, b) => {
    if (Boolean(a.pinned) !== Boolean(b.pinned)) return a.pinned ? -1 : 1
    return (b.updated_at ?? '').localeCompare(a.updated_at ?? '')
  })
}

const headerStyle: React.CSSProperties = {
  height: 40,
  padding: '0 10px 0 12px',
  borderBottom: '1px solid var(--line)',
  display: 'flex',
  alignItems: 'center',
  gap: 8,
  flex: 'none'
}

const emptyStyle: React.CSSProperties = {
  padding: '22px 12px',
  textAlign: 'center',
  color: 'var(--fg4)',
  fontSize: 13,
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: 8
}

const rowTitleStyle: React.CSSProperties = {
  fontSize: 13.5,
  color: 'var(--fg)',
  fontWeight: 500,
  flex: 1,
  minWidth: 0,
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap'
}
