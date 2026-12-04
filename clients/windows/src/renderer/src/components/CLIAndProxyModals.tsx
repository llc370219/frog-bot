import React, { useEffect, useState } from 'react'
import {
  Check,
  Copy,
  ExternalLink,
  KeyRound,
  LogOut,
  Play,
  RefreshCw,
  Square,
  X
} from 'lucide-react'
import type { CLIAuthItem, CLIAuthSession, ProxySavePayload, ProxyStatus } from '@shared/types'
import { api } from '../core/api'
import { AgentIcon, MonochromeSwitch, Spinner } from './UIPrimitives'

/* ==================== OFFICIAL CLI AUTH PANE & MODAL ==================== */

export function CLIAuthPane({ serverId }: { serverId: string }) {
  const [items, setItems] = useState<CLIAuthItem[]>([])
  const [loading, setLoading] = useState(true)
  const [err, setErr] = useState<string | null>(null)
  const [selectedId, setSelectedId] = useState<string | null>(null)

  const load = async () => {
    setLoading(true)
    setErr(null)
    try {
      const list = await api.getCLIAuthList(serverId)
      setItems(list)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [serverId])

  const selected = items.find((i) => i.id === selectedId) ?? null

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
        <span style={{ fontSize: 12.5, color: 'var(--fg3)' }}>
          管理宿主机上各家官方 Coding CLI 的登录态与凭据。
        </span>
        <button type="button" className="pill-btn secondary compact" onClick={() => void load()}>
          <RefreshCw size={12} /> 刷新
        </button>
      </div>

      {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

      {loading && items.length === 0 ? (
        <div style={{ padding: 28, display: 'grid', placeItems: 'center' }}>
          <Spinner size={18} />
        </div>
      ) : (
        <div className="form-group">
          {items.map((item) => (
            <div key={item.id} className="form-row">
              <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0, flex: 1 }}>
                <AgentIcon id={item.id} size={26} />
                <div style={{ minWidth: 0 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                    <strong style={{ fontSize: 13 }}>{item.name}</strong>
                    <span className={`chip ${!item.installed ? '' : item.logged_in ? 'is-ok' : 'is-warn'}`} style={{ height: 18, fontSize: 10.5 }}>
                      {!item.installed ? '未安装' : item.logged_in ? '已登录' : '未登录'}
                    </span>
                  </div>
                  <div style={{ fontSize: 11.5, color: 'var(--fg3)', marginTop: 2, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                    {item.account_hint || (item.installed ? item.login_hint : item.install_hint)}
                  </div>
                </div>
              </div>
              <button
                type="button"
                className="pill-btn secondary compact"
                onClick={() => setSelectedId(item.id)}
              >
                {item.logged_in ? '管理…' : '登录…'}
              </button>
            </div>
          ))}
        </div>
      )}

      {selected ? (
        <CLIAuthDetailModal
          serverId={serverId}
          item={selected}
          onClose={() => {
            setSelectedId(null)
            void load()
          }}
        />
      ) : null}
    </div>
  )
}

function CLIAuthDetailModal({
  serverId,
  item,
  onClose
}: {
  serverId: string
  item: CLIAuthItem
  onClose: () => void
}) {
  const [session, setSession] = useState<CLIAuthSession | null>(item.active_session ?? null)
  const [callbackInput, setCallbackInput] = useState('')
  const [credKind, setCredKind] = useState<'oauth_token' | 'api_key'>(
    item.supports_oauth_token ? 'oauth_token' : 'api_key'
  )
  const [credValue, setCredValue] = useState('')
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState<string | null>(null)
  const [copiedCode, setCopiedCode] = useState(false)

  useEffect(() => {
    if (!session || session.status === 'succeeded' || session.status === 'failed' || session.status === 'cancelled') {
      return
    }
    const t = setInterval(() => {
      void api
        .getCLIAuthSession(serverId, session.id)
        .then((next) => setSession(next))
        .catch(() => {})
    }, 1500)
    return () => clearInterval(t)
  }, [serverId, session?.id, session?.status])

  const startMode = async (mode: string) => {
    setBusy(true)
    setMsg(null)
    try {
      const s = await api.startCLIAuth(serverId, item.id, mode)
      setSession(s)
    } catch (e) {
      setMsg(e instanceof Error ? e.message : String(e))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" style={{ width: 540, maxHeight: 520 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <AgentIcon id={item.id} size={20} />
            <h2>{item.name} 登录管理</h2>
          </div>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          {item.path ? (
            <div className="mono" style={{ fontSize: 11.5, color: 'var(--fg3)' }}>
              可执行文件：{item.path}
            </div>
          ) : (
            <div className="card-box">
              <div style={{ fontSize: 12, fontWeight: 600, marginBottom: 4 }}>尚未在宿主机安装</div>
              <code className="selectable" style={{ fontSize: 11.5, color: 'var(--fg2)' }}>
                {item.install_hint}
              </code>
            </div>
          )}

          {msg ? <div className="banner info" style={{ marginBottom: 0 }}>{msg}</div> : null}

          {item.installed ? (
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              {item.supports_device_auth ? (
                <button type="button" className="pill-btn primary" disabled={busy} onClick={() => void startMode('device')}>
                  启动官方设备码登录（推荐）
                </button>
              ) : null}
              {item.supports_oauth_bridge ? (
                <button type="button" className="pill-btn secondary" disabled={busy} onClick={() => void startMode('oauth_bridge')}>
                  启动浏览器 OAuth 桥接登录
                </button>
              ) : null}
            </div>
          ) : null}

          {session ? (
            <div className="card-box" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                <strong style={{ fontSize: 12.5 }}>授权会话状态：{session.status}</strong>
                {session.status === 'running' || session.status === 'pending' ? (
                  <button
                    type="button"
                    className="pill-btn danger compact"
                    onClick={() => void api.cancelCLIAuthSession(serverId, session.id)}
                  >
                    取消授权
                  </button>
                ) : null}
              </div>

              {session.user_code ? (
                <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                  <code className="selectable" style={{ fontSize: 20, fontWeight: 700, letterSpacing: '0.12em' }}>
                    {session.user_code}
                  </code>
                  <button
                    type="button"
                    className="pill-btn secondary compact"
                    onClick={() => {
                      void navigator.clipboard.writeText(session.user_code!)
                      setCopiedCode(true)
                      setTimeout(() => setCopiedCode(false), 1500)
                    }}
                  >
                    {copiedCode ? <Check size={12} /> : <Copy size={12} />}
                    {copiedCode ? '已复制' : '复制设备码'}
                  </button>
                </div>
              ) : null}

              {session.auth_url ? (
                <div style={{ display: 'flex', gap: 6 }}>
                  <button
                    type="button"
                    className="pill-btn primary compact"
                    onClick={() => void window.frog.windowControls.openExternal(session.auth_url!)}
                  >
                    <ExternalLink size={12} /> 在浏览器中打开授权页
                  </button>
                  <button
                    type="button"
                    className="pill-btn secondary compact"
                    onClick={() => void navigator.clipboard.writeText(session.auth_url!)}
                  >
                    <Copy size={12} /> 复制链接
                  </button>
                </div>
              ) : null}

              {session.needs_input ? (
                <div style={{ display: 'flex', gap: 6 }}>
                  <input
                    className="text-input"
                    value={callbackInput}
                    onChange={(e) => setCallbackInput(e.target.value)}
                    placeholder={session.input_prompt || '粘贴回调 URL 或授权码…'}
                  />
                  <button
                    type="button"
                    className="pill-btn primary"
                    disabled={!callbackInput.trim()}
                    onClick={async () => {
                      await api.sendCLIAuthInput(serverId, session.id, callbackInput.trim())
                      setCallbackInput('')
                    }}
                  >
                    提交
                  </button>
                </div>
              ) : null}

              {session.error ? <div className="banner danger" style={{ marginBottom: 0 }}>{session.error}</div> : null}
            </div>
          ) : null}

          {/* Direct Credential Save */}
          <div className="card-box" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <span style={{ fontSize: 12.5, fontWeight: 600 }}>直接配置凭据（加密保存）</span>
              <div className="segmented">
                {item.supports_oauth_token ? (
                  <button
                    type="button"
                    className={credKind === 'oauth_token' ? 'is-on' : ''}
                    onClick={() => setCredKind('oauth_token')}
                  >
                    OAuth Token
                  </button>
                ) : null}
                <button
                  type="button"
                  className={credKind === 'api_key' ? 'is-on' : ''}
                  onClick={() => setCredKind('api_key')}
                >
                  API Key
                </button>
              </div>
            </div>
            <div style={{ display: 'flex', gap: 6 }}>
              <input
                type="password"
                className="text-input mono"
                value={credValue}
                onChange={(e) => setCredValue(e.target.value)}
                placeholder={credKind === 'oauth_token' ? item.oauth_token_env || 'OAuth Token' : item.api_key_env}
              />
              <button
                type="button"
                className="pill-btn primary"
                disabled={busy || !credValue.trim()}
                onClick={async () => {
                  setBusy(true)
                  try {
                    await api.saveCLICredential(serverId, item.id, credKind, credValue.trim())
                    setCredValue('')
                    setMsg('凭据已加密保存')
                  } catch (e) {
                    setMsg(e instanceof Error ? e.message : String(e))
                  } finally {
                    setBusy(false)
                  }
                }}
              >
                <KeyRound size={12} /> 加密保存
              </button>
            </div>
          </div>
        </div>

        <div className="modal-foot" style={{ justifyContent: 'space-between' }}>
          {item.logged_in ? (
            <button
              type="button"
              className="pill-btn danger"
              disabled={busy}
              onClick={async () => {
                setBusy(true)
                try {
                  await api.logoutCLI(serverId, item.id)
                  setMsg(`已退出 ${item.name} 登录`)
                } finally {
                  setBusy(false)
                }
              }}
            >
              <LogOut size={12} /> 退出 {item.name} 登录
            </button>
          ) : (
            <span />
          )}
          <button type="button" className="pill-btn secondary" onClick={onClose}>
            完成
          </button>
        </div>
      </div>
    </div>
  )
}

export function CLIAuthModal({ serverId, onClose }: { serverId: string; onClose: () => void }) {
  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" style={{ width: 600, height: 520 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h2>官方 Coding CLI 账号登录</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>
        <div className="modal-body">
          <CLIAuthPane serverId={serverId} />
        </div>
      </div>
    </div>
  )
}

/* ==================== PROXY GATEWAY PANE & MODAL ==================== */

export function ProxyGatewayPane({ serverId }: { serverId: string }) {
  const [status, setStatus] = useState<ProxyStatus | null>(null)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [err, setErr] = useState<string | null>(null)

  const [accepted, setAccepted] = useState(false)
  const [engine, setEngine] = useState('')
  const [channelName, setChannelName] = useState('前置反代网关')
  const [baseUrl, setBaseUrl] = useState('')
  const [authRequired, setAuthRequired] = useState(false)
  const [apiKey, setApiKey] = useState('')
  const [autoStart, setAutoStart] = useState(false)
  const [binaryPath, setBinaryPath] = useState('')
  const [startArgs, setStartArgs] = useState('')

  const hydrate = (st: ProxyStatus) => {
    setStatus(st)
    setAccepted(st.config.disclaimer_accepted)
    setEngine(st.config.engine || st.detected_engines[0]?.id || '')
    setChannelName(st.config.channel_name || '前置反代网关')
    setBaseUrl(st.config.base_url || st.detected_engines[0]?.default_url || '')
    setAuthRequired(st.config.auth_required)
    setAutoStart(st.config.auto_start)
    setBinaryPath(st.config.binary_path || '')
    setStartArgs(st.config.start_args || '')
  }

  const load = async () => {
    setLoading(true)
    setErr(null)
    try {
      const st = await api.getProxyStatus(serverId)
      hydrate(st)
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [serverId])

  const saveConfig = async (enabled: boolean) => {
    setSaving(true)
    setErr(null)
    try {
      const payload: ProxySavePayload = {
        enabled,
        disclaimer_accepted: accepted,
        engine,
        base_url: baseUrl.trim(),
        channel_name: channelName.trim() || '前置反代网关',
        auth_required: authRequired,
        api_key: apiKey || undefined,
        auto_start: autoStart,
        binary_path: binaryPath.trim(),
        start_args: startArgs.trim(),
        sync_channel: enabled
      }
      const next = await api.saveProxyConfig(serverId, payload)
      hydrate(next)
      setApiKey('')
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  if (loading && !status) {
    return (
      <div style={{ padding: 30, display: 'grid', placeItems: 'center' }}>
        <Spinner size={18} />
      </div>
    )
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

      {/* Disclaimer */}
      <div className="card-box is-warn" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
        <div style={{ fontSize: 12, lineHeight: 1.55 }}>
          {status?.disclaimer_text ||
            '前置账号反代属于第三方开源工具能力，使用前请确认符合相关模型服务商条款，风险由使用者自行承担。'}
        </div>
        <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 12.5, fontWeight: 500 }}>
          <input type="checkbox" checked={accepted} onChange={(e) => setAccepted(e.target.checked)} />
          我已阅读并同意以上免责声明，自愿承担账号合规与使用风险
        </label>
      </div>

      {/* Detected engines */}
      {status && status.detected_engines.length > 0 ? (
        <div className="form-group">
          {status.detected_engines.map((eng) => (
            <label key={eng.id} className="form-row" style={{ cursor: 'pointer' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 9 }}>
                <input
                  type="radio"
                  name="proxy-engine"
                  checked={engine === eng.id}
                  onChange={() => {
                    setEngine(eng.id)
                    if (!baseUrl) setBaseUrl(eng.default_url)
                    if (eng.binary_path) setBinaryPath(eng.binary_path)
                  }}
                />
                <div>
                  <div style={{ fontWeight: 600, fontSize: 13 }}>{eng.name}</div>
                  {eng.description ? <div style={{ fontSize: 11.5, color: 'var(--fg3)' }}>{eng.description}</div> : null}
                </div>
              </div>
              <div style={{ display: 'flex', gap: 5 }}>
                {eng.probe_alive ? <span className="chip is-ok">端口运行中</span> : null}
                {eng.installed ? <span className="chip">已安装</span> : null}
              </div>
            </label>
          ))}
        </div>
      ) : null}

      {/* Params */}
      <div className="form-group">
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>渠道名称</span>
          <input className="text-input" style={{ width: 260 }} value={channelName} onChange={(e) => setChannelName(e.target.value)} />
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>接口地址 (Base URL)</span>
          <input className="text-input mono" style={{ width: 260 }} value={baseUrl} onChange={(e) => setBaseUrl(e.target.value)} placeholder="http://127.0.0.1:8317/v1" />
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>需要访问密钥</span>
          <MonochromeSwitch checked={authRequired} onChange={setAuthRequired} />
        </div>
        {authRequired ? (
          <div className="form-row">
            <span style={{ fontSize: 12.5 }}>API Key</span>
            <input
              type="password"
              className="text-input mono"
              style={{ width: 260 }}
              value={apiKey}
              onChange={(e) => setApiKey(e.target.value)}
              placeholder={status?.config.has_api_key ? '已保存（留空保持不变）' : '输入访问密钥'}
            />
          </div>
        ) : null}
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>连通状态</span>
          <span style={{ fontSize: 12, color: status?.probe_ok ? 'var(--ok)' : 'var(--fg3)' }}>
            {status?.probe_ok
              ? `已连通 · ${status.live_models?.length ?? 0} 个模型`
              : status?.probe_error || (status?.config.enabled ? '未连通' : '未启用')}
          </span>
        </div>
      </div>

      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        <button
          type="button"
          className="pill-btn primary"
          disabled={saving || !accepted}
          onClick={() => void saveConfig(true)}
        >
          {status?.config.enabled ? '保存并同步渠道' : '同意免责声明并启用'}
        </button>

        {status?.managed_running ? (
          <button
            type="button"
            className="pill-btn danger"
            disabled={saving}
            onClick={async () => {
              setSaving(true)
              try {
                hydrate(await api.stopProxy(serverId))
              } finally {
                setSaving(false)
              }
            }}
          >
            <Square size={12} /> 停止托管进程 (PID {status.managed_pid})
          </button>
        ) : (
          <button
            type="button"
            className="pill-btn secondary"
            disabled={saving || !accepted}
            onClick={async () => {
              setSaving(true)
              try {
                hydrate(await api.startProxy(serverId, accepted))
              } catch (e) {
                setErr(e instanceof Error ? e.message : String(e))
              } finally {
                setSaving(false)
              }
            }}
          >
            <Play size={12} /> 托管启动并同步
          </button>
        )}

        {status?.config.enabled ? (
          <button type="button" className="pill-btn quiet" disabled={saving} onClick={() => void saveConfig(false)}>
            停用反代
          </button>
        ) : null}

        <button type="button" className="pill-btn quiet" style={{ marginLeft: 'auto' }} onClick={() => void load()}>
          <RefreshCw size={12} /> 刷新
        </button>
      </div>
    </div>
  )
}

export function ProxyGatewayModal({ serverId, onClose }: { serverId: string; onClose: () => void }) {
  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" style={{ width: 640, height: 580 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-head">
          <h2>前置 Bot 账号反代网关</h2>
          <button type="button" className="icon-btn" onClick={onClose}>
            <X size={15} />
          </button>
        </div>
        <div className="modal-body">
          <ProxyGatewayPane serverId={serverId} />
        </div>
      </div>
    </div>
  )
}
