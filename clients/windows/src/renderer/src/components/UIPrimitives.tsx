import React, { useEffect, useState } from 'react'
import {
  ChevronLeft,
  ChevronRight,
  Code2,
  Loader2,
  Maximize2,
  MessageSquare,
  Minimize2,
  Minus,
  PanelLeft,
  PanelRight,
  Square,
  Terminal,
  X
} from 'lucide-react'
import type { BotProfile, ServerStatus, WorkspaceMode } from '@shared/types'
import { agentIconUrl, botAvatarUrl } from '../core/format'

export function WindowControls() {
  const [maximized, setMaximized] = useState(false)

  useEffect(() => {
    void window.frog.windowControls.isMaximized().then(setMaximized)
    return window.frog.windowControls.onMaximizeChange(setMaximized)
  }, [])

  return (
    <div className="win-controls">
      <button
        type="button"
        className="win-ctrl-btn"
        aria-label="最小化"
        title="最小化"
        onClick={() => void window.frog.windowControls.minimize()}
      >
        <Minus size={16} />
      </button>
      <button
        type="button"
        className="win-ctrl-btn"
        aria-label={maximized ? '还原' : '最大化'}
        title={maximized ? '还原' : '最大化'}
        onClick={() => void window.frog.windowControls.maximizeToggle().then(setMaximized)}
      >
        {maximized ? <Minimize2 size={14} /> : <Square size={13} />}
      </button>
      <button
        type="button"
        className="win-ctrl-btn is-close"
        aria-label="关闭"
        title="关闭"
        onClick={() => void window.frog.windowControls.close()}
      >
        <X size={16} />
      </button>
    </div>
  )
}

export function TitlebarNavControls({
  leftOpen,
  canGoBack,
  canGoForward,
  onToggleLeft,
  onBack,
  onForward
}: {
  leftOpen: boolean
  canGoBack: boolean
  canGoForward: boolean
  onToggleLeft: () => void
  onBack: () => void
  onForward: () => void
}) {
  return (
    <div style={{ display: 'inline-flex', alignItems: 'center', gap: 3 }}>
      <button
        type="button"
        className={`icon-btn ${leftOpen ? 'is-active' : ''}`}
        title="切换左侧栏 (Ctrl+Alt+S)"
        onClick={onToggleLeft}
      >
        <PanelLeft size={17} />
      </button>
      <button type="button" className="icon-btn" title="后退 (Ctrl+[)" disabled={!canGoBack} onClick={onBack}>
        <ChevronLeft size={17} />
      </button>
      <button type="button" className="icon-btn" title="前进 (Ctrl+])" disabled={!canGoForward} onClick={onForward}>
        <ChevronRight size={17} />
      </button>
    </div>
  )
}

export function WorkspaceModeSwitcher({
  mode,
  onChange
}: {
  mode: WorkspaceMode
  onChange: (m: WorkspaceMode) => void
}) {
  return (
    <div className="mode-switch" role="tablist" aria-label="工作模式">
      <button
        type="button"
        role="tab"
        aria-selected={mode === 'bot'}
        className={mode === 'bot' ? 'is-on' : ''}
        title="Bot 对话模式 (Ctrl+1)"
        onClick={() => onChange('bot')}
      >
        <MessageSquare size={16} />
      </button>
      <button
        type="button"
        role="tab"
        aria-selected={mode === 'coding'}
        className={mode === 'coding' ? 'is-on' : ''}
        title="Coding 工作台 (Ctrl+2)"
        onClick={() => onChange('coding')}
      >
        <Code2 size={16} />
      </button>
    </div>
  )
}

export function RightSidebarToggleButton({ open, onToggle }: { open: boolean; onToggle: () => void }) {
  return (
    <button
      type="button"
      className={`icon-btn ${open ? 'is-active' : ''}`}
      title="切换右侧栏 (Ctrl+Alt+I)"
      onClick={onToggle}
    >
      <PanelRight size={17} />
    </button>
  )
}

export function BotAvatar({
  profile,
  size = 32,
  dimmed = false
}: {
  profile?: Pick<BotProfile, 'id' | 'name' | 'avatarSlot'> | null
  size?: number
  dimmed?: boolean
}) {
  const [failed, setFailed] = useState(false)
  const url = botAvatarUrl(profile)
  const letter = (profile?.name?.trim()?.[0] || 'F').toUpperCase()

  return (
    <span
      className="bot-avatar"
      style={{
        width: size,
        height: size,
        opacity: dimmed ? 0.48 : 1,
        fontSize: Math.max(11, Math.round(size * 0.42))
      }}
    >
      {!failed ? (
        <img src={url} alt={profile?.name ?? 'Bot'} onError={() => setFailed(true)} draggable={false} />
      ) : (
        <span className="bot-avatar-fallback">{letter}</span>
      )}
    </span>
  )
}

export function AgentIcon({ id, size = 16 }: { id?: string | null; size?: number }) {
  const [failed, setFailed] = useState(false)
  const url = agentIconUrl(id)
  return (
    <span className="agent-icon" style={{ width: size, height: size }}>
      {url && !failed ? (
        <img src={url} alt={id ?? 'Agent'} onError={() => setFailed(true)} draggable={false} />
      ) : (
        <Terminal size={Math.max(10, Math.round(size * 0.65))} style={{ color: 'var(--fg3)' }} />
      )}
    </span>
  )
}

export function MonochromeSwitch({
  checked,
  disabled,
  onChange,
  title
}: {
  checked: boolean
  disabled?: boolean
  onChange: (next: boolean) => void
  title?: string
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      title={title}
      disabled={disabled}
      className={`mono-switch ${checked ? 'is-on' : ''}`}
      onClick={(e) => {
        e.stopPropagation()
        onChange(!checked)
      }}
    >
      <span className="mono-switch-thumb" />
    </button>
  )
}

export function Spinner({ size = 14 }: { size?: number }) {
  return <Loader2 size={size} className="spin" style={{ flex: 'none' }} />
}

export function TypingDots() {
  return (
    <span className="typing-dots" aria-label="输入中">
      <i />
      <i />
      <i />
    </span>
  )
}

export function StatusDot({ status }: { status: ServerStatus }) {
  return <span className={`status-dot ${status.kind}`} />
}

export function QuotaRing({ pct, size = 14 }: { pct: number; size?: number }) {
  const clamped = Math.max(0, Math.min(100, pct))
  const r = (size - 2.6) / 2
  const c = 2 * Math.PI * r
  const offset = c * (1 - clamped / 100)
  const stroke = clamped > 30 ? 'var(--ok)' : clamped >= 15 ? 'var(--warn-dot)' : 'var(--danger)'

  return (
    <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} style={{ transform: 'rotate(-90deg)', flex: 'none' }}>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="var(--s3)" strokeWidth="2.2" />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        stroke={stroke}
        strokeWidth="2.2"
        strokeDasharray={c}
        strokeDashoffset={offset}
        strokeLinecap="round"
      />
    </svg>
  )
}

export function ExpandIcon({ size = 14 }: { size?: number }) {
  return <Maximize2 size={size} />
}
