import React, { useEffect, useMemo, useRef, useState } from 'react'
import {
  ArrowUp,
  Brain,
  Check,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Clock,
  Copy,
  Download,
  FileText,
  FolderPlus,
  GitBranch,
  KeyRound,
  Paperclip,
  Plus,
  Shield,
  Slash,
  Square,
  SquarePen,
  X,
  XCircle,
  Zap
} from 'lucide-react'
import type { AgyPermission, AgyToolCall, Attachment } from '@shared/types'
import { api } from '../core/api'
import { useApp, useCodingSession } from '../core/appStore'
import { agentDisplayName, formatFileSize, formatIsoListTime } from '../core/format'
import { MarkdownView } from './MarkdownView'
import {
  AgentIcon,
  RightSidebarToggleButton,
  Spinner,
  TitlebarNavControls,
  WindowControls,
  WorkspaceModeSwitcher
} from './UIPrimitives'

interface PendingCodingUpload {
  id: string
  name: string
  size: number
  previewUrl?: string
  uploading: boolean
  error?: string
  attachment?: Attachment
}

function isImageFileName(name: string): boolean {
  return /\.(png|jpe?g|gif|webp|bmp|heic)$/i.test(name)
}

function cleanUploadedDisplayName(relPath: string): string {
  const base = relPath.split('/').pop() || relPath
  return base.replace(/^att_[a-zA-Z0-9]+_/, '')
}

function splitCodingPromptAttachments(raw: string): { paths: string[]; body: string } {
  const trimmed = raw.trim()
  if (!trimmed.startsWith('@')) return { paths: [], body: raw }
  const lines = trimmed.split('\n')
  const firstTokens = lines[0].trim().split(/\s+/).filter(Boolean)
  const allUploaded = firstTokens.length > 0 && firstTokens.every((t) => t.startsWith('@.frog-uploads/'))
  if (!allUploaded) return { paths: [], body: raw }
  return {
    paths: firstTokens.map((t) => t.slice(1)),
    body: lines.slice(1).join('\n').trim()
  }
}

function normFsPath(p?: string): string {
  return (p || '').replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase()
}

export function CodingWorkspace() {
  const {
    servers,
    activeServer,
    codingSelection,
    prefs,
    canGoBack,
    canGoForward,
    workspaceMode,
    setWorkspaceMode,
    goBack,
    goForward,
    updatePrefs,
    setModal,
    selectCoding,
    refreshCodingStore
  } = useApp()

  const server = useMemo(
    () =>
      codingSelection
        ? servers.find((s) => s.config.id === codingSelection.server) ?? activeServer
        : activeServer,
    [activeServer, codingSelection, servers]
  )

  const chat = useCodingSession(codingSelection)
  const [draft, setDraft] = useState('')
  const [uploads, setUploads] = useState<PendingCodingUpload[]>([])
  const [draggingFile, setDraggingFile] = useState(false)
  const [slashOpen, setSlashOpen] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [copiedId, setCopiedId] = useState<string | null>(null)

  const endRef = useRef<HTMLDivElement>(null)
  const inputRef = useRef<HTMLTextAreaElement>(null)
  const isAtBottomRef = useRef(true)

  // Clear pending uploads when switching session
  useEffect(() => {
    setUploads((prev) => {
      for (const u of prev) {
        if (u.previewUrl) URL.revokeObjectURL(u.previewUrl)
      }
      return []
    })
    setErr(null)
    isAtBottomRef.current = true
  }, [codingSelection?.sessionID])

  useEffect(() => {
    if (isAtBottomRef.current) {
      endRef.current?.scrollIntoView({ behavior: 'auto' })
    }
  }, [chat?.messages.length, chat?.streaming, chat?.liveTools.length, codingSelection?.sessionID])

  useEffect(() => {
    const el = inputRef.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = `${Math.min(168, Math.max(28, el.scrollHeight))}px`
  }, [draft])

  // Resolve real registered project ID for /api/agy/projects/{id}/uploads (even for discovered cwd: sessions)
  const uploadProjectId = useMemo(() => {
    if (!codingSelection || !server) return null
    if (codingSelection.projectID && !codingSelection.projectID.startsWith('cwd:')) {
      return codingSelection.projectID
    }
    const targetCwd = normFsPath(chat?.cwd || chat?.gitRepoRoot)
    if (!targetCwd) return null
    const hit = server.projects.find((p) => {
      const pp = normFsPath(p.path)
      return pp && (pp === targetCwd || targetCwd.startsWith(pp + '/'))
    })
    return hit?.id ?? null
  }, [chat?.cwd, chat?.gitRepoRoot, codingSelection, server])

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

  const createNewSession = async (inheritFromCurrent = false) => {
    if (!server || server.status.kind !== 'online') return
    const projId =
      (inheritFromCurrent ? codingSelection?.projectID : undefined) ??
      server.projects[0]?.id
    if (!projId) {
      setModal({ kind: 'newProject', serverId: server.config.id })
      return
    }
    try {
      const res = await api.createAgySession(
        server.config.id,
        projId,
        inheritFromCurrent ? chat?.agent || server.agyStatus?.default_agent : server.agyStatus?.default_agent,
        inheritFromCurrent ? chat?.mode || server.agyStatus?.default_mode : server.agyStatus?.default_mode,
        inheritFromCurrent ? chat?.model || server.agyStatus?.default_model : server.agyStatus?.default_model
      )
      await refreshCodingStore(server.config.id)
      if (res.session) {
        selectCoding({
          server: server.config.id,
          projectID: res.session.project_id || projId,
          sessionID: res.session.id,
          title: res.session.title || '新对话'
        })
      }
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    }
  }

  // Empty State
  if (!codingSelection || !chat || !server) {
    const defaultAgent = server?.agyStatus?.default_agent || 'agy'
    const firstProj = server?.projects[0]
    return (
      <section className="stage">
        <header className="topbar">
          {collapsedChrome}
          <span style={{ fontSize: 14, color: 'var(--fg)' }}>Coding 工作台{server ? ` · ${server.config.name}` : ''}</span>
          <div className="topbar-spacer" />
          <RightSidebarToggleButton
            open={prefs.rightSidebarVisible}
            onToggle={() => updatePrefs({ rightSidebarVisible: !prefs.rightSidebarVisible })}
          />
          {!prefs.rightSidebarVisible ? <WindowControls /> : null}
        </header>

        <div
          style={{
            flex: 1,
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: 14,
            padding: 24,
            textAlign: 'center'
          }}
        >
          <div style={{ opacity: 0.55 }}>
            <AgentIcon id={defaultAgent} size={60} />
          </div>
          <div>
            <div style={{ fontSize: 16, color: 'var(--fg)' }}>
              {firstProj ? firstProj.name : agentDisplayName(defaultAgent)}
            </div>
            {firstProj?.path ? (
              <div className="mono" style={{ fontSize: 12.5, color: 'var(--fg3)', marginTop: 4 }}>
                {firstProj.path}
              </div>
            ) : null}
          </div>
          <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap', justifyContent: 'center' }}>
            {firstProj ? (
              <button
                type="button"
                className="pill-btn primary"
                disabled={server?.status.kind !== 'online'}
                onClick={() => void createNewSession(false)}
              >
                <Plus size={15} />
                新建 Coding 会话
              </button>
            ) : (
              <button
                type="button"
                className="pill-btn primary"
                disabled={!server || server.status.kind !== 'online'}
                onClick={() => server && setModal({ kind: 'newProject', serverId: server.config.id })}
              >
                <FolderPlus size={15} />
                新建或关联项目目录…
              </button>
            )}
            {server ? (
              <button
                type="button"
                className="pill-btn secondary"
                onClick={() => setModal({ kind: 'cliAuth', serverId: server.config.id })}
              >
                <KeyRound size={15} />
                官方 CLI 登录…
              </button>
            ) : null}
          </div>
        </div>
      </section>
    )
  }

  const projectName =
    server.projects.find((p) => p.id === codingSelection.projectID)?.name ??
    chat.cwd.split(/[/\\]/).filter(Boolean).pop() ??
    '项目'

  const uploadLocalPaths = async (paths: string[]) => {
    if (!uploadProjectId) {
      setErr('当前会话目录尚未关联为项目，请先在项目列表中关联该项目文件夹后再添加附件。')
      return
    }
    setErr(null)
    for (const filePath of paths) {
      const id = crypto.randomUUID()
      const name = filePath.split(/[/\\]/).pop() || filePath
      setUploads((prev) => [...prev, { id, name, size: 0, uploading: true }])
      const res = await api.uploadAgyFile(codingSelection.server, uploadProjectId, filePath)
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
    if (!uploadProjectId) {
      setErr('当前会话目录尚未关联为项目，请先在项目列表中关联该项目文件夹后再添加附件。')
      return
    }
    setErr(null)
    for (const f of files) {
      const id = crypto.randomUUID()
      const ext = f.type === 'image/png' ? '.png' : f.type === 'image/jpeg' ? '.jpg' : f.type === 'image/webp' ? '.webp' : ''
      const fileName = f.name || `clipboard-${Date.now()}${ext || '.png'}`
      const previewUrl = f.type.startsWith('image/') || isImageFileName(fileName) ? URL.createObjectURL(f) : undefined
      setUploads((prev) => [...prev, { id, name: fileName, size: f.size, previewUrl, uploading: true }])
      try {
        const buf = await f.arrayBuffer()
        const bytes = new Uint8Array(buf)
        let bin = ''
        const chunkSize = 0x8000
        for (let i = 0; i < bytes.length; i += chunkSize) {
          bin += String.fromCharCode(...bytes.subarray(i, i + chunkSize))
        }
        const b64 = btoa(bin)
        const res = await api.uploadAgyBuffer(
          codingSelection.server,
          uploadProjectId,
          fileName,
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
      } catch (e) {
        setUploads((prev) =>
          prev.map((u) => (u.id === id ? { ...u, uploading: false, error: String(e) } : u))
        )
      }
    }
  }

  const pickAttachments = async () => {
    if (!uploadProjectId) {
      setErr('当前会话目录尚未关联为项目，请先在项目列表中关联该项目文件夹后再添加附件。')
      return
    }
    const paths = await window.frog.windowControls.pickFiles({ multiple: true })
    if (paths.length > 0) void uploadLocalPaths(paths)
  }

  const removeUpload = (id: string) => {
    setUploads((prev) => {
      const target = prev.find((u) => u.id === id)
      if (target?.previewUrl) URL.revokeObjectURL(target.previewUrl)
      return prev.filter((u) => u.id !== id)
    })
  }

  const readyAttachments = uploads.filter((u) => u.attachment).map((u) => u.attachment!)
  const uploadingAny = uploads.some((u) => u.uploading)
  const canSend = (draft.trim().length > 0 || readyAttachments.length > 0) && !uploadingAny

  const sendPrompt = async (behavior?: 'follow_up' | 'steer') => {
    const trimmed = draft.trim()
    if (!trimmed && readyAttachments.length === 0) return
    if (uploadingAny) return
    const attPrefix =
      readyAttachments.length > 0
        ? readyAttachments.map((a) => `@${a.path}`).join(' ') + (trimmed ? '\n' : '')
        : ''
    const fullText = `${attPrefix}${trimmed}`.trim()
    if (!fullText) return

    const keepDraft = draft
    const keepUploads = uploads
    setErr(null)
    setDraft('')
    setUploads([])
    setSlashOpen(false)
    isAtBottomRef.current = true
    try {
      await api.sendAgyMessage(
        codingSelection.server,
        codingSelection.sessionID,
        codingSelection.projectID,
        fullText,
        behavior
      )
      for (const u of keepUploads) {
        if (u.previewUrl) URL.revokeObjectURL(u.previewUrl)
      }
      endRef.current?.scrollIntoView({ behavior: 'smooth' })
    } catch (e) {
      setDraft(keepDraft)
      setUploads(keepUploads)
      setErr(e instanceof Error ? e.message : String(e))
    }
  }

  const downloadCodingFile = async (relPath: string) => {
    try {
      const res = await api.readAgyFile(codingSelection.server, {
        projectId: uploadProjectId || codingSelection.projectID,
        path: relPath,
        root: !uploadProjectId ? chat.cwd || undefined : undefined
      })
      await window.frog.windowControls.saveFileDialog(cleanUploadedDisplayName(relPath), res.base64)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    }
  }

  const copyText = (id: string, text: string) => {
    void navigator.clipboard.writeText(text)
    setCopiedId(id)
    setTimeout(() => setCopiedId(null), 1500)
  }

  const modes = chat.modes.length > 0 ? chat.modes : server.agyStatus?.modes ?? []
  const models = chat.models.length > 0 ? chat.models : server.agyStatus?.models ?? []
  const pendingPerms = chat.permissions.filter((p) => p.status === 'pending')
  const agentLabel = agentDisplayName(chat.agent, chat.agentName)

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
      {draggingFile ? <div className="drop-overlay">松开即可添加附件到项目</div> : null}

      {/* Topbar */}
      <header className="topbar">
        {collapsedChrome}

        <div className={`title-capsule ${chat.gitBranch ? 'tall' : ''}`}>
          <AgentIcon id={chat.agent || 'agy'} size={18} />
          <div style={{ minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
            <span className="title-capsule-main">
              {projectName} / {chat.title || '新对话'}
            </span>
            {chat.gitBranch ? (
              <span className="title-capsule-sub mono" style={{ display: 'inline-flex', alignItems: 'center', gap: 3 }}>
                <GitBranch size={11} />
                {chat.gitBranch}
              </span>
            ) : null}
          </div>
        </div>

        <div className="topbar-spacer" />

        {modes.length > 0 ? (
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
            <Shield size={13} style={{ color: 'var(--fg3)' }} />
            <select
              className="select-input"
              style={{ height: 30, padding: '0 9px', fontSize: 13, width: 'auto', maxWidth: 150 }}
              value={chat.mode}
              onChange={(e) =>
                void api
                  .updateAgyConfig(codingSelection.server, codingSelection.sessionID, { mode: e.target.value })
                  .catch((e2) => setErr(String(e2)))
              }
            >
              {modes.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.name}
                </option>
              ))}
            </select>
          </div>
        ) : null}

        {models.length > 0 ? (
          <select
            className="select-input"
            style={{ height: 30, padding: '0 9px', fontSize: 13, width: 'auto', maxWidth: 210 }}
            value={chat.model}
            onChange={(e) =>
              void api
                .updateAgyConfig(codingSelection.server, codingSelection.sessionID, { model: e.target.value })
                .catch((e2) => setErr(String(e2)))
            }
          >
            <option value="">默认模型</option>
            {models.map((m) => (
              <option key={m.id} value={m.id}>
                {m.name}
              </option>
            ))}
          </select>
        ) : null}

        {chat.usedTokens > 0 ? (
          <span className="chip mono" style={{ height: 26, fontSize: 12 }}>
            {Math.round(chat.usedTokens / 1000)}k
            {chat.maxTokens > 0 ? ` / ${Math.round(chat.maxTokens / 1000)}k` : ''}
          </span>
        ) : null}

        <button
          type="button"
          className="icon-btn"
          title="在此项目新建会话"
          onClick={() => void createNewSession(true)}
        >
          <SquarePen size={16} />
        </button>

        <RightSidebarToggleButton
          open={prefs.rightSidebarVisible}
          onToggle={() => updatePrefs({ rightSidebarVisible: !prefs.rightSidebarVisible })}
        />

        {!prefs.rightSidebarVisible ? <WindowControls /> : null}
      </header>

      {/* Coding Timeline: User = Right Chat Bubble, CLI Reply = Clean Unboxed Rendered Markdown */}
      <div
        className="coding-scroll"
        onScroll={(e) => {
          const el = e.currentTarget
          isAtBottomRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 90
        }}
      >
        <div className="coding-inner">
          {chat.messages.length === 0 && !chat.busy && !chat.streaming ? (
            <div style={{ padding: '72px 0', display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 10, opacity: 0.5 }}>
              <AgentIcon id={chat.agent || 'agy'} size={56} />
              <div style={{ fontSize: 15, color: 'var(--fg)' }}>{agentLabel}</div>
              <div className="mono" style={{ fontSize: 12, color: 'var(--fg3)' }}>
                {chat.cwd}
              </div>
            </div>
          ) : null}

          {chat.messages.map((msg) => {
            if (msg.role === 'user') {
              const { paths, body } = splitCodingPromptAttachments(msg.text)
              const timeText = formatIsoListTime(msg.created_at)
              return (
                <div key={msg.id} className="msg-user-wrap msg-group">
                  {paths.length > 0 ? (
                    <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, justifyContent: 'flex-end', maxWidth: 580 }}>
                      {paths.map((p) =>
                        isImageFileName(p) ? (
                          <CodingImageThumb
                            key={p}
                            serverId={codingSelection.server}
                            projectId={uploadProjectId || codingSelection.projectID}
                            root={!uploadProjectId ? chat.cwd || undefined : undefined}
                            relPath={p}
                            onDownload={() => void downloadCodingFile(p)}
                          />
                        ) : (
                          <button
                            key={p}
                            type="button"
                            className="chip is-btn"
                            style={{ height: 30, fontSize: 12.5 }}
                            title={`点击保存 ${cleanUploadedDisplayName(p)}`}
                            onClick={() => void downloadCodingFile(p)}
                          >
                            <FileText size={13} />
                            <span>{cleanUploadedDisplayName(p)}</span>
                            <Download size={12} style={{ color: 'var(--fg4)' }} />
                          </button>
                        )
                      )}
                    </div>
                  ) : null}

                  {body ? <div className="msg-user-bubble">{body}</div> : null}

                  <div style={{ display: 'flex', alignItems: 'center', gap: 8, paddingRight: 4 }}>
                    <div className="msg-actions">
                      <button
                        type="button"
                        className="icon-btn"
                        style={{ width: 24, height: 24 }}
                        title="复制消息"
                        onClick={() => copyText(msg.id, msg.text)}
                      >
                        {copiedId === msg.id ? <Check size={12} /> : <Copy size={12} />}
                      </button>
                    </div>
                    {timeText ? (
                      <span style={{ fontSize: 11.5, color: 'var(--fg4)' }}>{timeText}</span>
                    ) : null}
                  </div>
                </div>
              )
            }

            // Assistant CLI reply: NO bubble, clean Agent header + Thinking + Tool calls + Rich Markdown
            const timeText = formatIsoListTime(msg.created_at)
            return (
              <div key={msg.id} className="coding-reply-turn msg-group">
                <div className="coding-reply-head">
                  <AgentIcon id={chat.agent || 'agy'} size={22} />
                  <span style={{ fontSize: 13.5, color: 'var(--fg2)' }}>{agentLabel}</span>
                  {timeText ? (
                    <span style={{ fontSize: 11.5, color: 'var(--fg4)' }}>{timeText}</span>
                  ) : null}
                </div>

                <div className="coding-reply-body">
                  {msg.thinking ? (
                    <CodingThinking text={msg.thinking} live={false} durationMs={msg.thinking_ms} />
                  ) : null}
                  {msg.tools && msg.tools.length > 0 ? <ToolTimeline tools={msg.tools} /> : null}
                  {msg.text ? <MarkdownView text={msg.text} fontSize={14.5} /> : null}
                  {msg.error ? (
                    <div
                      className="banner danger"
                      style={{ marginBottom: 0, borderLeft: '3px solid var(--danger)', borderRadius: 8 }}
                    >
                      {msg.error}
                    </div>
                  ) : null}
                  {msg.text ? (
                    <div className="msg-actions" style={{ marginTop: 2 }}>
                      <button
                        type="button"
                        className="pill-btn quiet compact"
                        style={{ height: 26, fontSize: 12, padding: '0 8px' }}
                        onClick={() => copyText(msg.id, msg.text)}
                      >
                        {copiedId === msg.id ? <Check size={12} /> : <Copy size={12} />}
                        {copiedId === msg.id ? '已复制' : '复制'}
                      </button>
                    </div>
                  ) : null}
                </div>
              </div>
            )
          })}

          {/* Live streaming CLI turn (NO bubble) */}
          {chat.busy || chat.streaming || chat.thinking || chat.liveTools.length > 0 ? (
            <div className="coding-reply-turn">
              <div className="coding-reply-head">
                <AgentIcon id={chat.agent || 'agy'} size={22} />
                <span style={{ fontSize: 13.5, color: 'var(--fg2)' }}>{agentLabel}</span>
                {chat.busy ? (
                  <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 12.5, color: 'var(--fg3)' }}>
                    <Spinner size={12} /> 正在执行…
                  </span>
                ) : null}
              </div>

              <div className="coding-reply-body">
                {chat.thinking ? (
                  <CodingThinking
                    text={chat.thinking}
                    live={!chat.thinkEnd}
                    durationMs={chat.thinkStart ? (chat.thinkEnd || Date.now()) - chat.thinkStart : undefined}
                  />
                ) : null}
                {chat.liveTools.length > 0 ? <ToolTimeline tools={chat.liveTools} /> : null}
                {chat.streaming ? <MarkdownView text={chat.streaming} streaming fontSize={14.5} /> : null}
              </div>
            </div>
          ) : null}

          {/* Pending inline permission callouts */}
          {pendingPerms.map((perm) => (
            <PermissionCallout
              key={perm.id}
              perm={perm}
              onChoose={(optionId) =>
                void api
                  .respondAgyPermission(codingSelection.server, codingSelection.sessionID, perm.id, optionId)
                  .catch((e) => setErr(String(e)))
              }
            />
          ))}

          <div ref={endRef} />
        </div>
      </div>

      {/* Coding Composer Dock (with Attachments, Drag & Drop, Clipboard Paste, Queue/Steer) */}
      <div className="composer-dock" style={{ maxWidth: 880 }}>
        {err ? (
          <div className="banner danger" style={{ marginBottom: 0, justifyContent: 'space-between' }}>
            <span>{err}</span>
            <button type="button" className="pill-btn quiet compact" onClick={() => setErr(null)}>
              关闭
            </button>
          </div>
        ) : null}

        {/* Queued / Steer Prompts */}
        {chat.queue.length > 0 ? (
          <div style={{ display: 'flex', gap: 6, overflowX: 'auto', paddingBottom: 2 }}>
            {chat.queue.map((q) => (
              <div key={q.id} className="chip" style={{ height: 26, maxWidth: 280 }}>
                {q.behavior === 'steer' ? (
                  <Zap size={12} style={{ color: 'var(--warn-dot)' }} />
                ) : (
                  <Clock size={12} style={{ color: 'var(--fg3)' }} />
                )}
                <span>{q.behavior === 'steer' ? '插话' : '排队'}</span>
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', color: 'var(--fg2)' }}>{q.text}</span>
                <button
                  type="button"
                  style={{ border: 0, background: 'transparent', padding: 0, display: 'grid', placeItems: 'center' }}
                  onClick={() =>
                    void api.cancelAgyQueue(codingSelection.server, codingSelection.sessionID, q.id)
                  }
                >
                  <X size={12} />
                </button>
              </div>
            ))}
          </div>
        ) : null}

        {/* Slash Commands Strip */}
        {slashOpen && chat.commands.length > 0 ? (
          <div style={{ display: 'flex', gap: 6, overflowX: 'auto', paddingBottom: 2 }}>
            {chat.commands.map((c) => (
              <button
                key={c.name}
                type="button"
                className="chip is-btn"
                title={c.description}
                onClick={() => {
                  setDraft(`/${c.name} `)
                  setSlashOpen(false)
                  inputRef.current?.focus()
                }}
              >
                <span className="mono" style={{ color: 'var(--fg)' }}>
                  /{c.name}
                </span>
                {c.description ? <span style={{ color: 'var(--fg3)' }}>{c.description.slice(0, 24)}</span> : null}
              </button>
            ))}
          </div>
        ) : null}

        <div className="composer-box">
          {/* Pending Uploads Preview Strip */}
          {uploads.length > 0 ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 7, padding: '2px 2px 4px' }}>
              {uploads.map((u) => (
                <div
                  key={u.id}
                  className="chip"
                  style={{
                    height: u.previewUrl ? 44 : 30,
                    padding: u.previewUrl ? '4px 9px 4px 5px' : '0 9px',
                    borderRadius: 8,
                    maxWidth: 260
                  }}
                >
                  {u.previewUrl ? (
                    <img
                      src={u.previewUrl}
                      alt={u.name}
                      style={{ width: 34, height: 34, borderRadius: 6, objectFit: 'cover', flex: 'none' }}
                    />
                  ) : u.uploading ? (
                    <Spinner size={12} />
                  ) : (
                    <FileText size={13} style={{ flex: 'none' }} />
                  )}
                  <div style={{ minWidth: 0, display: 'flex', flexDirection: 'column', gap: 1 }}>
                    <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', color: 'var(--fg)', fontSize: 12.5 }}>
                      {u.name}
                    </span>
                    {u.uploading ? (
                      <span style={{ fontSize: 11, color: 'var(--fg4)' }}>上传中…</span>
                    ) : u.error ? (
                      <span style={{ fontSize: 11, color: 'var(--danger)' }}>{u.error}</span>
                    ) : u.size > 0 ? (
                      <span style={{ fontSize: 11, color: 'var(--fg4)' }}>{formatFileSize(u.size)}</span>
                    ) : null}
                  </div>
                  <button
                    type="button"
                    style={{ border: 0, background: 'transparent', padding: 2, display: 'grid', placeItems: 'center', color: 'var(--fg3)' }}
                    onClick={() => removeUpload(u.id)}
                  >
                    <X size={13} />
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
              title={uploadProjectId ? '添加附件（支持图片与任意文件）' : '请先关联项目目录后添加附件'}
              onClick={() => void pickAttachments()}
            >
              <Paperclip size={17} />
            </button>

            {chat.commands.length > 0 ? (
              <button
                type="button"
                className={`icon-btn ${slashOpen ? 'is-active' : ''}`}
                style={{ width: 34, height: 34 }}
                title="斜杠命令"
                onClick={() => setSlashOpen((v) => !v)}
              >
                <Slash size={16} />
              </button>
            ) : null}

            <textarea
              ref={inputRef}
              rows={1}
              className="composer-input"
              value={draft}
              placeholder={
                chat.busy
                  ? '执行中：Enter 排队追问，点闪电立即插话…'
                  : `给 ${agentLabel} 发送指令…`
              }
              onChange={(e) => setDraft(e.target.value)}
              onPaste={(e) => {
                const items = Array.from(e.clipboardData.items)
                const files: File[] = []
                for (const it of items) {
                  if (it.kind === 'file') {
                    const f = it.getAsFile()
                    if (f) files.push(f)
                  }
                }
                if (files.length > 0) {
                  e.preventDefault()
                  void uploadBrowserFiles(files)
                }
              }}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && !e.shiftKey && !e.ctrlKey && !e.altKey && !e.nativeEvent.isComposing) {
                  e.preventDefault()
                  if (canSend) {
                    void sendPrompt(chat.busy ? 'follow_up' : undefined)
                  }
                }
              }}
            />

            {chat.busy && !canSend ? (
              <button
                type="button"
                className="composer-send-btn"
                title="停止执行"
                onClick={() => void api.stopAgySession(codingSelection.server, codingSelection.sessionID)}
              >
                <Square size={13} fill="currentColor" />
              </button>
            ) : chat.busy && canSend ? (
              <div style={{ display: 'inline-flex', gap: 6 }}>
                <button
                  type="button"
                  className="composer-send-btn"
                  style={{ background: 'var(--warn-dot)', color: '#fff' }}
                  title="立即插话 (Steer)"
                  onClick={() => void sendPrompt('steer')}
                >
                  <Zap size={15} />
                </button>
                <button
                  type="button"
                  className="composer-send-btn"
                  title="排队追问 (Follow-up)"
                  onClick={() => void sendPrompt('follow_up')}
                >
                  <Clock size={15} />
                </button>
              </div>
            ) : (
              <button
                type="button"
                className="composer-send-btn"
                disabled={!canSend}
                title="发送"
                onClick={() => void sendPrompt()}
              >
                <ArrowUp size={17} />
              </button>
            )}
          </div>
        </div>

        <div className="composer-hint">
          <span>Enter 发送 · Shift+Enter 换行 · 支持拖拽或粘贴图片/文件</span>
          {uploadingAny ? <span>正在上传附件…</span> : null}
        </div>
      </div>
    </section>
  )
}

function CodingImageThumb({
  serverId,
  projectId,
  root,
  relPath,
  onDownload
}: {
  serverId: string
  projectId: string
  root?: string
  relPath: string
  onDownload: () => void
}) {
  const [src, setSrc] = useState<string | null>(null)
  const [failed, setFailed] = useState(false)
  const name = cleanUploadedDisplayName(relPath)

  useEffect(() => {
    let alive = true
    void api
      .readAgyFile(serverId, { projectId, path: relPath, root })
      .then((res) => {
        if (!alive) return
        const mime = res.contentType || 'image/png'
        setSrc(`data:${mime};base64,${res.base64}`)
      })
      .catch(() => {
        if (alive) setFailed(true)
      })
    return () => {
      alive = false
    }
  }, [projectId, relPath, root, serverId])

  if (failed) {
    return (
      <button type="button" className="chip is-btn" style={{ height: 30 }} onClick={onDownload}>
        <FileText size={13} />
        <span>{name}</span>
      </button>
    )
  }

  return (
    <button
      type="button"
      onClick={onDownload}
      title={`点击保存 ${name}`}
      style={{
        border: '1px solid var(--line)',
        borderRadius: 10,
        overflow: 'hidden',
        padding: 0,
        background: 'var(--s2)',
        width: 170,
        height: 122,
        display: 'grid',
        placeItems: 'center'
      }}
    >
      {src ? (
        <img src={src} alt={name} style={{ width: '100%', height: '100%', objectFit: 'cover' }} />
      ) : (
        <Spinner size={16} />
      )}
    </button>
  )
}

function CodingThinking({ text, live, durationMs }: { text: string; live: boolean; durationMs?: number }) {
  const [open, setOpen] = useState(live)
  useEffect(() => setOpen(live), [live])
  const sec = durationMs ? Math.max(1, Math.round(durationMs / 1000)) : 0
  return (
    <div className="thinking-box" style={{ maxWidth: '100%' }}>
      <button type="button" className="thinking-toggle" onClick={() => setOpen((v) => !v)}>
        <Brain size={13} />
        <span>{live ? `思考中${sec ? ` · ${sec} 秒` : ''}` : `已思考${sec ? ` ${sec} 秒` : ''}`}</span>
        {open ? <ChevronDown size={13} /> : <ChevronRight size={13} />}
      </button>
      {open ? <div className="thinking-content">{text}</div> : null}
    </div>
  )
}

function ToolTimeline({ tools }: { tools: AgyToolCall[] }) {
  const [open, setOpen] = useState<Record<string, boolean>>({})
  return (
    <div className="coding-tool-card">
      {tools.map((t) => {
        const isOpen = Boolean(open[t.id])
        const running = t.status === 'running' || t.status === 'in_progress' || t.status === 'pending'
        const failed = t.status === 'failed' || t.status === 'error'
        return (
          <div key={t.id}>
            <button
              type="button"
              style={{
                border: 0,
                background: 'transparent',
                padding: '3px 0',
                display: 'flex',
                alignItems: 'center',
                gap: 7,
                fontSize: 13,
                color: 'var(--fg2)',
                textAlign: 'left',
                width: '100%'
              }}
              onClick={() => setOpen((m) => ({ ...m, [t.id]: !m[t.id] }))}
            >
              {running ? (
                <Spinner size={12} />
              ) : failed ? (
                <XCircle size={13} style={{ color: 'var(--danger)', flex: 'none' }} />
              ) : (
                <CheckCircle2 size={13} style={{ color: 'var(--ok)', flex: 'none' }} />
              )}
              <span className="mono" style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', flex: 1 }}>
                {t.title || t.name}
              </span>
              {t.detail || t.output ? (isOpen ? <ChevronDown size={13} style={{ color: 'var(--fg4)' }} /> : <ChevronRight size={13} style={{ color: 'var(--fg4)' }} />) : null}
            </button>

            {isOpen && (t.detail || t.output) ? (
              <div
                style={{
                  marginTop: 5,
                  marginBottom: 4,
                  padding: '8px 10px',
                  borderRadius: 7,
                  background: 'var(--code)',
                  border: '1px solid var(--line)',
                  fontSize: 12.5
                }}
              >
                {t.detail ? (
                  <div className="mono selectable" style={{ color: 'var(--fg2)', marginBottom: t.output ? 6 : 0, whiteSpace: 'pre-wrap' }}>
                    {t.detail}
                  </div>
                ) : null}
                {t.output ? (
                  <pre
                    className="selectable"
                    style={{
                      margin: 0,
                      maxHeight: 180,
                      overflow: 'auto',
                      color: 'var(--fg3)',
                      whiteSpace: 'pre-wrap'
                    }}
                  >
                    {t.output}
                  </pre>
                ) : null}
              </div>
            ) : null}
          </div>
        )
      })}
    </div>
  )
}

function PermissionCallout({ perm, onChoose }: { perm: AgyPermission; onChoose: (optionId: string) => void }) {
  return (
    <div
      className="card-box is-warn"
      style={{ borderLeft: '3px solid var(--warn-dot)', borderRadius: 10, display: 'flex', flexDirection: 'column', gap: 8 }}
    >
      <div style={{ fontSize: 14, color: 'var(--fg)' }}>请求操作确认：{perm.title || perm.tool_name}</div>
      {perm.detail ? (
        <pre
          className="selectable"
          style={{
            margin: 0,
            padding: 10,
            borderRadius: 8,
            background: 'var(--code)',
            border: '1px solid var(--line)',
            fontSize: 12.5,
            maxHeight: 180,
            overflow: 'auto',
            whiteSpace: 'pre-wrap'
          }}
        >
          {perm.detail}
        </pre>
      ) : null}
      <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, flexWrap: 'wrap' }}>
        {perm.options.map((opt) => {
          const isReject = (opt.kind || '').toLowerCase().includes('reject') || opt.name.includes('拒绝')
          return (
            <button
              key={opt.optionId}
              type="button"
              className={`pill-btn ${isReject ? 'danger' : 'primary'}`}
              onClick={() => onChoose(opt.optionId)}
            >
              {opt.name}
            </button>
          )
        })}
      </div>
    </div>
  )
}
