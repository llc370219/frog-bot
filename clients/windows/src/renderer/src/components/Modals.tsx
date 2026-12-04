import React, { useEffect, useMemo, useState } from 'react'
import {
  ArrowUp,
  ChevronRight,
  Eye,
  EyeOff,
  Folder,
  FolderOpen,
  FolderPlus,
  GitBranch,
  Radar,
  RefreshCw,
  Search,
  Trash2,
  X
} from 'lucide-react'
import type {
  AgyDirBrowseResult,
  APISettings,
  BotRef,
  RoutesPayload,
  ServerConfig
} from '@shared/types'
import { api, ApiError } from '../core/api'
import { useApp } from '../core/appStore'
import { Spinner } from './UIPrimitives'

/* ==================== SERVER MODAL (ADD / LOGIN / EDIT) ==================== */

export function ServerModal({
  mode,
  serverId,
  onClose
}: {
  mode: 'add' | 'login' | 'edit'
  serverId?: string
  onClose: () => void
}) {
  const { servers, addServer, updateServer, loginServer, scanLocalNow } = useApp()
  const existing = serverId ? servers.find((s) => s.config.id === serverId) ?? null : null

  const [name, setName] = useState(existing?.config.name ?? '')
  const [address, setAddress] = useState(existing?.config.tunnelURI || existing?.config.url || '')
  const [username, setUsername] = useState(existing?.config.username || 'admin')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [e2eeInfo, setE2eeInfo] = useState<{ valid: boolean; name?: string; error?: string } | null>(null)

  const isE2EE = address.trim().toLowerCase().includes('froge2ee://')
  const plainHttpWarning =
    !isE2EE &&
    address.trim().toLowerCase().startsWith('http://') &&
    !/^http:\/\/(127\.|localhost|\[::1\]|frog\.internal)/i.test(address.trim())

  useEffect(() => {
    if (!isE2EE) {
      setE2eeInfo(null)
      return
    }
    let alive = true
    void window.frog.state.parseE2EEUri(address.trim()).then((res) => {
      if (!alive) return
      setE2eeInfo(res)
      if (res.valid && res.name && !name.trim()) {
        setName(res.name)
      }
    })
    return () => {
      alive = false
    }
  }, [address, isE2EE])

  const detectLocal = async () => {
    setErr(null)
    const found = await scanLocalNow(true)
    if (!found) {
      setErr('未在本机 8080-8089 端口检测到 Frog Bot 服务')
      return
    }
    setAddress(found.url)
    if (!name.trim()) setName('本机')
    if (found.username) setUsername(found.username)
  }

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    setBusy(true)
    try {
      if (mode === 'login' && existing) {
        await loginServer(existing.config.id, username.trim() || 'admin', password)
        onClose()
        return
      }

      const raw = address.trim()
      if (!raw) throw new Error('请输入服务器地址或 E2EE 连接码')

      if (isE2EE) {
        const parsed = await window.frog.state.parseE2EEUri(raw)
        if (!parsed.valid) throw new Error(parsed.error || 'E2EE 连接码无效')
        const cfg: ServerConfig = {
          id: existing?.config.id ?? crypto.randomUUID(),
          name: name.trim() || parsed.name || 'E2EE 主机',
          url: 'http://frog.internal',
          username: 'e2ee',
          tunnelURI: raw,
          isLocalHost: false
        }
        if (mode === 'edit') await updateServer(cfg)
        else await addServer(cfg)
        onClose()
        return
      }

      const norm = await window.frog.state.normalizeUrl(raw)
      const cfg: ServerConfig = {
        id: existing?.config.id ?? crypto.randomUUID(),
        name: name.trim() || norm.suggestedName,
        url: norm.url,
        username: username.trim() || 'admin',
        tunnelURI: null,
        isLocalHost: norm.isLocalHost
      }
      if (mode === 'edit') {
        await updateServer(cfg)
      } else {
        await addServer(cfg, password || undefined)
      }
      onClose()
    } catch (e2) {
      setErr(e2 instanceof Error ? e2.message : String(e2))
    } finally {
      setBusy(false)
    }
  }

  const title = mode === 'add' ? '添加主机 / 连接码' : mode === 'login' ? `登录「${existing?.config.name ?? ''}」` : '编辑主机'

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <form className="modal-card" style={{ width: 460 }} onClick={(e) => e.stopPropagation()} onSubmit={(e) => void submit(e)}>
        <div className="modal-head">
          <h2>{title}</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          {mode !== 'login' ? (
            <>
              <div>
                <label className="field-label">主机名称（可选）</label>
                <input
                  className="text-input"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  placeholder="例如：家里主机、公司服务器"
                />
              </div>
              <div>
                <label className="field-label">服务器地址或 E2EE 连接码</label>
                <input
                  className="text-input mono"
                  value={address}
                  onChange={(e) => setAddress(e.target.value)}
                  placeholder="http://127.0.0.1:8080 或 froge2ee://..."
                  autoFocus
                />
                {isE2EE && e2eeInfo ? (
                  <div style={{ marginTop: 5, fontSize: 11.5, color: e2eeInfo.valid ? 'var(--ok)' : 'var(--danger)' }}>
                    {e2eeInfo.valid ? '已识别 E2EE 端到端加密连接码，无需输入账号密码。' : e2eeInfo.error}
                  </div>
                ) : null}
                {plainHttpWarning ? (
                  <div className="banner warn" style={{ marginTop: 8, marginBottom: 0 }}>
                    正在使用明文 HTTP 连接非本机地址，建议使用 HTTPS 或 froge2ee:// 端到端加密连接。
                  </div>
                ) : null}
              </div>
            </>
          ) : null}

          {!isE2EE ? (
            <>
              <div>
                <label className="field-label">管理员账号</label>
                <input
                  className="text-input"
                  value={username}
                  onChange={(e) => setUsername(e.target.value)}
                  placeholder="admin"
                />
              </div>
              {mode !== 'edit' ? (
                <div>
                  <label className="field-label">密码{mode === 'add' ? '（本机无登录模式可留空）' : ''}</label>
                  <input
                    type="password"
                    className="text-input"
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    autoFocus={mode === 'login'}
                  />
                </div>
              ) : null}
            </>
          ) : null}
        </div>

        <div className="modal-foot" style={{ justifyContent: 'space-between' }}>
          <div>
            {mode === 'add' ? (
              <button type="button" className="pill-btn secondary" onClick={() => void detectLocal()}>
                <Radar size={13} />
                自动识别本机
              </button>
            ) : null}
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="pill-btn quiet" onClick={onClose}>
              取消
            </button>
            <button type="submit" className="pill-btn primary" disabled={busy}>
              {busy ? <Spinner size={12} /> : null}
              {mode === 'add' ? '连接' : mode === 'login' ? '登录' : '保存'}
            </button>
          </div>
        </div>
      </form>
    </div>
  )
}

/* ==================== BOT EDITOR MODAL ==================== */

export function BotEditorModal({
  mode,
  serverId,
  device,
  botRef,
  onClose
}: {
  mode: 'create' | 'edit'
  serverId: string
  device: string
  botRef?: BotRef
  onClose: () => void
}) {
  const { servers, refreshServer, selectBot } = useApp()
  const server = servers.find((s) => s.config.id === serverId) ?? null
  const existingBot = useMemo(() => {
    if (!server || !botRef) return null
    return server.devices.find((d) => d.id === botRef.device)?.bots.find((b) => b.id === botRef.bot) ?? null
  }, [botRef, server])

  const isRemotePeer = (botRef?.device ?? device) !== 'local'
  const [name, setName] = useState(existingBot?.name ?? '')
  const [instructions, setInstructions] = useState(existingBot?.instructions ?? '')
  const [settings, setSettings] = useState<APISettings | null>(null)
  const [chatRoute, setChatRoute] = useState('|')
  const [agentRoute, setAgentRoute] = useState('|')
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [confirmDelete, setConfirmDelete] = useState(false)
  const [purgeDelete, setPurgeDelete] = useState(false)

  useEffect(() => {
    if (mode === 'edit' && botRef) {
      void api
        .getBotSettings(botRef.server, botRef.device, botRef.bot)
        .then((st) => {
          setSettings(st)
          setChatRoute(`${st.default_provider_id ?? ''}|${st.model ?? ''}`)
          setAgentRoute(`${st.agent_provider_id ?? ''}|${st.agent_model ?? ''}`)
        })
        .catch(() => {})
    }
  }, [botRef, mode])

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!name.trim()) return
    setSaving(true)
    setErr(null)
    try {
      if (mode === 'create') {
        const res = await api.createBot(serverId, device, name.trim(), instructions.trim())
        await refreshServer(serverId)
        if (res.id) {
          selectBot({ server: serverId, device, bot: res.id }, 'chat')
        }
      } else if (botRef) {
        if (!isRemotePeer) {
          await api.updateBot(botRef.server, botRef.bot, name.trim(), instructions.trim())
        }
        if (settings) {
          const [cPid, ...cModel] = chatRoute.split('|')
          const [aPid, ...aModel] = agentRoute.split('|')
          const payload: RoutesPayload = {
            default_provider_id: cPid,
            model: cModel.join('|'),
            agent_provider_id: aPid,
            agent_model: aModel.join('|'),
            chat_engine: settings.chat_engine ?? 'api',
            chat_cli: settings.chat_cli ?? 'agy',
            chat_cli_model: settings.chat_cli_model ?? '',
            chat_cli_effort: settings.chat_cli_effort ?? '',
            chat_cli_fallback_api: Boolean(settings.chat_cli_fallback_api)
          }
          await api.saveBotRoutes(botRef.server, botRef.device, botRef.bot, payload)
        }
        await refreshServer(serverId)
      }
      onClose()
    } catch (e2) {
      setErr(e2 instanceof Error ? e2.message : String(e2))
    } finally {
      setSaving(false)
    }
  }

  const doDelete = async () => {
    if (!botRef) return
    setSaving(true)
    try {
      await api.deleteBot(botRef.server, botRef.bot, purgeDelete)
      await refreshServer(serverId)
      onClose()
    } catch (e2) {
      setErr(e2 instanceof Error ? e2.message : String(e2))
    } finally {
      setSaving(false)
    }
  }

  const enabledProviders = (settings?.providers ?? []).filter((p) => p.enabled)

  if (confirmDelete && existingBot) {
    return (
      <div className="modal-backdrop" onClick={() => setConfirmDelete(false)}>
        <div className="modal-card" style={{ width: 420 }} onClick={(e) => e.stopPropagation()}>
          <div className="modal-head">
            <h2>删除「{existingBot.name}」</h2>
            <button type="button" className="icon-btn" onClick={() => setConfirmDelete(false)}>
              <X size={15} />
            </button>
          </div>
          <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <p style={{ margin: 0, fontSize: 13, color: 'var(--fg2)' }}>
              确定要删除这个 Bot 吗？默认保留磁盘工作区数据，勾选下方选项将彻底清除。
            </p>
            <label style={{ display: 'flex', alignItems: 'flex-start', gap: 8, fontSize: 12.5, color: 'var(--danger)' }}>
              <input
                type="checkbox"
                checked={purgeDelete}
                onChange={(e) => setPurgeDelete(e.target.checked)}
                style={{ marginTop: 2 }}
              />
              <span>彻底删除（连聊天记录、记忆、密钥和工作区文件一起删掉，无法恢复）</span>
            </label>
          </div>
          <div className="modal-foot">
            <button type="button" className="pill-btn quiet" onClick={() => setConfirmDelete(false)}>
              取消
            </button>
            <button type="button" className="pill-btn danger" disabled={saving} onClick={() => void doDelete()}>
              {saving ? <Spinner size={12} /> : null}
              确认删除
            </button>
          </div>
        </div>
      </div>
    )
  }

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <form className="modal-card" style={{ width: 480 }} onClick={(e) => e.stopPropagation()} onSubmit={(e) => void submit(e)}>
        <div className="modal-head">
          <h2>{mode === 'create' ? '新建 Bot' : `编辑 Bot · ${existingBot?.name ?? ''}`}</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          <div>
            <label className="field-label">名称</label>
            <input
              className="text-input"
              value={name}
              disabled={isRemotePeer}
              onChange={(e) => setName(e.target.value)}
              placeholder="例如：代码助理、日常管家"
              autoFocus
            />
          </div>

          <div>
            <label className="field-label">职责 / 系统设定</label>
            <textarea
              className="text-area"
              rows={4}
              value={instructions}
              disabled={isRemotePeer}
              onChange={(e) => setInstructions(e.target.value)}
              placeholder="描述这个 Bot 的专长、语气和边界…"
            />
          </div>

          {mode === 'edit' && settings ? (
            <>
              <div>
                <label className="field-label">聊天模型</label>
                <select className="select-input" value={chatRoute} onChange={(e) => setChatRoute(e.target.value)}>
                  <option value="|">默认模型</option>
                  {enabledProviders.map((p) => (
                    <optgroup key={p.id} label={p.name}>
                      {(p.models ?? [])
                        .filter((m) => !(p.hidden_models ?? []).includes(m))
                        .map((m) => (
                          <option key={`${p.id}|${m}`} value={`${p.id}|${m}`}>
                            {m}
                          </option>
                        ))}
                    </optgroup>
                  ))}
                </select>
              </div>
              <div>
                <label className="field-label">任务模型</label>
                <select className="select-input" value={agentRoute} onChange={(e) => setAgentRoute(e.target.value)}>
                  <option value="|">跟随聊天模型</option>
                  {enabledProviders.map((p) => (
                    <optgroup key={p.id} label={p.name}>
                      {(p.models ?? [])
                        .filter((m) => !(p.hidden_models ?? []).includes(m))
                        .map((m) => (
                          <option key={`${p.id}|${m}`} value={`${p.id}|${m}`}>
                            {m}
                          </option>
                        ))}
                    </optgroup>
                  ))}
                </select>
              </div>
            </>
          ) : null}
        </div>

        <div className="modal-foot" style={{ justifyContent: 'space-between' }}>
          <div>
            {mode === 'edit' && !isRemotePeer && botRef && botRef.bot !== 'main' ? (
              <button type="button" className="pill-btn danger" onClick={() => setConfirmDelete(true)}>
                <Trash2 size={12} /> 删除 Bot…
              </button>
            ) : null}
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="pill-btn quiet" onClick={onClose}>
              取消
            </button>
            <button type="submit" className="pill-btn primary" disabled={saving || !name.trim()}>
              {saving ? <Spinner size={12} /> : null}
              {mode === 'create' ? '创建' : '保存'}
            </button>
          </div>
        </div>
      </form>
    </div>
  )
}

/* ==================== FOLDER PICKER / NEW PROJECT MODAL ==================== */

export function FolderPickerModal({ serverId, onClose }: { serverId: string; onClose: () => void }) {
  const { servers, refreshCodingStore, selectCoding } = useApp()
  const server = servers.find((s) => s.config.id === serverId) ?? null

  const [tab, setTab] = useState<'existing' | 'managed'>('existing')
  const [manualMode, setManualMode] = useState(false)
  const [showHidden, setShowHidden] = useState(false)
  const [browse, setBrowse] = useState<AgyDirBrowseResult | null>(null)
  const [curPath, setCurPath] = useState('')
  const [filter, setFilter] = useState('')
  const [loading, setLoading] = useState(false)
  const [newSubOpen, setNewSubOpen] = useState(false)
  const [newSubName, setNewSubName] = useState('')

  const [manualName, setManualName] = useState('')
  const [manualPath, setManualPath] = useState('')
  const [managedName, setManagedName] = useState('')
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const loadDir = async (path = curPath, hidden = showHidden) => {
    setLoading(true)
    setErr(null)
    try {
      const res = await api.browseAgyDirs(serverId, path, hidden, true)
      setBrowse(res)
      setCurPath(res.path)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) {
        setManualMode(true)
      } else {
        setErr(e instanceof Error ? e.message : String(e))
      }
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    if (tab === 'existing' && !manualMode) {
      void loadDir(curPath, showHidden)
    }
  }, [showHidden, tab])

  const linkProject = async (path: string, customName?: string) => {
    setSaving(true)
    setErr(null)
    try {
      const dirName = customName?.trim() || path.split(/[/\\]/).filter(Boolean).pop() || 'project'
      const proj = await api.createAgyProject(serverId, dirName, path)
      await refreshCodingStore(serverId)
      const sessRes = await api.createAgySession(
        serverId,
        proj.id,
        server?.agyStatus?.default_agent,
        server?.agyStatus?.default_mode,
        server?.agyStatus?.default_model
      )
      await refreshCodingStore(serverId)
      if (sessRes.session) {
        selectCoding({
          server: serverId,
          projectID: proj.id,
          sessionID: sessRes.session.id,
          title: sessRes.session.title || '新对话'
        })
      }
      onClose()
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  const pickLocalExplorer = async () => {
    const picked = await window.frog.windowControls.pickFolder()
    if (!picked) return
    if (manualMode) {
      setManualPath(picked)
      if (!manualName) setManualName(picked.split(/[/\\]/).filter(Boolean).pop() || '')
    } else {
      await linkProject(picked)
    }
  }

  const filteredEntries = useMemo(() => {
    const q = filter.trim().toLowerCase()
    const list = browse?.entries ?? []
    if (!q) return list
    return list.filter((e) => e.name.toLowerCase().includes(q))
  }, [browse?.entries, filter])

  const projectsRoot = browse?.projects_root || server?.agyStatus?.projects_root || '~/projects'

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div
        className="modal-card"
        style={{ width: 640, height: tab === 'existing' && !manualMode ? 560 : 340 }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="modal-head">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <h2>关联项目文件夹</h2>
            {server ? <span className="chip">{server.config.name}</span> : null}
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
            <div className="segmented">
              <button type="button" className={tab === 'existing' ? 'is-on' : ''} onClick={() => setTab('existing')}>
                选择已有目录
              </button>
              <button type="button" className={tab === 'managed' ? 'is-on' : ''} onClick={() => setTab('managed')}>
                新建托管目录
              </button>
            </div>
            <button type="button" className="icon-btn" onClick={onClose}>
              <X size={15} />
            </button>
          </div>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

          {tab === 'managed' ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
              <div>
                <label className="field-label">新项目目录名称</label>
                <input
                  className="text-input"
                  value={managedName}
                  onChange={(e) => setManagedName(e.target.value)}
                  placeholder="例如：my-service"
                  autoFocus
                />
              </div>
              <div className="mono" style={{ fontSize: 12, color: 'var(--fg3)' }}>
                将创建于：{projectsRoot}/{managedName.trim() || '<名称>'}
              </div>
            </div>
          ) : manualMode ? (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <span style={{ fontSize: 12, color: 'var(--fg3)' }}>手动输入宿主机上的项目绝对路径</span>
                <button type="button" className="pill-btn quiet compact" onClick={() => setManualMode(false)}>
                  返回目录浏览
                </button>
              </div>
              <div>
                <label className="field-label">项目路径</label>
                <div style={{ display: 'flex', gap: 6 }}>
                  <input
                    className="text-input mono"
                    value={manualPath}
                    onChange={(e) => setManualPath(e.target.value)}
                    placeholder="C:\Users\...\project 或 /home/user/project"
                    autoFocus
                  />
                  {server?.config.isLocalHost ? (
                    <button type="button" className="pill-btn secondary" onClick={() => void pickLocalExplorer()}>
                      浏览…
                    </button>
                  ) : null}
                </div>
              </div>
              <div>
                <label className="field-label">显示名称（可选）</label>
                <input
                  className="text-input"
                  value={manualName}
                  onChange={(e) => setManualName(e.target.value)}
                  placeholder="留空自动使用文件夹名"
                />
              </div>
            </div>
          ) : (
            <>
              {/* Toolbar */}
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                {server?.config.isLocalHost ? (
                  <button type="button" className="pill-btn secondary compact" onClick={() => void pickLocalExplorer()}>
                    <FolderOpen size={12} /> 资源管理器选择…
                  </button>
                ) : null}
                <button
                  type="button"
                  className={`icon-btn ${showHidden ? 'is-active' : ''}`}
                  title="显示/隐藏点文件"
                  onClick={() => setShowHidden((v) => !v)}
                >
                  {showHidden ? <Eye size={13} /> : <EyeOff size={13} />}
                </button>
                <button
                  type="button"
                  className={`icon-btn ${newSubOpen ? 'is-active' : ''}`}
                  title="新建子文件夹"
                  onClick={() => setNewSubOpen((v) => !v)}
                >
                  <FolderPlus size={13} />
                </button>
                <button type="button" className="pill-btn quiet compact" style={{ marginLeft: 'auto' }} onClick={() => setManualMode(true)}>
                  手动路径
                </button>
              </div>

              {/* Shortcuts */}
              {browse?.shortcuts && browse.shortcuts.length > 0 ? (
                <div style={{ display: 'flex', gap: 5, flexWrap: 'wrap' }}>
                  {browse.shortcuts.map((sc) => (
                    <button
                      key={sc.path}
                      type="button"
                      className="chip is-btn"
                      onClick={() => void loadDir(sc.path)}
                    >
                      {sc.name}
                    </button>
                  ))}
                </div>
              ) : null}

              {/* Path bar */}
              <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                <button
                  type="button"
                  className="icon-btn"
                  disabled={!browse?.parent}
                  title="上一级"
                  onClick={() => browse?.parent && void loadDir(browse.parent)}
                >
                  <ArrowUp size={14} />
                </button>
                <div
                  className="mono"
                  style={{
                    flex: 1,
                    background: 'var(--s2)',
                    border: '1px solid var(--line)',
                    borderRadius: 7,
                    padding: '4px 9px',
                    fontSize: 12,
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap'
                  }}
                >
                  {curPath || '/'}
                </div>
                <button type="button" className="icon-btn" title="刷新" onClick={() => void loadDir(curPath)}>
                  <RefreshCw size={13} />
                </button>
              </div>

              {/* New subfolder */}
              {newSubOpen ? (
                <div style={{ display: 'flex', gap: 6 }}>
                  <input
                    className="text-input"
                    value={newSubName}
                    onChange={(e) => setNewSubName(e.target.value)}
                    placeholder="新文件夹名称"
                  />
                  <button
                    type="button"
                    className="pill-btn primary"
                    disabled={!newSubName.trim()}
                    onClick={async () => {
                      await api.createAgyDir(serverId, curPath, newSubName.trim())
                      setNewSubName('')
                      setNewSubOpen(false)
                      void loadDir(curPath)
                    }}
                  >
                    创建
                  </button>
                </div>
              ) : null}

              {/* Discovered Git repos */}
              {browse?.discovered && browse.discovered.length > 0 ? (
                <div>
                  <div style={{ fontSize: 11, color: 'var(--fg4)', marginBottom: 4 }}>发现的 Git 仓库</div>
                  <div style={{ display: 'flex', gap: 6, overflowX: 'auto', paddingBottom: 4 }}>
                    {browse.discovered.map((repo) => (
                      <div key={repo.path} className="card-box" style={{ padding: '6px 9px', display: 'flex', alignItems: 'center', gap: 7, flex: 'none' }}>
                        <GitBranch size={12} style={{ color: 'var(--fg3)' }} />
                        <span style={{ fontSize: 12, fontWeight: 500 }}>{repo.name}</span>
                        {repo.already_linked ? (
                          <span className="chip" style={{ height: 18, fontSize: 10 }}>已关联</span>
                        ) : (
                          <button
                            type="button"
                            className="pill-btn primary compact"
                            disabled={saving}
                            onClick={() => void linkProject(repo.path, repo.name)}
                          >
                            关联
                          </button>
                        )}
                      </div>
                    ))}
                  </div>
                </div>
              ) : null}

              <div className="search-box">
                <Search size={12} />
                <input value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="过滤当前目录…" />
              </div>

              <div style={{ flex: 1, overflowY: 'auto', border: '1px solid var(--line)', borderRadius: 9, padding: 4 }}>
                {loading ? (
                  <div style={{ padding: 24, display: 'grid', placeItems: 'center' }}>
                    <Spinner size={16} />
                  </div>
                ) : filteredEntries.length === 0 ? (
                  <div style={{ padding: 20, textAlign: 'center', color: 'var(--fg4)', fontSize: 12 }}>无子目录</div>
                ) : (
                  filteredEntries.map((ent) => (
                    <div key={ent.path} className="tree-session-row" style={{ padding: '5px 8px' }}>
                      <button
                        type="button"
                        style={{
                          border: 0,
                          background: 'transparent',
                          flex: 1,
                          minWidth: 0,
                          display: 'flex',
                          alignItems: 'center',
                          gap: 7,
                          textAlign: 'left',
                          padding: 0
                        }}
                        onClick={() => void loadDir(ent.path)}
                      >
                        <Folder size={14} style={{ color: 'var(--fg3)', flex: 'none' }} />
                        <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{ent.name}</span>
                        {ent.is_git ? <span className="chip" style={{ height: 17, fontSize: 10 }}>Git</span> : null}
                      </button>
                      {ent.already_linked ? (
                        <span className="chip" style={{ height: 18, fontSize: 10 }}>已关联</span>
                      ) : (
                        <button
                          type="button"
                          className="pill-btn secondary compact"
                          disabled={saving}
                          onClick={() => void linkProject(ent.path, ent.name)}
                        >
                          选定
                        </button>
                      )}
                      <button type="button" className="icon-btn" style={{ width: 22, height: 22 }} onClick={() => void loadDir(ent.path)}>
                        <ChevronRight size={13} />
                      </button>
                    </div>
                  ))
                )}
              </div>
            </>
          )}
        </div>

        <div className="modal-foot">
          {tab === 'existing' && !manualMode && browse ? (
            <span className="mono" style={{ marginRight: 'auto', fontSize: 11.5, color: 'var(--fg3)', overflow: 'hidden', textOverflow: 'ellipsis' }}>
              当前：{browse.path}
            </span>
          ) : null}
          <button type="button" className="pill-btn quiet" onClick={onClose}>
            取消
          </button>
          {tab === 'managed' ? (
            <button
              type="button"
              className="pill-btn primary"
              disabled={saving || !managedName.trim()}
              onClick={() => void linkProject(`${projectsRoot}/${managedName.trim()}`, managedName.trim())}
            >
              {saving ? <Spinner size={12} /> : null}
              创建并关联
            </button>
          ) : manualMode ? (
            <button
              type="button"
              className="pill-btn primary"
              disabled={saving || !manualPath.trim()}
              onClick={() => void linkProject(manualPath.trim(), manualName)}
            >
              {saving ? <Spinner size={12} /> : null}
              关联路径
            </button>
          ) : (
            <button
              type="button"
              className="pill-btn primary"
              disabled={saving || !browse?.can_select || browse.already_linked}
              onClick={() => browse && void linkProject(browse.path)}
            >
              {saving ? <Spinner size={12} /> : null}
              选择当前目录
            </button>
          )}
        </div>
      </div>
    </div>
  )
}
