import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  ArrowUp,
  Brain,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Copy,
  Download,
  Eye,
  EyeOff,
  FileText,
  KeyRound,
  ListTodo,
  Paperclip,
  Play,
  Shield,
  ShieldAlert,
  ShieldCheck,
  ShieldX,
  Smile,
  Square,
  StopCircle,
  Trash2,
  X
} from 'lucide-react'
import {
  botBasePath,
  type Approval,
  type Attachment,
  type BotProfile,
  type BotRef,
  type Card,
  type ChatMsg,
  type Schedule,
  type SecretRequest
} from '@shared/types'
import { api } from '../core/api'
import { useApp, useBotSession, type ServerRuntime } from '../core/appStore'
import {
  formatApprovalQuestion,
  formatChatDividerTime,
  formatFileSize,
  formatScheduleRule,
  formatScheduleStatusZh,
  isImageAttachment,
  renderCommandSecrets
} from '../core/format'
import { BotAgentControlPopover, BotAgentSummaryTrigger } from './BotAgentPopover'
import { AssistantBubbles } from './MarkdownView'
import { TaskCard, TaskDock, TaskTrayPopover } from './TaskViews'
import {
  BotAvatar,
  MonochromeSwitch,
  RightSidebarToggleButton,
  Spinner,
  TitlebarNavControls,
  TypingDots,
  WindowControls,
  WorkspaceModeSwitcher
} from './UIPrimitives'
import { V2ControlDrawer } from './V2ControlDrawer'

const REACTION_EMOJIS = ['👍', '❤️', '😄', '🎉', '🤔', '👀']

interface PendingUpload {
  id: string
  name: string
  size: number
  uploading: boolean
  error?: string
  attachment?: Attachment
}

export function BotWorkspace() {
  const {
    servers,
    selection,
    botRoute,
    prefs,
    canGoBack,
    canGoForward,
    workspaceMode,
    setWorkspaceMode,
    setBotRoute,
    goBack,
    goForward,
    updatePrefs,
    setModal
  } = useApp()

  const server = useMemo(
    () => (selection ? servers.find((s) => s.config.id === selection.server) ?? null : null),
    [selection, servers]
  )
  const device = useMemo(
    () => (server && selection ? server.devices.find((d) => d.id === selection.device) ?? null : null),
    [selection, server]
  )
  const bot = useMemo(
    () => (device && selection ? device.bots.find((b) => b.id === selection.bot) ?? null : null),
    [device, selection]
  )
  const snapshot = useBotSession(selection)

  const collapsedChrome = !prefs.leftSidebarVisible ? (
    <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6, paddingRight: 6, borderRight: '1px solid var(--line)' }}>
      <TitlebarNavControls
        leftOpen={false}
        canGoBack={canGoBack}
        canGoForward={canGoForward}
        onToggleLeft={() => updatePrefs({ leftSidebarVisible: true })}
        onBack={goBack}
        onForward={goForward}
      />
      <WorkspaceModeSwitcher mode={workspaceMode} onChange={setWorkspaceMode} />
    </div>
  ) : null

  if (!selection || !server || !bot || !snapshot) {
    return (
      <section className="stage">
        <header className="topbar">
          {collapsedChrome}
          <div className="topbar-spacer" />
          <RightSidebarToggleButton
            open={prefs.rightSidebarVisible}
            onToggle={() => updatePrefs({ rightSidebarVisible: !prefs.rightSidebarVisible })}
          />
          {!prefs.rightSidebarVisible ? <WindowControls /> : null}
        </header>
        <div style={{ flex: 1, display: 'grid', placeItems: 'center', color: 'var(--fg3)', padding: 24 }}>
          <div style={{ textAlign: 'center', maxWidth: 340 }}>
            <div style={{ fontSize: 15, fontWeight: 600, color: 'var(--fg)', marginBottom: 6 }}>
              {server?.status.kind === 'needsLogin'
                ? '需要重新登录服务器'
                : server?.status.kind === 'offline'
                  ? '服务器当前离线'
                  : '选择一个 Bot 开始对话'}
            </div>
            <div style={{ fontSize: 12.5 }}>
              {server?.status.kind === 'needsLogin' ? (
                <button
                  type="button"
                  className="pill-btn primary"
                  style={{ marginTop: 10 }}
                  onClick={() => setModal({ kind: 'login', serverId: server.config.id })}
                >
                  立即登录
                </button>
              ) : (
                '从左侧边栏选择任意 Bot，或点击 + 创建新的 Bot。'
              )}
            </div>
          </div>
        </div>
      </section>
    )
  }

  if (botRoute === 'scheduler') {
    return (
      <FullSchedulerView
        server={server}
        botRef={selection}
        bot={bot}
        scheduleRevision={snapshot.scheduleRevision}
        collapsedChrome={collapsedChrome}
        onBackToChat={() => setBotRoute('chat')}
      />
    )
  }

  return (
    <BotChatStage
      server={server}
      botRef={selection}
      bot={bot}
      deviceName={device?.name ?? '本机'}
      snapshot={snapshot}
      collapsedChrome={collapsedChrome}
    />
  )
}

function BotChatStage({
  server,
  botRef,
  bot,
  deviceName,
  snapshot,
  collapsedChrome
}: {
  server: ServerRuntime
  botRef: BotRef
  bot: BotProfile
  deviceName: string
  snapshot: NonNullable<ReturnType<typeof useBotSession>>
  collapsedChrome: React.ReactNode
}) {
  const { prefs, updatePrefs } = useApp()
  const [draft, setDraft] = useState('')
  const [uploads, setUploads] = useState<PendingUpload[]>([])
  const [sendError, setSendError] = useState<string | null>(null)
  const [draggingFile, setDraggingFile] = useState(false)
  const [agentPopoverOpen, setAgentPopoverOpen] = useState(false)
  const [v2Open, setV2Open] = useState(false)
  const [trayOpen, setTrayOpen] = useState(false)

  const agentBtnRef = useRef<HTMLButtonElement>(null)
  const v2BtnRef = useRef<HTMLButtonElement>(null)
  const trayBtnRef = useRef<HTMLButtonElement>(null)
  const scrollRef = useRef<HTMLDivElement>(null)
  const endRef = useRef<HTMLDivElement>(null)
  const inputRef = useRef<HTMLTextAreaElement>(null)
  const isAtBottomRef = useRef(true)

  // Auto-scroll when near bottom
  useEffect(() => {
    if (isAtBottomRef.current) {
      endRef.current?.scrollIntoView({ behavior: 'auto' })
    }
  }, [snapshot.items.length, snapshot.streaming, snapshot.thinking, botRef.bot, botRef.server])

  // Auto-resize composer textarea
  useEffect(() => {
    const el = inputRef.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = `${Math.min(168, Math.max(24, el.scrollHeight))}px`
  }, [draft])

  const stallMs = useMemo(() => {
    const sec = snapshot.info?.stall_sec ?? 720
    return Math.min((sec * 1000) / 2, 180_000)
  }, [snapshot.info?.stall_sec])

  const insecureHttp =
    !server.config.tunnelURI &&
    !server.config.isLocalHost &&
    server.config.url.toLowerCase().startsWith('http://')

  const subtitle =
    botRef.device !== 'local'
      ? `${deviceName}${insecureHttp ? ' · HTTP 未加密' : ''}`
      : insecureHttp
        ? 'HTTP 未加密'
        : ''

  const v2AttentionCount = server.v2.approvals.length + server.v2.verifications.length

  const uploadLocalPaths = async (paths: string[]) => {
    const uploadEndpoint = `${botBasePath(botRef.device, botRef.bot)}/uploads`
    for (const filePath of paths) {
      const id = crypto.randomUUID()
      const name = filePath.split(/[/\\]/).pop() || filePath
      setUploads((prev) => [...prev, { id, name, size: 0, uploading: true }])
      const res = await window.frog.net.uploadFile(botRef.server, uploadEndpoint, filePath)
      setUploads((prev) =>
        prev.map((u) =>
          u.id === id
            ? res.ok && res.attachment
              ? { ...u, uploading: false, attachment: res.attachment, size: res.attachment.size }
              : { ...u, uploading: false, error: res.error || '上传失败' }
            : u
        )
      )
    }
  }

  const uploadBrowserFiles = async (files: File[]) => {
    const uploadEndpoint = `${botBasePath(botRef.device, botRef.bot)}/uploads`
    for (const f of files) {
      const id = crypto.randomUUID()
      setUploads((prev) => [...prev, { id, name: f.name || 'clipboard.png', size: f.size, uploading: true }])
      try {
        const buf = await f.arrayBuffer()
        const bytes = new Uint8Array(buf)
        let bin = ''
        for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i])
        const b64 = btoa(bin)
        const res = await window.frog.net.uploadBuffer(
          botRef.server,
          uploadEndpoint,
          f.name || 'image.png',
          f.type || 'application/octet-stream',
          b64
        )
        setUploads((prev) =>
          prev.map((u) =>
            u.id === id
              ? res.ok && res.attachment
                ? { ...u, uploading: false, attachment: res.attachment, size: res.attachment.size }
                : { ...u, uploading: false, error: res.error || '上传失败' }
              : u
          )
        )
      } catch (err) {
        setUploads((prev) =>
          prev.map((u) => (u.id === id ? { ...u, uploading: false, error: String(err) } : u))
        )
      }
    }
  }

  const pickAttachments = async () => {
    const paths = await window.frog.windowControls.pickFiles({ multiple: true })
    if (paths.length > 0) void uploadLocalPaths(paths)
  }

  const readyAttachments = uploads.filter((u) => u.attachment).map((u) => u.attachment!)
  const uploadingAny = uploads.some((u) => u.uploading)
  const canSend = (draft.trim().length > 0 || readyAttachments.length > 0) && !uploadingAny && snapshot.connected

  const sendMessage = async (overrideText?: string) => {
    const text = (overrideText ?? draft).trim()
    const files = overrideText ? [] : readyAttachments
    if (!text && files.length === 0) return
    setSendError(null)
    if (!overrideText) {
      setDraft('')
      setUploads([])
    }
    try {
      await api.sendMessage(botRef.server, botRef.device, botRef.bot, text, files)
      isAtBottomRef.current = true
      endRef.current?.scrollIntoView({ behavior: 'smooth' })
    } catch (e) {
      setSendError(e instanceof Error ? e.message : String(e))
    }
  }

  const openOrDownloadBotFile = async (att: Attachment) => {
    try {
      const res = await api.downloadBotFile(botRef.server, botRef.device, botRef.bot, att.path, true)
      await window.frog.windowControls.saveFileDialog(att.name || 'file', res.base64)
    } catch (e) {
      setSendError(e instanceof Error ? e.message : String(e))
    }
  }

  const openTaskCount = Object.values(snapshot.tasks).filter(
    (t) => t.status === 'running' || t.status === 'queued' || t.status === 'paused'
  ).length

  return (
    <section
      className="stage"
      onDragOver={(e) => {
        e.preventDefault()
        if (!draggingFile) setDraggingFile(true)
      }}
      onDragLeave={(e) => {
        if (e.currentTarget === e.target) setDraggingFile(false)
      }}
      onDrop={(e) => {
        e.preventDefault()
        setDraggingFile(false)
        const files = Array.from(e.dataTransfer.files)
        if (files.length > 0) void uploadBrowserFiles(files)
      }}
    >
      {draggingFile ? <div className="drop-overlay">松开即可添加附件</div> : null}

      {/* Topbar */}
      <header className="topbar">
        {collapsedChrome}

        <div className="title-capsule">
          <BotAvatar profile={bot} size={26} />
          <div style={{ minWidth: 0, display: 'flex', alignItems: 'baseline', gap: 8 }}>
            <span className="title-capsule-main">{bot.name}</span>
            {subtitle ? <span className="title-capsule-sub">{subtitle}</span> : null}
          </div>
        </div>

        <div className="topbar-spacer" />

        <BotAgentSummaryTrigger
          server={server}
          botId={botRef.bot}
          buttonRef={agentBtnRef}
          onClick={() => setAgentPopoverOpen((v) => !v)}
        />

        {snapshot.busy ? (
          <button
            type="button"
            className="icon-btn"
            title="停止回复 (Esc)"
            onClick={() => void api.stopBot(botRef.server, botRef.device, botRef.bot, true)}
          >
            <StopCircle size={15} style={{ color: 'var(--danger)' }} />
          </button>
        ) : null}

        {snapshot.pendingApprovals > 0 ? (
          <button
            type="button"
            className="chip is-btn is-warn"
            onClick={() => setTrayOpen(true)}
          >
            <span style={{ width: 6, height: 6, borderRadius: 99, background: 'var(--warn-dot)' }} />
            {snapshot.pendingApprovals} 待确认
          </button>
        ) : null}

        <button
          ref={v2BtnRef}
          type="button"
          className="icon-btn"
          style={{ position: 'relative' }}
          title="Frog V2 总控中心"
          onClick={() => setV2Open((v) => !v)}
        >
          <Shield size={17} />
          {v2AttentionCount > 0 ? (
            <span
              style={{
                position: 'absolute',
                top: 2,
                right: 2,
                minWidth: 16,
                height: 16,
                padding: '0 4px',
                borderRadius: 4,
                background: 'var(--warn-dot)',
                color: '#fff',
                fontSize: 10.5,
                fontWeight: 700,
                display: 'grid',
                placeItems: 'center'
              }}
            >
              {v2AttentionCount}
            </span>
          ) : null}
        </button>

        <button
          ref={trayBtnRef}
          type="button"
          className="icon-btn"
          title="后台任务列表"
          onClick={() => setTrayOpen((v) => !v)}
        >
          <ListTodo size={17} />
        </button>

        <RightSidebarToggleButton
          open={prefs.rightSidebarVisible}
          onToggle={() => updatePrefs({ rightSidebarVisible: !prefs.rightSidebarVisible })}
        />

        {!prefs.rightSidebarVisible ? <WindowControls /> : null}
      </header>

      {/* Reconnect Banner */}
      {!snapshot.connected ? (
        <div
          style={{
            background: 'var(--s2)',
            borderBottom: '1px solid var(--line)',
            padding: '7px 16px',
            fontSize: 13.5,
            color: 'var(--fg3)',
            display: 'flex',
            alignItems: 'center',
            gap: 8
          }}
        >
          <Spinner size={14} />
          <span>正在重新连接「{deviceName}」…</span>
        </div>
      ) : null}

      {/* Timeline */}
      <div
        ref={scrollRef}
        className="chat-scroll"
        onScroll={(e) => {
          const el = e.currentTarget
          isAtBottomRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 60
        }}
      >
        <div className="chat-inner">
          {!snapshot.ready ? (
            <div style={{ padding: '120px 0 16px', display: 'flex', justifyContent: 'center' }}>
              <TypingDots />
            </div>
          ) : snapshot.items.length === 0 && !snapshot.busy ? (
            <div className="msg-bot-wrap" style={{ marginTop: 8 }}>
              <BotAvatar profile={bot} size={32} />
              <div className="msg-bot-col">
                <div className="msg-bot-bubble is-last">
                  你好，我是 {bot.name}，有什么可以帮你的吗？
                </div>
              </div>
            </div>
          ) : null}

          {snapshot.items.map((item, idx) => {
            const prevItem = idx > 0 ? snapshot.items[idx - 1] : null
            const curTime =
              item.kind === 'msg'
                ? snapshot.msgs[item.id]?.created ?? 0
                : item.kind === 'task'
                  ? snapshot.tasks[item.id]?.created ?? 0
                  : snapshot.approvals[item.id]?.created ?? 0
            const prevTime = !prevItem
              ? 0
              : prevItem.kind === 'msg'
                ? snapshot.msgs[prevItem.id]?.created ?? 0
                : prevItem.kind === 'task'
                  ? snapshot.tasks[prevItem.id]?.created ?? 0
                  : snapshot.approvals[prevItem.id]?.created ?? 0

            const showDivider = curTime > 0 && (prevTime === 0 || curTime - prevTime >= 5 * 60_000)

            return (
              <React.Fragment key={`${item.kind}:${item.id}`}>
                {showDivider ? <div className="time-divider">{formatChatDividerTime(curTime)}</div> : null}

                {item.kind === 'msg' && snapshot.msgs[item.id] ? (
                  <MessageRow
                    msg={snapshot.msgs[item.id]}
                    bot={bot}
                    botRef={botRef}
                    onDownloadFile={openOrDownloadBotFile}
                  />
                ) : null}

                {item.kind === 'task' && snapshot.tasks[item.id] ? (
                  <div className="msg-indent">
                    <TaskCard
                      task={snapshot.tasks[item.id]}
                      botRef={botRef}
                      stallMs={stallMs}
                      onOpenFile={(p) =>
                        void openOrDownloadBotFile({ path: p, name: p.split(/[/\\]/).pop() || p, size: 0 })
                      }
                    />
                  </div>
                ) : null}

                {item.kind === 'approval' && snapshot.approvals[item.id] ? (
                  <div className="msg-indent">
                    <ApprovalCardView approval={snapshot.approvals[item.id]} botRef={botRef} />
                  </div>
                ) : null}
              </React.Fragment>
            )
          })}

          {/* Live streaming assistant turn */}
          {snapshot.busy || snapshot.streaming || snapshot.thinking || snapshot.toolLabel ? (
            <div className="msg-bot-wrap">
              <BotAvatar profile={bot} size={28} />
              <div className="msg-bot-col">
                {snapshot.thinking ? (
                  <ThinkingBlock
                    text={snapshot.thinking}
                    live={!snapshot.thinkEnd}
                    durationMs={
                      snapshot.thinkStart
                        ? (snapshot.thinkEnd || Date.now()) - snapshot.thinkStart
                        : undefined
                    }
                  />
                ) : null}
                {snapshot.toolLabel ? (
                  <div className="chip" style={{ gap: 6 }}>
                    <Spinner size={11} />
                    {snapshot.toolLabel}
                  </div>
                ) : null}
                {snapshot.streaming ? (
                  <AssistantBubbles text={snapshot.streaming} streaming />
                ) : !snapshot.thinking ? (
                  <div className="msg-bot-bubble is-last">
                    <TypingDots />
                  </div>
                ) : null}
              </div>
            </div>
          ) : null}

          <div ref={endRef} />
        </div>
      </div>

      {/* Bottom Dock & Composer */}
      <div className="composer-dock">
        <TaskDock snapshot={snapshot} onOpenTray={() => setTrayOpen(true)} />

        {sendError ? (
          <div className="banner danger" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
            <span>{sendError}</span>
            <button type="button" className="pill-btn quiet compact" onClick={() => setSendError(null)}>
              知道了
            </button>
          </div>
        ) : null}

        <div className="composer-box">
          {uploads.length > 0 ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, padding: '2px 4px 4px' }}>
              {uploads.map((u) => (
                <div
                  key={u.id}
                  className={`chip ${u.error ? 'is-danger' : ''}`}
                  style={{ height: 24, maxWidth: 220 }}
                  title={u.error || u.name}
                >
                  {u.uploading ? <Spinner size={11} /> : <FileText size={11} />}
                  <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{u.name}</span>
                  {u.size > 0 ? <span style={{ opacity: 0.7 }}>{formatFileSize(u.size)}</span> : null}
                  <button
                    type="button"
                    style={{ border: 0, background: 'transparent', padding: 0, display: 'grid', placeItems: 'center' }}
                    onClick={() => setUploads((prev) => prev.filter((x) => x.id !== u.id))}
                  >
                    <X size={11} />
                  </button>
                </div>
              ))}
            </div>
          ) : null}

          <div className="composer-row">
            <button
              type="button"
              className="icon-btn"
              style={{ width: 34, height: 34 }}
              title="添加附件"
              onClick={() => void pickAttachments()}
            >
              <Paperclip size={17} />
            </button>

            <textarea
              ref={inputRef}
              rows={1}
              className="composer-input"
              value={draft}
              placeholder={snapshot.connected ? `给 ${bot.name} 发消息` : '正在连接…'}
              onChange={(e) => setDraft(e.target.value)}
              onPaste={(e) => {
                const files = Array.from(e.clipboardData.files)
                if (files.length > 0) {
                  e.preventDefault()
                  void uploadBrowserFiles(files)
                }
              }}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && !e.shiftKey && !e.ctrlKey && !e.altKey && !e.nativeEvent.isComposing) {
                  e.preventDefault()
                  if (canSend) void sendMessage()
                }
              }}
            />

            {snapshot.busy && !draft.trim() && uploads.length === 0 ? (
              <button
                type="button"
                className="composer-send-btn"
                title="停止回复 (Esc)"
                onClick={() => void api.stopBot(botRef.server, botRef.device, botRef.bot, true)}
              >
                <Square size={12} fill="currentColor" />
              </button>
            ) : (
              <button
                type="button"
                className="composer-send-btn"
                disabled={!canSend}
                title="发送 (Enter)"
                onClick={() => void sendMessage()}
              >
                <ArrowUp size={17} />
              </button>
            )}
          </div>
        </div>

        <div className="composer-hint">
          <span>Enter 发送 · Shift+Enter 换行 · Esc 停止回复</span>
          {openTaskCount > 0 ? (
            <button
              type="button"
              className="pill-btn quiet compact"
              style={{ color: 'var(--danger)' }}
              onClick={() => {
                if (openTaskCount <= 1 || window.confirm(`确定要停止全部 ${openTaskCount} 个后台任务吗？`)) {
                  void api.stopBot(botRef.server, botRef.device, botRef.bot, false)
                }
              }}
            >
              停止全部任务
            </button>
          ) : null}
        </div>
      </div>

      {/* Popovers */}
      {agentPopoverOpen && agentBtnRef.current ? (
        <BotAgentControlPopover
          anchorRect={agentBtnRef.current.getBoundingClientRect()}
          server={server}
          botRef={botRef}
          bot={bot}
          onClose={() => setAgentPopoverOpen(false)}
        />
      ) : null}

      {v2Open && v2BtnRef.current ? (
        <V2ControlDrawer
          anchorRect={v2BtnRef.current.getBoundingClientRect()}
          server={server}
          botId={botRef.bot}
          onClose={() => setV2Open(false)}
        />
      ) : null}

      {trayOpen && trayBtnRef.current ? (
        <TaskTrayPopover
          anchorRect={trayBtnRef.current.getBoundingClientRect()}
          server={server}
          botRef={botRef}
          snapshot={snapshot}
          onClose={() => setTrayOpen(false)}
        />
      ) : null}
    </section>
  )
}

function ThinkingBlock({ text, live, durationMs }: { text: string; live: boolean; durationMs?: number }) {
  const [open, setOpen] = useState(live)
  const [now, setNow] = useState(Date.now())

  useEffect(() => {
    setOpen(live)
  }, [live])

  useEffect(() => {
    if (!live) return
    const t = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(t)
  }, [live])

  void now
  const sec = durationMs ? Math.max(1, Math.round(durationMs / 1000)) : 0

  return (
    <div className="thinking-box">
      <button type="button" className="thinking-toggle" onClick={() => setOpen((v) => !v)}>
        <Brain size={12} />
        <span>{live ? `思考中${sec ? ` · ${sec} 秒` : ''}` : `已思考${sec ? ` ${sec} 秒` : ''}`}</span>
        {open ? <ChevronDown size={12} /> : <ChevronRight size={12} />}
      </button>
      {open ? <div className="thinking-content">{text}</div> : null}
    </div>
  )
}

function BotImageThumb({
  botRef,
  att,
  onDownload
}: {
  botRef: BotRef
  att: Attachment
  onDownload: (att: Attachment) => void
}) {
  const [src, setSrc] = useState<string | null>(null)

  useEffect(() => {
    let alive = true
    void api
      .downloadBotFile(botRef.server, botRef.device, botRef.bot, att.path, false)
      .then((res) => {
        if (!alive) return
        setSrc(`data:${res.contentType || 'image/png'};base64,${res.base64}`)
      })
      .catch(() => {})
    return () => {
      alive = false
    }
  }, [att.path, botRef.bot, botRef.device, botRef.server])

  return (
    <button
      type="button"
      onClick={() => onDownload(att)}
      title={`点击保存 ${att.name}`}
      style={{
        border: '1px solid var(--line)',
        borderRadius: 6,
        overflow: 'hidden',
        padding: 0,
        background: 'var(--s2)',
        width: 180,
        height: 130,
        display: 'grid',
        placeItems: 'center'
      }}
    >
      {src ? (
        <img src={src} alt={att.name} style={{ width: '100%', height: '100%', objectFit: 'cover' }} />
      ) : (
        <Spinner size={16} />
      )}
    </button>
  )
}

function MessageRow({
  msg,
  bot,
  botRef,
  onDownloadFile
}: {
  msg: ChatMsg
  bot: BotProfile
  botRef: BotRef
  onDownloadFile: (att: Attachment) => void
}) {
  const [copied, setCopied] = useState(false)
  const [emojiOpen, setEmojiOpen] = useState(false)

  const copyText = () => {
    void navigator.clipboard.writeText(msg.text)
    setCopied(true)
    setTimeout(() => setCopied(false), 1500)
  }

  const toggleReact = (emoji: string) => {
    setEmojiOpen(false)
    void api.reactMessage(botRef.server, botRef.device, botRef.bot, msg.id, emoji)
  }

  const images = msg.files.filter(isImageAttachment)
  const docs = msg.files.filter((f) => !isImageAttachment(f))

  if (msg.role === 'user') {
    return (
      <div className="msg-group msg-user-wrap">
        {images.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, justifyContent: 'flex-end' }}>
            {images.map((img) => (
              <BotImageThumb key={img.path} botRef={botRef} att={img} onDownload={onDownloadFile} />
            ))}
          </div>
        ) : null}
        {docs.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, justifyContent: 'flex-end' }}>
            {docs.map((f) => (
              <button key={f.path} type="button" className="chip is-btn" onClick={() => onDownloadFile(f)}>
                <FileText size={11} />
                {f.name}
                <Download size={10} />
              </button>
            ))}
          </div>
        ) : null}
        {msg.text ? <div className="msg-user-bubble">{msg.text}</div> : null}
        <div className="msg-actions">
          <button type="button" className="icon-btn" style={{ width: 22, height: 22 }} onClick={copyText} title="复制">
            {copied ? <Check size={12} /> : <Copy size={12} />}
          </button>
        </div>
      </div>
    )
  }

  return (
    <div className="msg-group" style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
      <div className="msg-bot-wrap">
        <BotAvatar profile={bot} size={32} />
        <div className="msg-bot-col">
          {msg.thinking ? (
            <ThinkingBlock text={msg.thinking} live={false} durationMs={msg.thinkingMs} />
          ) : null}
          {msg.text ? <AssistantBubbles text={msg.text} /> : null}
        </div>
      </div>

      {/* Extras indented 37px */}
      <div className="msg-indent" style={{ display: 'flex', flexDirection: 'column', gap: 7, alignItems: 'flex-start' }}>
        {images.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
            {images.map((img) => (
              <BotImageThumb key={img.path} botRef={botRef} att={img} onDownload={onDownloadFile} />
            ))}
          </div>
        ) : null}

        {docs.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
            {docs.map((f) => (
              <button key={f.path} type="button" className="chip is-btn" onClick={() => onDownloadFile(f)}>
                <FileText size={11} />
                {f.name}
                {f.size > 0 ? <span style={{ opacity: 0.7 }}>{formatFileSize(f.size)}</span> : null}
                <Download size={10} />
              </button>
            ))}
          </div>
        ) : null}

        {msg.tools.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
            {msg.tools.map((t, i) => (
              <span key={`${t}-${i}`} className="chip">
                <Eye size={10} />
                {t}
              </span>
            ))}
          </div>
        ) : null}

        {msg.card ? <OptionCardView card={msg.card} botRef={botRef} /> : null}
        {msg.secret ? <SecretCardView secret={msg.secret} botRef={botRef} /> : null}

        {msg.reactions.length > 0 ? (
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
            {msg.reactions.map((r, i) => (
              <button
                key={`${r.by}-${r.emoji}-${i}`}
                type="button"
                className={`chip is-btn ${r.by === 'user' ? 'is-on' : ''}`}
                onClick={() => r.by === 'user' && toggleReact(r.emoji)}
              >
                {r.by === 'bot' ? <BotAvatar profile={bot} size={13} /> : null}
                <span>{r.emoji}</span>
              </button>
            ))}
          </div>
        ) : null}

        <div className="msg-actions" style={{ position: 'relative' }}>
          <button type="button" className="icon-btn" style={{ width: 22, height: 22 }} onClick={copyText} title="复制">
            {copied ? <Check size={12} /> : <Copy size={12} />}
          </button>
          <button
            type="button"
            className="icon-btn"
            style={{ width: 22, height: 22 }}
            onClick={() => setEmojiOpen((v) => !v)}
            title="表情回应"
          >
            <Smile size={12} />
          </button>
          {emojiOpen ? (
            <div
              className="popover-panel"
              style={{
                position: 'absolute',
                left: 0,
                bottom: 26,
                padding: '4px 6px',
                display: 'flex',
                gap: 4
              }}
            >
              {REACTION_EMOJIS.map((em) => (
                <button
                  key={em}
                  type="button"
                  className="icon-btn"
                  style={{ width: 26, height: 26, fontSize: 15 }}
                  onClick={() => toggleReact(em)}
                >
                  {em}
                </button>
              ))}
            </div>
          ) : null}
        </div>
      </div>
    </div>
  )
}

function OptionCardView({ card, botRef }: { card: Card; botRef: BotRef }) {
  const [busy, setBusy] = useState(false)
  return (
    <div className="card-box" style={{ maxWidth: 520, width: '100%' }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, marginBottom: 8 }}>
        <strong style={{ fontSize: 13 }}>{card.question}</strong>
        {card.status === 'pending' ? (
          <button
            type="button"
            className="icon-btn"
            style={{ width: 22, height: 22 }}
            disabled={busy}
            onClick={async () => {
              setBusy(true)
              await api.dismissCard(botRef.server, botRef.device, botRef.bot, card.id).catch(() => {})
              setBusy(false)
            }}
          >
            <X size={13} />
          </button>
        ) : null}
      </div>
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
        {card.options.map((opt) => {
          const chosen = card.status === 'answered' && card.answer === opt
          return (
            <button
              key={opt}
              type="button"
              disabled={busy || card.status !== 'pending'}
              className={`pill-btn ${chosen ? 'primary' : 'secondary'}`}
              onClick={async () => {
                setBusy(true)
                await api.answerCard(botRef.server, botRef.device, botRef.bot, card.id, opt).catch(() => {})
                setBusy(false)
              }}
            >
              {opt}
            </button>
          )
        })}
      </div>
      {card.status === 'dismissed' ? (
        <div style={{ marginTop: 6, fontSize: 11.5, color: 'var(--fg4)' }}>已跳过</div>
      ) : null}
    </div>
  )
}

function SecretCardView({ secret, botRef }: { secret: SecretRequest; botRef: BotRef }) {
  const [val, setVal] = useState('')
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)

  if (secret.status === 'saved') {
    return (
      <div className="chip is-ok">
        <KeyRound size={11} /> 已安全加密保存密钥 {secret.name}
      </div>
    )
  }
  if (secret.status === 'cancelled') {
    return (
      <div className="chip">
        <KeyRound size={11} /> 已取消填写密钥 {secret.name}
      </div>
    )
  }

  return (
    <div className="card-box" style={{ maxWidth: 460, width: '100%', display: 'flex', flexDirection: 'column', gap: 8 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 7 }}>
        <KeyRound size={14} />
        <span className="chip mono">{secret.name}</span>
        {secret.exists ? <span className="chip">覆盖已有</span> : null}
      </div>
      {secret.description ? <div style={{ fontSize: 12, color: 'var(--fg2)' }}>{secret.description}</div> : null}
      <div style={{ display: 'flex', gap: 6 }}>
        <input
          className="text-input mono"
          type={show ? 'text' : 'password'}
          value={val}
          onChange={(e) => setVal(e.target.value)}
          placeholder="输入密钥值（加密写入 Blind Vault，不进聊天记录）"
        />
        <button type="button" className="icon-btn" onClick={() => setShow((v) => !v)}>
          {show ? <EyeOff size={14} /> : <Eye size={14} />}
        </button>
      </div>
      <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 6 }}>
        <button
          type="button"
          className="pill-btn quiet compact"
          disabled={busy}
          onClick={async () => {
            setBusy(true)
            await api.cancelSecret(botRef.server, botRef.device, botRef.bot, secret.id).catch(() => {})
            setBusy(false)
          }}
        >
          取消
        </button>
        <button
          type="button"
          className="pill-btn primary compact"
          disabled={busy || !val.trim()}
          onClick={async () => {
            setBusy(true)
            await api.saveSecret(botRef.server, botRef.device, botRef.bot, secret.id, val).catch(() => {})
            setVal('')
            setBusy(false)
          }}
        >
          加密保存
        </button>
      </div>
    </div>
  )
}

function ApprovalCardView({ approval, botRef }: { approval: Approval; botRef: BotRef }) {
  const [busy, setBusy] = useState(false)
  const [rootPwd, setRootPwd] = useState('')
  const [grant10Min, setGrant10Min] = useState(true)
  const [err, setErr] = useState<string | null>(null)

  const isRoot = approval.toolName === 'run_as_root'
  const fromChat = approval.taskID.startsWith('chat_')

  const detailText = useMemo(() => {
    const a = (approval.args && typeof approval.args === 'object' ? approval.args : {}) as Record<string, unknown>
    if (typeof a.command === 'string') return `${isRoot ? '#' : '$'} ${renderCommandSecrets(a.command)}`
    if (typeof a.cmd === 'string') return `${isRoot ? '#' : '$'} ${renderCommandSecrets(a.cmd)}`
    if (approval.toolName === 'edit_file') {
      const p = String(a.path ?? '')
      const oldStr = String(a.old_string ?? a.old ?? '')
      const newStr = String(a.new_string ?? a.new ?? '')
      return `${p}\n- ${oldStr.split('\n').join('\n- ')}\n+ ${newStr.split('\n').join('\n+ ')}`
    }
    if (approval.toolName === 'write_file') {
      return `${String(a.path ?? '')}\n${String(a.content ?? '').slice(0, 600)}`
    }
    try {
      return JSON.stringify(approval.args, null, 2)
    } catch {
      return String(approval.args ?? '')
    }
  }, [approval.args, approval.toolName, isRoot])

  if (approval.status !== 'pending') {
    const allowed = approval.status === 'allow'
    return (
      <div className="chip" style={{ height: 26, padding: '0 10px' }}>
        {allowed ? (
          <ShieldCheck size={13} style={{ color: 'var(--ok)' }} />
        ) : (
          <ShieldX size={13} style={{ color: 'var(--fg3)' }} />
        )}
        <span>
          {allowed ? '已批准' : approval.status === 'expired' ? '已超时拒绝' : '已拒绝'} · {approval.toolName}
        </span>
      </div>
    )
  }

  const decide = async (decision: string, pwd?: string, grantMin?: number) => {
    setBusy(true)
    setErr(null)
    try {
      await api.decideApproval(botRef.server, botRef.device, botRef.bot, approval.id, decision, pwd, grantMin)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="card-box is-warn" style={{ display: 'flex', flexDirection: 'column', gap: 9 }}>
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <ShieldAlert size={15} style={{ color: 'var(--warn-dot)', flex: 'none' }} />
        <div style={{ flex: 1 }}>
          <div style={{ fontWeight: 600, fontSize: 13 }}>{formatApprovalQuestion(approval.toolName)}</div>
          {approval.reason || approval.risk ? (
            <div style={{ fontSize: 11.5, color: 'var(--fg2)', marginTop: 2 }}>
              {[approval.risk, approval.reason].filter(Boolean).join(' · ')}
            </div>
          ) : null}
        </div>
        <span className="chip mono">{approval.toolName}</span>
      </div>

      <pre
        className="selectable"
        style={{
          margin: 0,
          padding: 10,
          borderRadius: 8,
          background: 'var(--s1)',
          border: '1px solid var(--line)',
          fontSize: 12,
          maxHeight: 200,
          overflow: 'auto',
          whiteSpace: 'pre-wrap'
        }}
      >
        {detailText}
      </pre>

      {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

      {isRoot ? (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          <input
            type="password"
            className="text-input"
            value={rootPwd}
            onChange={(e) => setRootPwd(e.target.value)}
            placeholder="输入特权密码以授权 root 执行"
          />
          <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 12, color: 'var(--fg2)' }}>
            <MonochromeSwitch checked={grant10Min} onChange={setGrant10Min} />
            之后 10 分钟内免输密码（每条 root 命令仍需批准）
          </label>
          <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
            <button type="button" className="pill-btn secondary" disabled={busy} onClick={() => void decide('deny')}>
              拒绝
            </button>
            <button
              type="button"
              className="pill-btn danger"
              disabled={busy || !rootPwd}
              onClick={() => void decide('allow', rootPwd, grant10Min ? 10 : 0)}
            >
              授权并执行
            </button>
          </div>
        </div>
      ) : (
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, flexWrap: 'wrap' }}>
          <span style={{ fontSize: 11, color: 'var(--fg3)' }}>10 分钟未确认将自动拒绝</span>
          <div style={{ display: 'flex', gap: 7 }}>
            <button type="button" className="pill-btn danger" disabled={busy} onClick={() => void decide('deny')}>
              拒绝
            </button>
            {!fromChat ? (
              <button type="button" className="pill-btn secondary" disabled={busy} onClick={() => void decide('allow_task')}>
                本任务内都允许
              </button>
            ) : null}
            <button type="button" className="pill-btn primary" disabled={busy} onClick={() => void decide('allow')}>
              允许一次
            </button>
          </div>
        </div>
      )}
    </div>
  )
}

function FullSchedulerView({
  server,
  botRef,
  bot,
  scheduleRevision,
  collapsedChrome,
  onBackToChat
}: {
  server: ServerRuntime
  botRef: BotRef
  bot: BotProfile
  scheduleRevision: number
  collapsedChrome: React.ReactNode
  onBackToChat: () => void
}) {
  const { prefs, updatePrefs } = useApp()
  const [plans, setPlans] = useState<Schedule[]>([])
  const [loading, setLoading] = useState(true)
  const [feedback, setFeedback] = useState<string | null>(null)

  const load = async () => {
    setLoading(true)
    try {
      const list = await api.getBotSchedules(botRef.server, botRef.device, botRef.bot)
      setPlans(list)
    } catch (e) {
      setFeedback(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [botRef.server, botRef.device, botRef.bot, scheduleRevision])

  const doAction = async (plan: Schedule, action: 'pause' | 'resume' | 'run' | 'delete') => {
    if (action === 'delete' && !window.confirm(`确定删除定时计划「${plan.title}」吗？`)) return
    try {
      await api.scheduleAction(botRef.server, botRef.device, botRef.bot, plan.id, action)
      setFeedback(action === 'run' ? `已触发「${plan.title}」立即执行` : null)
      await load()
    } catch (e) {
      setFeedback(e instanceof Error ? e.message : String(e))
    }
  }

  return (
    <section className="stage">
      <header className="topbar">
        {collapsedChrome}
        <strong style={{ fontSize: 13.5 }}>自动调度器 · {bot.name}</strong>
        <div className="topbar-spacer" />
        <button type="button" className="pill-btn secondary" onClick={onBackToChat}>
          回到聊天
        </button>
        <RightSidebarToggleButton
          open={prefs.rightSidebarVisible}
          onToggle={() => updatePrefs({ rightSidebarVisible: !prefs.rightSidebarVisible })}
        />
        {!prefs.rightSidebarVisible ? <WindowControls /> : null}
      </header>

      <div style={{ flex: 1, overflowY: 'auto', padding: '22px 28px' }}>
        <div style={{ maxWidth: 680, margin: '0 auto', display: 'flex', flexDirection: 'column', gap: 14 }}>
          <div>
            <h2 style={{ margin: '0 0 4px', fontSize: 17 }}>自动调度器</h2>
            <p style={{ margin: 0, fontSize: 13, color: 'var(--fg3)' }}>
              管理「{bot.name}」的自动化定时任务（固定时刻、每日/每周/每月、间隔时段或 Cron 表达式），也可直接在聊天或右侧「定时」标签中创建。
            </p>
          </div>

          {feedback ? (
            <div className="banner info" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
              <span>{feedback}</span>
              <button type="button" className="pill-btn quiet compact" onClick={() => setFeedback(null)}>
                关闭
              </button>
            </div>
          ) : null}

          {loading ? (
            <div style={{ padding: 30, display: 'grid', placeItems: 'center' }}>
              <Spinner size={18} />
            </div>
          ) : plans.length === 0 ? (
            <div className="card-box" style={{ textAlign: 'center', padding: 30, color: 'var(--fg3)' }}>
              暂无定时计划。你可以直接对 {bot.name} 说“每天早上 8:30 帮我汇总未读邮件”。
            </div>
          ) : (
            <div className="form-group">
              {plans.map((p) => (
                <div key={p.id} className="form-row">
                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ fontSize: 14, color: 'var(--fg)' }}>{p.title}</div>
                    <div style={{ fontSize: 12.5, color: 'var(--fg3)', marginTop: 3 }}>
                      {formatScheduleRule(p)}
                      {p.next_run_local ? ` · 下次 ${p.next_run_local.slice(5, 16)}` : ''}
                      {(() => {
                        const st = formatScheduleStatusZh(p.last_status)
                        return st ? ` · 上次${st.text}` : ''
                      })()}
                    </div>
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                    <button
                      type="button"
                      className="icon-btn"
                      title="立即执行一次"
                      onClick={() => void doAction(p, 'run')}
                    >
                      <Play size={13} />
                    </button>
                    <button
                      type="button"
                      className="icon-btn"
                      title="删除"
                      onClick={() => void doAction(p, 'delete')}
                    >
                      <Trash2 size={13} style={{ color: 'var(--danger)' }} />
                    </button>
                    <MonochromeSwitch
                      checked={p.enabled}
                      onChange={(on) => void doAction(p, on ? 'resume' : 'pause')}
                    />
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </section>
  )
}
