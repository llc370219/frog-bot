import React, { useEffect, useMemo, useState } from 'react'
import {
  ArrowLeft,
  Eye,
  EyeOff,
  Lock,
  Plus,
  RefreshCw,
  RotateCcw,
  Settings,
  Trash2,
  Zap
} from 'lucide-react'
import type { APIChannel, APISettings } from '@shared/types'
import { api } from '../core/api'
import type { ServerRuntime } from '../core/appStore'
import { agentDisplayName } from '../core/format'
import { ModelEffortPicker } from './ModelEffortPicker'
import { AgentIcon, MonochromeSwitch, Spinner } from './UIPrimitives'

export function ChannelsPane({
  server,
  botId,
  botName
}: {
  server: ServerRuntime
  botId: string
  botName: string
}) {
  const [original, setOriginal] = useState<APISettings | null>(null)
  const [draft, setDraft] = useState<APISettings | null>(null)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [statusMsg, setStatusMsg] = useState<string | null>(null)
  const [err, setErr] = useState<string | null>(null)
  const [editingChannelId, setEditingChannelId] = useState<string | null>(null)
  const [pickerOpen, setPickerOpen] = useState(false)

  const load = async () => {
    setLoading(true)
    setErr(null)
    try {
      const st = await api.getBotSettings(server.config.id, 'local', botId)
      const normalized: APISettings = {
        ...st,
        providers: (st.providers ?? []).map((p) => ({
          ...p,
          models: p.models ?? [],
          hidden_models: p.hidden_models ?? []
        }))
      }
      setOriginal(normalized)
      setDraft(structuredClone(normalized))
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [server.config.id, botId])

  const dirty = useMemo(
    () => (original && draft ? JSON.stringify(original) !== JSON.stringify(draft) : false),
    [draft, original]
  )

  const saveAll = async () => {
    if (!draft) return
    setSaving(true)
    setErr(null)
    setStatusMsg(null)
    try {
      const payload: APISettings = {
        ...draft,
        providers: (draft.providers ?? []).map((p) => {
          const copy: APIChannel = {
            id: p.id,
            name: p.name,
            base_url: p.base_url,
            enabled: p.enabled,
            auth_required: p.auth_required,
            models: p.models ?? [],
            hidden_models: p.hidden_models ?? []
          }
          if (p.api_key && p.api_key.trim()) copy.api_key = p.api_key.trim()
          return copy
        })
      }
      const saved = await api.saveBotSettings(server.config.id, 'local', botId, payload)
      const normalized: APISettings = {
        ...saved,
        providers: (saved.providers ?? []).map((p) => ({
          ...p,
          models: p.models ?? [],
          hidden_models: p.hidden_models ?? []
        }))
      }
      setOriginal(normalized)
      setDraft(structuredClone(normalized))
      setStatusMsg('设置已保存')
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  if (loading || !draft) {
    return (
      <div style={{ padding: 30, display: 'grid', placeItems: 'center' }}>
        <Spinner size={18} />
      </div>
    )
  }

  const editingChannel = editingChannelId
    ? (draft.providers ?? []).find((p) => p.id === editingChannelId) ?? null
    : null

  if (editingChannel) {
    return (
      <ChannelEditor
        serverId={server.config.id}
        botId={botId}
        channel={editingChannel}
        onChange={(updated) => {
          setDraft({
            ...draft,
            providers: (draft.providers ?? []).map((p) => (p.id === updated.id ? updated : p))
          })
        }}
        onDelete={() => {
          setDraft({
            ...draft,
            providers: (draft.providers ?? []).filter((p) => p.id !== editingChannel.id)
          })
          setEditingChannelId(null)
        }}
        onBack={() => setEditingChannelId(null)}
      />
    )
  }

  const providers = draft.providers ?? []
  const enabledProviders = providers.filter((p) => p.enabled)
  const brainCLIs = (server.agyStatus?.agents ?? []).filter((a) => a.installed && (a.id === 'agy' || a.id === 'claude'))
  const chatEngine = (draft.chat_engine || 'api').toLowerCase()
  const chatCli = draft.chat_cli || brainCLIs[0]?.id || 'agy'

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      {draft.env_override ? (
        <div className="banner warn" style={{ marginBottom: 0 }}>
          服务端当前存在环境变量覆盖模型配置，界面保存的部分字段可能被环境变量优先接管。
        </div>
      ) : null}

      {err ? <div className="banner danger" style={{ marginBottom: 0 }}>{err}</div> : null}

      {/* API Channels Grid */}
      <div>
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 10 }}>
          <strong style={{ fontSize: 13 }}>API 渠道（整台设备共用）</strong>
          <button
            type="button"
            className="pill-btn primary compact"
            onClick={() => {
              const id = `ch_${Date.now().toString(36)}`
              const next: APIChannel = {
                id,
                name: '新 API 渠道',
                base_url: 'https://api.openai.com/v1',
                enabled: true,
                auth_required: true,
                models: [],
                hidden_models: []
              }
              setDraft({ ...draft, providers: [...providers, next] })
              setEditingChannelId(id)
            }}
          >
            <Plus size={12} /> 添加渠道
          </button>
        </div>

        {providers.length === 0 ? (
          <div className="card-box" style={{ textAlign: 'center', padding: 20, color: 'var(--fg4)', fontSize: 12.5 }}>
            暂无 API 渠道，点击上方「添加渠道」配置 OpenAI 兼容接口。
          </div>
        ) : (
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(170px, 1fr))', gap: 8 }}>
            {providers.map((p) => {
              const visibleCount = (p.models ?? []).filter((m) => !(p.hidden_models ?? []).includes(m)).length
              return (
                <div key={p.id} className="card-box" style={{ padding: 10, display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 6 }}>
                    <strong style={{ fontSize: 12.5, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      {p.name}
                    </strong>
                    <MonochromeSwitch
                      checked={p.enabled}
                      onChange={(on) =>
                        setDraft({
                          ...draft,
                          providers: providers.map((x) => (x.id === p.id ? { ...x, enabled: on } : x))
                        })
                      }
                    />
                  </div>
                  <div className="mono" style={{ fontSize: 10.5, color: 'var(--fg4)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                    {p.base_url}
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 2 }}>
                    <span style={{ fontSize: 11, color: 'var(--fg3)' }}>
                      {visibleCount} 模型 · {p.auth_required ? (p.has_api_key || p.api_key ? '已配 Key' : '缺 Key') : '免 Key'}
                    </span>
                    <button
                      type="button"
                      className="pill-btn secondary compact"
                      onClick={() => setEditingChannelId(p.id)}
                    >
                      <Settings size={11} /> 设置
                    </button>
                  </div>
                </div>
              )
            })}
          </div>
        )}
      </div>

      {/* Bot-specific Routing */}
      <div className="form-group">
        <div className="form-row">
          <strong style={{ fontSize: 13 }}>「{botName}」的 Bot 设置</strong>
          <div className="segmented">
            <button
              type="button"
              className={chatEngine === 'api' ? 'is-on' : ''}
              onClick={() => setDraft({ ...draft, chat_engine: 'api' })}
            >
              API 模式
            </button>
            <button
              type="button"
              className={chatEngine === 'cli' ? 'is-on' : ''}
              onClick={() => setDraft({ ...draft, chat_engine: 'cli', chat_cli: chatCli })}
            >
              CLI 大脑模式
            </button>
          </div>
        </div>

        {chatEngine === 'cli' ? (
          <>
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>大脑 CLI</span>
              <div style={{ display: 'flex', gap: 6 }}>
                {brainCLIs.map((c) => (
                  <button
                    key={c.id}
                    type="button"
                    className={`chip is-btn ${chatCli === c.id ? 'is-on' : ''}`}
                    style={{ height: 24 }}
                    onClick={() => setDraft({ ...draft, chat_cli: c.id })}
                  >
                    <AgentIcon id={c.id} size={13} />
                    {agentDisplayName(c.id, c.name)}
                  </button>
                ))}
              </div>
            </div>
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>模型与思考强度</span>
              <button type="button" className="pill-btn secondary compact" onClick={() => setPickerOpen(true)}>
                {draft.chat_cli_model || '默认模型'}
                {draft.chat_cli_effort ? ` (${draft.chat_cli_effort})` : ''}
              </button>
            </div>
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>CLI 失败时自动降级到 API</span>
              <MonochromeSwitch
                checked={Boolean(draft.chat_cli_fallback_api)}
                onChange={(on) => setDraft({ ...draft, chat_cli_fallback_api: on })}
              />
            </div>
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>重置 CLI 大脑会话</span>
              <button
                type="button"
                className="pill-btn secondary compact"
                onClick={async () => {
                  await api.resetBotBrain(server.config.id, botId)
                  setStatusMsg('已重置大脑会话')
                }}
              >
                <RotateCcw size={12} /> 重置会话
              </button>
            </div>
          </>
        ) : (
          <>
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>聊天模型</span>
              <select
                className="select-input"
                style={{ width: 260 }}
                value={`${draft.default_provider_id ?? ''}|${draft.model ?? ''}`}
                onChange={(e) => {
                  const [pid, ...rest] = e.target.value.split('|')
                  setDraft({ ...draft, default_provider_id: pid, model: rest.join('|') })
                }}
              >
                <option value="|">未指定</option>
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
            <div className="form-row">
              <span style={{ fontSize: 12.5 }}>后台任务模型</span>
              <select
                className="select-input"
                style={{ width: 260 }}
                value={`${draft.agent_provider_id ?? ''}|${draft.agent_model ?? ''}`}
                onChange={(e) => {
                  const [pid, ...rest] = e.target.value.split('|')
                  setDraft({ ...draft, agent_provider_id: pid, agent_model: rest.join('|') })
                }}
              >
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
        )}
      </div>

      {/* Sticky Save Footer */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: 8,
          paddingTop: 8,
          borderTop: '1px solid var(--line)'
        }}
      >
        <Lock size={12} style={{ color: 'var(--fg4)' }} />
        <span style={{ fontSize: 12, color: statusMsg ? 'var(--ok)' : dirty ? 'var(--warn)' : 'var(--fg4)', flex: 1 }}>
          {statusMsg || (dirty ? '有未保存的改动' : '密钥加密保存于宿主机，客户端不落地明文')}
        </span>
        {dirty ? (
          <button
            type="button"
            className="pill-btn quiet"
            onClick={() => original && setDraft(structuredClone(original))}
          >
            还原
          </button>
        ) : null}
        <button type="button" className="pill-btn primary" disabled={!dirty || saving} onClick={() => void saveAll()}>
          {saving ? <Spinner size={12} /> : null}
          保存设置
        </button>
      </div>

      {pickerOpen ? (
        <div className="modal-backdrop" onClick={() => setPickerOpen(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <ModelEffortPicker
              agentId={chatCli}
              models={brainCLIs.find((c) => c.id === chatCli)?.models ?? server.agyStatus?.models ?? []}
              currentModel={draft.chat_cli_model ?? ''}
              currentEffort={draft.chat_cli_effort ?? ''}
              onCancel={() => setPickerOpen(false)}
              onApply={(model, effort) => {
                setDraft({ ...draft, chat_cli_model: model, chat_cli_effort: effort })
                setPickerOpen(false)
              }}
            />
          </div>
        </div>
      ) : null}
    </div>
  )
}

function ChannelEditor({
  serverId,
  botId,
  channel,
  onChange,
  onDelete,
  onBack
}: {
  serverId: string
  botId: string
  channel: APIChannel
  onChange: (c: APIChannel) => void
  onDelete: () => void
  onBack: () => void
}) {
  const [showKey, setShowKey] = useState(false)
  const [manualModel, setManualModel] = useState('')
  const [testModel, setTestModel] = useState((channel.models ?? [])[0] ?? '')
  const [probing, setProbing] = useState(false)
  const [testing, setTesting] = useState(false)
  const [probeMsg, setProbeMsg] = useState<string | null>(null)

  const probeModels = async () => {
    setProbing(true)
    setProbeMsg(null)
    try {
      const res = await api.probeChannelModels(serverId, 'local', botId, {
        provider_id: channel.id,
        base_url: channel.base_url,
        api_key: channel.api_key || undefined
      })
      const fetched = Array.isArray(res.models) ? res.models : []
      const merged = Array.from(new Set([...(channel.models ?? []), ...fetched]))
      onChange({ ...channel, models: merged })
      if (!testModel && merged[0]) setTestModel(merged[0])
      setProbeMsg(`拉取成功，共 ${fetched.length} 个模型`)
    } catch (e) {
      setProbeMsg(e instanceof Error ? e.message : String(e))
    } finally {
      setProbing(false)
    }
  }

  const testConn = async () => {
    setTesting(true)
    setProbeMsg(null)
    try {
      const res = await api.testChannel(serverId, 'local', botId, {
        provider_id: channel.id,
        base_url: channel.base_url,
        api_key: channel.api_key || undefined,
        model: testModel || (channel.models ?? [])[0]
      })
      setProbeMsg(`连接成功${res.latency_ms ? ` · 延迟 ${res.latency_ms} ms` : ''}`)
    } catch (e) {
      setProbeMsg(`测试失败：${e instanceof Error ? e.message : String(e)}`)
    } finally {
      setTesting(false)
    }
  }

  const models = channel.models ?? []
  const hidden = new Set(channel.hidden_models ?? [])

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
        <button type="button" className="pill-btn quiet compact" onClick={onBack}>
          <ArrowLeft size={13} /> 返回渠道列表
        </button>
        <button
          type="button"
          className="pill-btn danger compact"
          onClick={() => {
            if (window.confirm(`确定移除渠道「${channel.name}」吗？`)) onDelete()
          }}
        >
          <Trash2 size={12} /> 移除渠道
        </button>
      </div>

      <div className="form-group">
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>启用此渠道</span>
          <MonochromeSwitch checked={channel.enabled} onChange={(on) => onChange({ ...channel, enabled: on })} />
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>渠道名称</span>
          <input
            className="text-input"
            style={{ width: 280 }}
            value={channel.name}
            onChange={(e) => onChange({ ...channel, name: e.target.value })}
          />
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>Base URL</span>
          <input
            className="text-input mono"
            style={{ width: 280 }}
            value={channel.base_url}
            onChange={(e) => onChange({ ...channel, base_url: e.target.value })}
            placeholder="https://api.openai.com/v1"
          />
        </div>
        <div className="form-row">
          <span style={{ fontSize: 12.5 }}>需要 API Key</span>
          <MonochromeSwitch
            checked={channel.auth_required}
            onChange={(on) => onChange({ ...channel, auth_required: on })}
          />
        </div>
        {channel.auth_required ? (
          <div className="form-row">
            <span style={{ fontSize: 12.5 }}>API Key</span>
            <div style={{ display: 'flex', gap: 6, width: 280 }}>
              <input
                type={showKey ? 'text' : 'password'}
                className="text-input mono"
                value={channel.api_key ?? ''}
                onChange={(e) => onChange({ ...channel, api_key: e.target.value })}
                placeholder={channel.has_api_key ? '已保存（留空保持不变）' : 'sk-...'}
              />
              <button type="button" className="icon-btn" onClick={() => setShowKey((v) => !v)}>
                {showKey ? <EyeOff size={14} /> : <Eye size={14} />}
              </button>
            </div>
          </div>
        ) : null}
      </div>

      {probeMsg ? <div className="banner info" style={{ marginBottom: 0 }}>{probeMsg}</div> : null}

      <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
        <button type="button" className="pill-btn secondary" disabled={probing} onClick={() => void probeModels()}>
          {probing ? <Spinner size={12} /> : <RefreshCw size={12} />} 拉取模型
        </button>
        <select
          className="select-input"
          style={{ width: 180, padding: '4px 8px' }}
          value={testModel}
          onChange={(e) => setTestModel(e.target.value)}
        >
          {models.map((m) => (
            <option key={m} value={m}>
              {m}
            </option>
          ))}
        </select>
        <button type="button" className="pill-btn secondary" disabled={testing || models.length === 0} onClick={() => void testConn()}>
          {testing ? <Spinner size={12} /> : <Zap size={12} />} 测试连接
        </button>
      </div>

      {/* Model list + manual add */}
      <div className="card-box" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
        <div style={{ display: 'flex', gap: 6 }}>
          <input
            className="text-input mono"
            value={manualModel}
            onChange={(e) => setManualModel(e.target.value)}
            placeholder="手动添加模型 ID（例如 gpt-4o）"
            onKeyDown={(e) => {
              if (e.key === 'Enter' && manualModel.trim()) {
                e.preventDefault()
                const id = manualModel.trim()
                if (!models.includes(id)) onChange({ ...channel, models: [...models, id] })
                setManualModel('')
              }
            }}
          />
          <button
            type="button"
            className="pill-btn secondary"
            disabled={!manualModel.trim()}
            onClick={() => {
              const id = manualModel.trim()
              if (id && !models.includes(id)) onChange({ ...channel, models: [...models, id] })
              setManualModel('')
            }}
          >
            添加
          </button>
        </div>

        <div style={{ maxHeight: 180, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 4 }}>
          {models.map((m) => {
            const visible = !hidden.has(m)
            return (
              <div key={m} style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', padding: '3px 4px' }}>
                <span className="mono" style={{ fontSize: 12, opacity: visible ? 1 : 0.45 }}>
                  {m}
                </span>
                <MonochromeSwitch
                  checked={visible}
                  onChange={(on) => {
                    const nextHidden = new Set(hidden)
                    if (on) nextHidden.delete(m)
                    else nextHidden.add(m)
                    onChange({ ...channel, hidden_models: Array.from(nextHidden) })
                  }}
                />
              </div>
            )
          })}
        </div>
      </div>

      <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
        <button type="button" className="pill-btn primary" onClick={onBack}>
          完成（返回后点击保存）
        </button>
      </div>
    </div>
  )
}
