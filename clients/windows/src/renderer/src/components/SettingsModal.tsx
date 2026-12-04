import React, { useEffect, useState } from 'react'
import {
  ArrowLeft,
  Bell,
  ChevronRight,
  Download,
  ExternalLink,
  KeyRound,
  Link2,
  LogOut,
  Network,
  Plus,
  RefreshCw,
  Server,
  Sliders,
  Trash2,
  X
} from 'lucide-react'
import type { UpdateStatus } from '@shared/types'
import {
  COMPATIBLE_SERVER_LABEL,
  COMPATIBLE_SERVER_NOTE,
  evaluateServerCompatibility,
  RECOMMENDED_SERVER_VERSION
} from '@shared/version'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import { ChannelsPane } from './ChannelsPane'
import { CLIAuthPane, ProxyGatewayPane } from './CLIAndProxyModals'
import { MonochromeSwitch, Spinner, StatusDot } from './UIPrimitives'

type NavTarget =
  | { kind: 'general' }
  | { kind: 'notify' }
  | { kind: 'relay' }
  | { kind: 'server'; serverId: string }

type ServerSubPage = null | 'account' | 'channels' | 'cliAuth' | 'proxy'

export function SettingsModal({
  initialServerId,
  initialSubTab,
  onClose
}: {
  initialServerId?: string
  initialSubTab?: string
  onClose: () => void
}) {
  const { servers, setModal } = useApp()
  const [nav, setNav] = useState<NavTarget>(() =>
    initialServerId ? { kind: 'server', serverId: initialServerId } : { kind: 'general' }
  )
  const [subPage, setSubPage] = useState<ServerSubPage>(() =>
    initialSubTab === 'channels' ? 'channels' : null
  )
  const [selectedBotId, setSelectedBotId] = useState<string>('main')

  const activeServer =
    nav.kind === 'server' ? servers.find((s) => s.config.id === nav.serverId) ?? null : null

  useEffect(() => {
    if (activeServer) {
      const localBots = activeServer.devices.find((d) => d.id === 'local')?.bots ?? []
      if (localBots.length > 0 && !localBots.some((b) => b.id === selectedBotId)) {
        setSelectedBotId(localBots[0].id)
      }
    }
  }, [activeServer?.config.id, activeServer?.devices])

  const headerTitle =
    nav.kind === 'general'
      ? '通用'
      : nav.kind === 'notify'
        ? '通知'
        : nav.kind === 'relay'
          ? 'Bot 互联'
          : subPage === 'account'
            ? '账号与密码'
            : subPage === 'channels'
              ? 'API 渠道与 Bot 模型'
              : subPage === 'cliAuth'
                ? '官方 Coding CLI 账号登录'
                : subPage === 'proxy'
                  ? '前置 Bot 账号反代网关'
                  : activeServer?.config.name || '服务器'

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card settings-modal" onClick={(e) => e.stopPropagation()}>
        {/* Left Navigation Sidebar */}
        <nav className="settings-nav">
          <button
            type="button"
            className={`settings-nav-btn ${nav.kind === 'general' ? 'is-active' : ''}`}
            onClick={() => {
              setNav({ kind: 'general' })
              setSubPage(null)
            }}
          >
            <Sliders size={14} /> 通用
          </button>
          <button
            type="button"
            className={`settings-nav-btn ${nav.kind === 'notify' ? 'is-active' : ''}`}
            onClick={() => {
              setNav({ kind: 'notify' })
              setSubPage(null)
            }}
          >
            <Bell size={14} /> 通知
          </button>
          <button
            type="button"
            className={`settings-nav-btn ${nav.kind === 'relay' ? 'is-active' : ''}`}
            onClick={() => {
              setNav({ kind: 'relay' })
              setSubPage(null)
            }}
          >
            <Link2 size={14} /> Bot 互联
          </button>

          <div className="menu-label" style={{ marginTop: 12 }}>
            服务器
          </div>
          {servers.map((s) => (
            <button
              key={s.config.id}
              type="button"
              className={`settings-nav-btn ${nav.kind === 'server' && nav.serverId === s.config.id ? 'is-active' : ''}`}
              onClick={() => {
                setNav({ kind: 'server', serverId: s.config.id })
                setSubPage(null)
              }}
            >
              <StatusDot status={s.status} />
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', flex: 1 }}>
                {s.config.name}
              </span>
            </button>
          ))}

          <button
            type="button"
            className="settings-nav-btn"
            style={{ color: 'var(--fg3)', marginTop: 4 }}
            onClick={() => setModal({ kind: 'addServer' })}
          >
            <Plus size={14} /> 添加服务器…
          </button>
        </nav>

        {/* Right Content Column */}
        <div className="settings-content-col">
          <div className="modal-head" style={{ background: 'var(--s1)' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              {nav.kind === 'server' && subPage ? (
                <button type="button" className="icon-btn" onClick={() => setSubPage(null)}>
                  <ArrowLeft size={15} />
                </button>
              ) : null}
              <h2>{headerTitle}</h2>
            </div>
            <button type="button" className="icon-btn" onClick={onClose}>
              <X size={15} />
            </button>
          </div>

          <div className="modal-body">
            {nav.kind === 'general' ? <GeneralPane /> : null}
            {nav.kind === 'notify' ? <NotifyPane /> : null}
            {nav.kind === 'relay' ? <RelayPane /> : null}
            {nav.kind === 'server' && activeServer ? (
              subPage === 'account' ? (
                <AccountPane server={activeServer} onDone={() => setSubPage(null)} />
              ) : subPage === 'channels' ? (
                <ChannelsPane
                  server={activeServer}
                  botId={selectedBotId}
                  botName={
                    activeServer.devices
                      .find((d) => d.id === 'local')
                      ?.bots.find((b) => b.id === selectedBotId)?.name ?? selectedBotId
                  }
                />
              ) : subPage === 'cliAuth' ? (
                <CLIAuthPane serverId={activeServer.config.id} />
              ) : subPage === 'proxy' ? (
                <ProxyGatewayPane serverId={activeServer.config.id} />
              ) : (
                <ServerPane
                  server={activeServer}
                  selectedBotId={selectedBotId}
                  onSelectBotId={setSelectedBotId}
                  onNavigateSub={setSubPage}
                  onRemoved={() => setNav({ kind: 'general' })}
                />
              )
            ) : null}
          </div>
        </div>
      </div>
    </div>
  )
}

function GeneralPane() {
  const { prefs, updatePrefs } = useApp()
  const [version, setVersion] = useState('')
  const [checking, setChecking] = useState(false)
  const [releaseInfo, setReleaseInfo] = useState<{
    latest?: string
    releaseUrl?: string
    hasUpdate?: boolean
    error?: string
  } | null>(null)

  useEffect(() => {
    void window.frog.windowControls.getAppVersion().then(setVersion)
  }, [])

  const checkRelease = async () => {
    setChecking(true)
    try {
      const res = await window.frog.windowControls.checkClientRelease()
      setReleaseInfo(res)
    } finally {
      setChecking(false)
    }
  }

  return (
    <div>
      <div className="form-group">
        <div className="form-row">
          <div>
            <div style={{ fontSize: 13 }}>关闭窗口后继续在后台运行</div>
            <div style={{ fontSize: 11.5, color: 'var(--fg3)' }}>保留系统托盘，持续接收通知与 Bot 互联消息</div>
          </div>
          <MonochromeSwitch checked={prefs.keepRunning} onChange={(v) => updatePrefs({ keepRunning: v })} />
        </div>
        <div className="form-row">
          <div>
            <div style={{ fontSize: 13 }}>登录 Windows 时自动启动 frog</div>
          </div>
          <MonochromeSwitch checked={prefs.openAtLogin} onChange={(v) => updatePrefs({ openAtLogin: v })} />
        </div>
        <div className="form-row">
          <div style={{ fontSize: 13 }}>外观主题</div>
          <div className="segmented">
            <button type="button" className="is-on" onClick={() => updatePrefs({ appearance: 'dark' })}>
              深色
            </button>
          </div>
        </div>
      </div>

      <div className="form-group">
        <div className="form-row">
          <div>
            <div style={{ fontSize: 13 }}>Windows 客户端版本</div>
            <div className="mono" style={{ fontSize: 11.5, color: 'var(--fg3)' }}>
              v{version || '0.1.0'}
              {releaseInfo?.latest ? ` · 最新 ${releaseInfo.latest}` : ''}
              {releaseInfo?.error ? ` · ${releaseInfo.error}` : ''}
            </div>
          </div>
          <div style={{ display: 'flex', gap: 6 }}>
            {releaseInfo?.hasUpdate && releaseInfo.releaseUrl ? (
              <button
                type="button"
                className="pill-btn primary compact"
                onClick={() => void window.frog.windowControls.openExternal(releaseInfo.releaseUrl!)}
              >
                <ExternalLink size={12} /> 前往下载
              </button>
            ) : null}
            <button type="button" className="pill-btn secondary compact" disabled={checking} onClick={() => void checkRelease()}>
              {checking ? <Spinner size={12} /> : <RefreshCw size={12} />} 检查更新
            </button>
          </div>
        </div>
        <div className="form-row">
          <div>
            <div style={{ fontSize: 13 }}>适配服务端版本</div>
            <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 2 }}>{COMPATIBLE_SERVER_NOTE}</div>
          </div>
          <span className="mono" style={{ fontSize: 12, color: 'var(--fg2)', whiteSpace: 'nowrap' }}>
            {COMPATIBLE_SERVER_LABEL}
          </span>
        </div>
      </div>
    </div>
  )
}

function NotifyPane() {
  const { prefs, updatePrefs } = useApp()
  return (
    <div className="form-group">
      <div className="form-row">
        <span style={{ fontSize: 13 }}>有操作需要我确认</span>
        <MonochromeSwitch checked={prefs.notifyApproval} onChange={(v) => updatePrefs({ notifyApproval: v })} />
      </div>
      <div className="form-row">
        <span style={{ fontSize: 13 }}>任务完成或失败</span>
        <MonochromeSwitch checked={prefs.notifyTask} onChange={(v) => updatePrefs({ notifyTask: v })} />
      </div>
      <div className="form-row">
        <span style={{ fontSize: 13 }}>收到新回复</span>
        <MonochromeSwitch checked={prefs.notifyReply} onChange={(v) => updatePrefs({ notifyReply: v })} />
      </div>
      <div className="form-row">
        <span style={{ fontSize: 13 }}>在任务栏图标上显示未读数</span>
        <MonochromeSwitch checked={prefs.dockBadge} onChange={(v) => updatePrefs({ dockBadge: v })} />
      </div>
    </div>
  )
}

function RelayPane() {
  const { servers, relay, setRelayEnabled, setRelayServer, setRelayBot } = useApp()

  const stateLabel = (serverId: string) => {
    const st = relay.states[serverId]
    if (!st || st.kind === 'off') return { text: '未开启', color: 'var(--fg4)' }
    if (st.kind === 'connecting') return { text: '正在连接', color: 'var(--fg3)' }
    if (st.kind === 'waiting') return { text: '没有可联系的对象', color: 'var(--fg3)' }
    if (st.kind === 'active') return { text: '已接入', color: 'var(--ok)' }
    if (st.kind === 'unsupported') return { text: '服务器版本太旧', color: 'var(--warn)' }
    return { text: st.error, color: 'var(--danger)' }
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div className="form-group">
        <div className="form-row">
          <div>
            <div style={{ fontSize: 13, fontWeight: 500 }}>允许这些服务器上的 Bot 互相发消息</div>
            <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 2 }}>
              仅在本客户端运行时由客户端中转文字，服务器之间不直连。
            </div>
          </div>
          <MonochromeSwitch checked={relay.enabled} onChange={(on) => void setRelayEnabled(on)} />
        </div>
      </div>

      {servers.length < 2 ? (
        <div className="banner info" style={{ marginBottom: 0 }}>
          至少接入 2 台在线服务器，Bot 互联才会开始工作。
        </div>
      ) : null}

      {servers.map((s) => {
        const localBots = s.devices.find((d) => d.id === 'local')?.bots ?? []
        const srvOn = !relay.offServers.includes(s.config.id)
        const st = stateLabel(s.config.id)
        return (
          <div key={s.config.id} className="form-group">
            <div className="form-row">
              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                <StatusDot status={s.status} />
                <strong style={{ fontSize: 13 }}>{s.config.name}</strong>
                <span style={{ fontSize: 11.5, color: st.color }}>{st.text}</span>
              </div>
              <MonochromeSwitch
                checked={srvOn}
                disabled={!relay.enabled}
                onChange={(on) => void setRelayServer(s.config.id, on)}
              />
            </div>
            {localBots.map((b) => {
              const botOn = !relay.offBots.includes(`${s.config.id}/${b.id}`)
              return (
                <div key={b.id} className="form-row" style={{ paddingLeft: 28 }}>
                  <span style={{ fontSize: 12.5 }}>{b.name}</span>
                  <MonochromeSwitch
                    checked={botOn}
                    disabled={!relay.enabled || !srvOn}
                    onChange={(on) => void setRelayBot(s.config.id, b.id, on)}
                  />
                </div>
              )
            })}
          </div>
        )
      })}
    </div>
  )
}

function ServerPane({
  server,
  selectedBotId,
  onSelectBotId,
  onNavigateSub,
  onRemoved
}: {
  server: ServerRuntime
  selectedBotId: string
  onSelectBotId: (id: string) => void
  onNavigateSub: (p: ServerSubPage) => void
  onRemoved: () => void
}) {
  const { setModal, logoutServer, removeServer, refreshServer } = useApp()
  const [updateChannel, setUpdateChannel] = useState<'stable' | 'beta'>('beta')
  const [updateInfo, setUpdateInfo] = useState<UpdateStatus | null>(null)
  const [targetVersion, setTargetVersion] = useState('')
  const [updating, setUpdating] = useState(false)
  const [updateMsg, setUpdateMsg] = useState<string | null>(null)

  useEffect(() => {
    void window.frog.windowControls.getAppVersion().then((v) => {
      if (v && !v.includes('-')) setUpdateChannel('stable')
    })
  }, [])

  const compat = evaluateServerCompatibility(updateInfo?.current)
  const compatColor =
    compat.status === 'compatible' || compat.status === 'dev'
      ? 'var(--ok)'
      : compat.status === 'partial'
        ? 'var(--warn)'
        : compat.status === 'outdated'
          ? 'var(--danger)'
          : 'var(--fg3)'

  const localBots = server.devices.find((d) => d.id === 'local')?.bots ?? []
  const totalBots = server.devices.reduce((acc, d) => acc + d.bots.length, 0)

  const loadUpdate = async (ch = updateChannel) => {
    if (server.status.kind !== 'online') return
    try {
      const st = await api.getUpdateStatus(server.config.id, ch)
      setUpdateInfo(st)
      setTargetVersion(st.latest || st.releases?.[0]?.tag || '')
    } catch {
      setUpdateInfo(null)
    }
  }

  useEffect(() => {
    void loadUpdate(updateChannel)
  }, [server.config.id, server.status.kind, updateChannel])

  const applyServerUpdate = async () => {
    if (!targetVersion) return
    let pwd = ''
    if (updateInfo?.need_password) {
      pwd = window.prompt('请输入宿主机管理员密码以执行升级：') ?? ''
      if (!pwd) return
    }
    setUpdating(true)
    setUpdateMsg(null)
    try {
      await api.applyUpdate(server.config.id, updateChannel, targetVersion, pwd)
      setUpdateMsg(`已提交升级至 ${targetVersion}，服务端重启后将自动重连。`)
    } catch (e) {
      setUpdateMsg(`升级失败：${e instanceof Error ? e.message : String(e)}`)
    } finally {
      setUpdating(false)
    }
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      {/* Connection */}
      <div className="form-group">
        <div className="form-row">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <StatusDot status={server.status} />
            <span style={{ fontSize: 13, fontWeight: 500 }}>
              {server.status.kind === 'online'
                ? `在线 · ${totalBots} 个 Bot · ${server.devices.length} 台设备`
                : server.status.kind === 'needsLogin'
                  ? '登录已过期'
                  : server.status.kind === 'connecting'
                    ? '连接中…'
                    : `离线：${server.status.error}`}
            </span>
          </div>
          <div style={{ display: 'flex', gap: 6 }}>
            <button type="button" className="pill-btn secondary compact" onClick={() => void refreshServer(server.config.id)}>
              <RefreshCw size={12} /> 刷新
            </button>
            <button
              type="button"
              className="pill-btn secondary compact"
              onClick={() => setModal({ kind: 'editServer', serverId: server.config.id })}
            >
              编辑
            </button>
          </div>
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5, color: 'var(--fg3)' }}>连接方式</span>
          <span className="mono selectable" style={{ fontSize: 12 }}>
            {server.config.tunnelURI ? 'E2EE 端到端加密隧道 (froge2ee://)' : server.config.url}
          </span>
        </div>
        {!server.config.tunnelURI && server.authEnabled ? (
          <div className="form-row">
            <span style={{ fontSize: 12.5, color: 'var(--fg3)' }}>账号：{server.config.username}</span>
            <div style={{ display: 'flex', gap: 6 }}>
              <button
                type="button"
                className="pill-btn secondary compact"
                onClick={() => setModal({ kind: 'login', serverId: server.config.id })}
              >
                重新登录…
              </button>
              <button type="button" className="pill-btn secondary compact" onClick={() => onNavigateSub('account')}>
                修改密码…
              </button>
              <button
                type="button"
                className="pill-btn quiet compact"
                onClick={() => void logoutServer(server.config.id)}
              >
                <LogOut size={12} /> 退出
              </button>
            </div>
          </div>
        ) : null}
      </div>

      {/* Models & Channels */}
      <div className="form-group">
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>配置目标 Bot</span>
          <select
            className="select-input"
            style={{ width: 200 }}
            value={selectedBotId}
            onChange={(e) => onSelectBotId(e.target.value)}
          >
            {localBots.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name}
              </option>
            ))}
          </select>
        </div>
        <button
          type="button"
          className="form-row"
          style={{ width: '100%', border: 0, background: 'transparent', textAlign: 'left' }}
          disabled={server.status.kind !== 'online'}
          onClick={() => onNavigateSub('channels')}
        >
          <span style={{ fontSize: 13 }}>API 渠道与 Bot 模型路由</span>
          <ChevronRight size={14} style={{ color: 'var(--fg3)' }} />
        </button>
      </div>

      {/* CLI Auth & Proxy */}
      <div className="form-group">
        <button
          type="button"
          className="form-row"
          style={{ width: '100%', border: 0, background: 'transparent', textAlign: 'left' }}
          disabled={server.status.kind !== 'online'}
          onClick={() => onNavigateSub('cliAuth')}
        >
          <span style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 13 }}>
            <KeyRound size={14} style={{ color: 'var(--fg3)' }} /> 官方 Coding CLI 账号登录
          </span>
          <ChevronRight size={14} style={{ color: 'var(--fg3)' }} />
        </button>
        <button
          type="button"
          className="form-row"
          style={{ width: '100%', border: 0, background: 'transparent', textAlign: 'left' }}
          disabled={server.status.kind !== 'online'}
          onClick={() => onNavigateSub('proxy')}
        >
          <span style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 13 }}>
            <Network size={14} style={{ color: 'var(--fg3)' }} /> 前置 Bot 账号反代网关
          </span>
          <ChevronRight size={14} style={{ color: 'var(--fg3)' }} />
        </button>
      </div>

      {/* Server Update */}
      {server.status.kind === 'online' ? (
        <div className="form-group">
          <div className="form-row">
            <span style={{ fontSize: 13, fontWeight: 500 }}>服务端版本</span>
            <div className="segmented">
              <button
                type="button"
                className={updateChannel === 'stable' ? 'is-on' : ''}
                onClick={() => setUpdateChannel('stable')}
              >
                正式版
              </button>
              <button
                type="button"
                className={updateChannel === 'beta' ? 'is-on' : ''}
                onClick={() => setUpdateChannel('beta')}
              >
                Beta
              </button>
            </div>
          </div>
          <div className="form-row">
            <div>
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                <span style={{ fontSize: 12.5 }}>
                  当前版本：<span className="mono">{updateInfo?.current || '未知'}</span>
                </span>
                {updateInfo?.current ? (
                  <span
                    className="chip"
                    style={{
                      height: 19,
                      fontSize: 11,
                      color: compatColor,
                      borderColor: 'var(--line)'
                    }}
                  >
                    {compat.label}
                  </span>
                ) : null}
              </div>
              <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 3 }}>
                {updateInfo?.current ? compat.detail : `适配服务端：推荐 ${RECOMMENDED_SERVER_VERSION}+`}
              </div>
              {updateMsg ? <div style={{ fontSize: 11.5, color: 'var(--fg2)', marginTop: 3 }}>{updateMsg}</div> : null}
            </div>
            <div style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
              {updateInfo?.releases && updateInfo.releases.length > 0 ? (
                <select
                  className="select-input mono"
                  style={{ width: 130, padding: '4px 6px', fontSize: 12 }}
                  value={targetVersion}
                  onChange={(e) => setTargetVersion(e.target.value)}
                >
                  {updateInfo.releases.map((r) => (
                    <option key={r.tag} value={r.tag}>
                      {r.tag}
                    </option>
                  ))}
                </select>
              ) : null}
              <button type="button" className="icon-btn" onClick={() => void loadUpdate()} title="刷新版本">
                <RefreshCw size={13} />
              </button>
              {updateInfo?.can_apply && targetVersion ? (
                <button
                  type="button"
                  className="pill-btn primary compact"
                  disabled={updating}
                  onClick={() => void applyServerUpdate()}
                >
                  {updating ? <Spinner size={12} /> : <Download size={12} />}
                  安装 {targetVersion}
                </button>
              ) : null}
            </div>
          </div>
        </div>
      ) : null}

      {/* Danger zone */}
      <div>
        <button
          type="button"
          className="pill-btn danger"
          onClick={async () => {
            if (!window.confirm(`确定从本客户端移除「${server.config.name}」吗？（不会影响服务端数据）`)) return
            await removeServer(server.config.id)
            onRemoved()
          }}
        >
          <Trash2 size={13} /> 从客户端移除此服务器…
        </button>
      </div>
    </div>
  )
}

function AccountPane({ server, onDone }: { server: ServerRuntime; onDone: () => void }) {
  const { loginServer } = useApp()
  const [oldPwd, setOldPwd] = useState('')
  const [newPwd, setNewPwd] = useState('')
  const [confirmPwd, setConfirmPwd] = useState('')
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (newPwd.length < 8) {
      setErr('新密码长度至少 8 位')
      return
    }
    if (newPwd !== confirmPwd) {
      setErr('两次输入的新密码不一致')
      return
    }
    setSaving(true)
    setErr(null)
    try {
      await api.changePassword(server.config.id, oldPwd, newPwd)
      await loginServer(server.config.id, server.config.username || 'admin', newPwd)
      onDone()
    } catch (e2) {
      setErr(e2 instanceof Error ? e2.message : String(e2))
    } finally {
      setSaving(false)
    }
  }

  return (
    <form onSubmit={(e) => void submit(e)} style={{ display: 'flex', flexDirection: 'column', gap: 12, maxWidth: 420 }}>
      <div style={{ fontSize: 12.5, color: 'var(--fg3)' }}>
        当前账号：<strong style={{ color: 'var(--fg)' }}>{server.config.username}</strong>（会话 7 天有效，修改密码后旧会话将自动失效）
      </div>
      {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}
      <div>
        <label className="field-label">当前密码</label>
        <input type="password" className="text-input" value={oldPwd} onChange={(e) => setOldPwd(e.target.value)} required />
      </div>
      <div>
        <label className="field-label">新密码（至少 8 位）</label>
        <input type="password" className="text-input" value={newPwd} onChange={(e) => setNewPwd(e.target.value)} required />
      </div>
      <div>
        <label className="field-label">再输一次新密码</label>
        <input type="password" className="text-input" value={confirmPwd} onChange={(e) => setConfirmPwd(e.target.value)} required />
      </div>
      <div>
        <button type="submit" className="pill-btn primary" disabled={saving}>
          {saving ? <Spinner size={12} /> : <Server size={12} />}
          修改密码
        </button>
      </div>
    </form>
  )
}
