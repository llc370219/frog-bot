import React, { useEffect, useMemo, useState } from 'react'
import { ChevronDown, ChevronUp, RefreshCw, RotateCcw, SlidersHorizontal } from 'lucide-react'
import type {
  APISettings,
  BotProfile,
  BotRef,
  BotWorkspaceConfig,
  RoutesPayload
} from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import { agentDisplayName, EFFORT_LABELS, type CodingEffortLevel } from '../core/format'
import { ModelEffortPicker } from './ModelEffortPicker'
import { AgentIcon, BotAvatar, MonochromeSwitch, Spinner } from './UIPrimitives'

const PERM_MODES = [
  { id: 'edits', label: 'Edits' },
  { id: 'full', label: 'Full' },
  { id: 'ask', label: 'Ask' },
  { id: 'plan', label: 'Plan' },
  { id: 'auto', label: 'Auto' }
]

export function BotAgentControlPopover({
  anchorRect,
  server,
  botRef,
  bot,
  onClose
}: {
  anchorRect: DOMRect
  server: ServerRuntime
  botRef: BotRef
  bot: BotProfile
  onClose: () => void
}) {
  const { setModal, refreshWorkspaceConfigs, refreshCodingStore } = useApp()
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [settings, setSettings] = useState<APISettings | null>(null)
  const [wsConfig, setWsConfig] = useState<BotWorkspaceConfig | null>(null)
  const [showAllAgents, setShowAllAgents] = useState(false)
  const [pickerTarget, setPickerTarget] = useState<
    | null
    | { kind: 'brain'; agentId: string }
    | { kind: 'agent'; agentId: string }
  >(null)

  const load = async () => {
    setLoading(true)
    setError(null)
    try {
      const [st, wc] = await Promise.all([
        api.getBotSettings(botRef.server, botRef.device, botRef.bot),
        api.getWorkspaceConfig(botRef.server, botRef.device, botRef.bot).catch(() => ({
          thinking_enabled: true,
          agents: [],
          linked_projects: [],
          linked_bots: []
        }))
      ])
      setSettings(st)
      setWsConfig(wc)
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
    if (!server.agyStatus) {
      void refreshCodingStore(server.config.id)
    }
  }, [botRef.server, botRef.device, botRef.bot])

  const installedAgents = useMemo(
    () => (server.agyStatus?.agents ?? []).filter((a) => a.installed),
    [server.agyStatus?.agents]
  )
  const brainCLIs = useMemo(
    () => installedAgents.filter((a) => a.id === 'agy' || a.id === 'claude'),
    [installedAgents]
  )

  const saveRoutes = async (patch: Partial<RoutesPayload>) => {
    if (!settings) return
    setSaving(true)
    setError(null)
    try {
      const payload: RoutesPayload = {
        default_provider_id: settings.default_provider_id ?? '',
        model: settings.model ?? '',
        agent_provider_id: settings.agent_provider_id ?? '',
        agent_model: settings.agent_model ?? '',
        chat_engine: settings.chat_engine ?? 'api',
        chat_cli: settings.chat_cli ?? 'agy',
        chat_cli_model: settings.chat_cli_model ?? '',
        chat_cli_effort: settings.chat_cli_effort ?? '',
        chat_cli_fallback_api: Boolean(settings.chat_cli_fallback_api),
        ...patch
      }
      const next = await api.saveBotRoutes(botRef.server, botRef.device, botRef.bot, payload)
      setSettings(next)
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  const saveWs = async (next: BotWorkspaceConfig) => {
    setWsConfig(next)
    setSaving(true)
    setError(null)
    try {
      const saved = await api.saveWorkspaceConfig(botRef.server, botRef.device, botRef.bot, next)
      setWsConfig(saved)
      void refreshWorkspaceConfigs(server.config.id)
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    } finally {
      setSaving(false)
    }
  }

  const otherBots = useMemo(() => {
    const out: { key: string; bot: BotProfile; deviceName: string; online: boolean }[] = []
    for (const dev of server.devices) {
      for (const b of dev.bots) {
        if (dev.id === botRef.device && b.id === botRef.bot) continue
        const key = dev.id === 'local' ? b.id : `${dev.id}/${b.id}`
        out.push({ key, bot: b, deviceName: dev.name, online: dev.online })
      }
    }
    return out
  }, [botRef.bot, botRef.device, server.devices])

  const visibleAgents = showAllAgents ? installedAgents : installedAgents.slice(0, 6)
  const chatEngine = (settings?.chat_engine || 'api').toLowerCase()
  const chatCli = settings?.chat_cli || brainCLIs[0]?.id || 'agy'

  const getModelsForAgent = (agentId: string) => {
    const a = installedAgents.find((x) => x.id === agentId)
    return a?.models ?? server.agyStatus?.models ?? []
  }

  return (
    <>
      <div style={{ position: 'fixed', inset: 0, zIndex: 199 }} onClick={onClose} />
      <div
        className="popover-panel"
        style={{
          right: Math.max(12, window.innerWidth - anchorRect.right),
          top: anchorRect.bottom + 6,
          width: 382,
          maxHeight: 520,
          display: 'flex',
          flexDirection: 'column'
        }}
      >
        {/* Header */}
        <div
          style={{
            padding: '10px 12px',
            borderBottom: '1px solid var(--line)',
            display: 'flex',
            alignItems: 'center',
            gap: 9
          }}
        >
          <BotAvatar profile={bot} size={26} />
          <div style={{ flex: 1, minWidth: 0 }}>
            <div style={{ fontWeight: 600, fontSize: 13 }}>{bot.name}</div>
            <div style={{ fontSize: 11, color: 'var(--fg3)' }}>Bot 设置与可用 Agent</div>
          </div>
          {saving ? <Spinner size={13} /> : null}
          <button type="button" className="icon-btn" onClick={() => void load()} title="刷新">
            <RefreshCw size={13} />
          </button>
        </div>

        {pickerTarget ? (
          <ModelEffortPicker
            agentId={pickerTarget.agentId}
            models={getModelsForAgent(pickerTarget.agentId)}
            currentModel={
              pickerTarget.kind === 'brain'
                ? settings?.chat_cli_model ?? ''
                : wsConfig?.agents.find((a) => a.id === pickerTarget.agentId)?.model ?? ''
            }
            currentEffort={
              pickerTarget.kind === 'brain'
                ? settings?.chat_cli_effort ?? ''
                : wsConfig?.agents.find((a) => a.id === pickerTarget.agentId)?.effort ?? ''
            }
            onCancel={() => setPickerTarget(null)}
            onApply={(model, effort) => {
              const target = pickerTarget
              setPickerTarget(null)
              if (target.kind === 'brain') {
                void saveRoutes({ chat_cli_model: model, chat_cli_effort: effort })
              } else if (wsConfig) {
                const exists = wsConfig.agents.some((a) => a.id === target.agentId)
                const nextAgents = exists
                  ? wsConfig.agents.map((a) => (a.id === target.agentId ? { ...a, model, effort } : a))
                  : [...wsConfig.agents, { id: target.agentId, enabled: true, permission: 'edits', model, effort }]
                void saveWs({ ...wsConfig, agents: nextAgents })
              }
            }}
          />
        ) : (
          <div style={{ flex: 1, overflowY: 'auto', padding: 12, display: 'flex', flexDirection: 'column', gap: 14 }}>
            {error ? <div className="banner danger" style={{ marginBottom: 0 }}>{error}</div> : null}
            {loading ? (
              <div style={{ padding: 24, display: 'grid', placeItems: 'center' }}>
                <Spinner size={18} />
              </div>
            ) : (
              <>
                {/* Section 0: Chat Brain (API / CLI) */}
                <div>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
                    <span style={{ fontSize: 12, fontWeight: 600, color: 'var(--fg2)' }}>Bot 大脑模式</span>
                    <div className="segmented">
                      <button
                        type="button"
                        className={chatEngine === 'api' ? 'is-on' : ''}
                        onClick={() => void saveRoutes({ chat_engine: 'api' })}
                      >
                        API
                      </button>
                      <button
                        type="button"
                        className={chatEngine === 'cli' ? 'is-on' : ''}
                        onClick={() => void saveRoutes({ chat_engine: 'cli', chat_cli: chatCli })}
                      >
                        CLI
                      </button>
                    </div>
                  </div>

                  {chatEngine === 'cli' ? (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                      <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                        {brainCLIs.map((cli) => (
                          <button
                            key={cli.id}
                            type="button"
                            className={`chip is-btn ${chatCli === cli.id ? 'is-on' : ''}`}
                            style={{ height: 26, padding: '0 9px' }}
                            onClick={() => void saveRoutes({ chat_cli: cli.id })}
                          >
                            <AgentIcon id={cli.id} size={14} />
                            {agentDisplayName(cli.id, cli.name)}
                          </button>
                        ))}
                        <button
                          type="button"
                          className="icon-btn"
                          style={{ marginLeft: 'auto' }}
                          title="重置 CLI 大脑会话"
                          onClick={() => void api.resetBotBrain(server.config.id, botRef.bot)}
                        >
                          <RotateCcw size={13} />
                        </button>
                      </div>

                      <button
                        type="button"
                        className="pill-btn secondary"
                        style={{ justifyContent: 'space-between', width: '100%' }}
                        onClick={() => setPickerTarget({ kind: 'brain', agentId: chatCli })}
                      >
                        <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>
                          {settings?.chat_cli_model || '默认模型'}
                        </span>
                        <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
                          {settings?.chat_cli_effort ? (
                            <span
                              className="chip"
                              style={{
                                height: 18,
                                fontSize: 10.5,
                                color: EFFORT_LABELS[settings.chat_cli_effort as CodingEffortLevel]?.color
                              }}
                            >
                              {EFFORT_LABELS[settings.chat_cli_effort as CodingEffortLevel]?.short ?? settings.chat_cli_effort}
                            </span>
                          ) : null}
                          <ChevronDown size={13} />
                        </span>
                      </button>
                    </div>
                  ) : (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                      <select
                        className="select-input"
                        value={`${settings?.default_provider_id ?? ''}|${settings?.model ?? ''}`}
                        onChange={(e) => {
                          const [pid, ...rest] = e.target.value.split('|')
                          void saveRoutes({ default_provider_id: pid, model: rest.join('|') })
                        }}
                      >
                        <option value="|">默认模型</option>
                        {(settings?.providers ?? [])
                          .filter((p) => p.enabled)
                          .map((p) => {
                            const hidden = new Set(p.hidden_models ?? [])
                            const models = (p.models ?? []).filter((m) => !hidden.has(m))
                            return (
                              <optgroup key={p.id} label={p.name}>
                                {models.map((m) => (
                                  <option key={`${p.id}|${m}`} value={`${p.id}|${m}`}>
                                    {m}
                                  </option>
                                ))}
                              </optgroup>
                            )
                          })}
                      </select>
                      <button
                        type="button"
                        className="pill-btn quiet compact"
                        style={{ alignSelf: 'flex-start' }}
                        onClick={() => {
                          onClose()
                          setModal({ kind: 'settings', serverId: server.config.id, tab: 'channels' })
                        }}
                      >
                        编辑 Bot 和任务模型…
                      </button>
                    </div>
                  )}
                </div>

                {/* Section 1: Available Coding CLI Agents */}
                <div style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
                    <span style={{ fontSize: 12, fontWeight: 600, color: 'var(--fg2)' }}>可用 Agent</span>
                    {installedAgents.length > 6 ? (
                      <button
                        type="button"
                        className="pill-btn quiet compact"
                        onClick={() => setShowAllAgents((v) => !v)}
                      >
                        {showAllAgents ? (
                          <>
                            收起 <ChevronUp size={12} />
                          </>
                        ) : (
                          <>
                            全部 {installedAgents.length} <ChevronDown size={12} />
                          </>
                        )}
                      </button>
                    ) : null}
                  </div>

                  {installedAgents.length === 0 ? (
                    <div style={{ fontSize: 12, color: 'var(--fg4)' }}>宿主机尚未检测到已安装的 Coding CLI</div>
                  ) : (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                      {visibleAgents.map((ag) => {
                        const cfg = wsConfig?.agents.find((x) => x.id === ag.id)
                        const enabled = Boolean(cfg?.enabled)
                        return (
                          <div
                            key={ag.id}
                            style={{
                              background: 'var(--s2)',
                              border: '1px solid var(--line)',
                              borderRadius: 9,
                              padding: '7px 9px',
                              display: 'flex',
                              flexDirection: 'column',
                              gap: 7
                            }}
                          >
                            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                              <AgentIcon id={ag.id} size={20} />
                              <span style={{ flex: 1, fontSize: 12.5, fontWeight: 500 }}>
                                {agentDisplayName(ag.id, ag.name)}
                              </span>
                              <MonochromeSwitch
                                checked={enabled}
                                onChange={(on) => {
                                  if (!wsConfig) return
                                  const exists = wsConfig.agents.some((x) => x.id === ag.id)
                                  const nextAgents = exists
                                    ? wsConfig.agents.map((x) => (x.id === ag.id ? { ...x, enabled: on } : x))
                                    : [...wsConfig.agents, { id: ag.id, enabled: on, permission: 'edits' }]
                                  void saveWs({ ...wsConfig, agents: nextAgents })
                                }}
                              />
                            </div>

                            {enabled ? (
                              <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                                <select
                                  className="select-input"
                                  style={{ width: 92, padding: '3px 6px', fontSize: 11.5 }}
                                  value={cfg?.permission || 'edits'}
                                  onChange={(e) => {
                                    if (!wsConfig) return
                                    const nextAgents = wsConfig.agents.map((x) =>
                                      x.id === ag.id ? { ...x, permission: e.target.value } : x
                                    )
                                    void saveWs({ ...wsConfig, agents: nextAgents })
                                  }}
                                >
                                  {PERM_MODES.map((m) => (
                                    <option key={m.id} value={m.id}>
                                      {m.label}
                                    </option>
                                  ))}
                                </select>

                                <button
                                  type="button"
                                  className="pill-btn secondary compact"
                                  style={{ flex: 1, justifyContent: 'space-between', minWidth: 0 }}
                                  onClick={() => setPickerTarget({ kind: 'agent', agentId: ag.id })}
                                >
                                  <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>
                                    {cfg?.model || '默认模型'}
                                  </span>
                                  {cfg?.effort ? (
                                    <span
                                      style={{
                                        fontSize: 10.5,
                                        color: EFFORT_LABELS[cfg.effort as CodingEffortLevel]?.color
                                      }}
                                    >
                                      {EFFORT_LABELS[cfg.effort as CodingEffortLevel]?.short ?? cfg.effort}
                                    </span>
                                  ) : null}
                                </button>
                              </div>
                            ) : null}
                          </div>
                        )
                      })}
                    </div>
                  )}
                </div>

                {/* Section 2: Linked Bots */}
                {otherBots.length > 0 ? (
                  <div style={{ borderTop: '1px solid var(--line)', paddingTop: 10 }}>
                    <div style={{ fontSize: 12, fontWeight: 600, color: 'var(--fg2)', marginBottom: 8 }}>Bot 互联</div>
                    <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                      {otherBots.map((ob) => {
                        const linked = wsConfig?.linked_bots.includes(ob.key) ?? false
                        return (
                          <div key={ob.key} style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                            <BotAvatar profile={ob.bot} size={22} dimmed={!ob.online} />
                            <span style={{ flex: 1, fontSize: 12.5, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                              {ob.bot.name}
                            </span>
                            {ob.deviceName && ob.key.includes('/') ? (
                              <span className="chip" style={{ height: 17, fontSize: 10 }}>
                                {ob.deviceName}
                              </span>
                            ) : null}
                            <MonochromeSwitch
                              checked={linked}
                              onChange={(on) => {
                                if (!wsConfig) return
                                const set = new Set(wsConfig.linked_bots)
                                if (on) set.add(ob.key)
                                else set.delete(ob.key)
                                void saveWs({ ...wsConfig, linked_bots: Array.from(set) })
                              }}
                            />
                          </div>
                        )
                      })}
                    </div>
                  </div>
                ) : null}
              </>
            )}
          </div>
        )}
      </div>
    </>
  )
}

export function BotAgentSummaryTrigger({
  server,
  botId,
  onClick,
  buttonRef
}: {
  server: ServerRuntime
  botId: string
  onClick: () => void
  buttonRef: React.RefObject<HTMLButtonElement | null>
}) {
  const cfg = server.workspaceConfigs[botId]
  const enabled = (cfg?.agents ?? []).filter((a) => a.enabled)
  const lead = enabled[0]

  return (
    <button
      ref={buttonRef}
      type="button"
      className="pill-btn quiet"
      style={{ height: 32, padding: '0 10px', fontSize: 13.5, fontWeight: 400, color: 'var(--fg2)' }}
      onClick={onClick}
      title="Bot 模型、工具与协作配置"
    >
      {lead ? (
        <>
          <AgentIcon id={lead.id} size={15} />
          <span>{agentDisplayName(lead.id)}</span>
          {enabled.length > 1 ? <span style={{ color: 'var(--fg3)' }}>+{enabled.length - 1}</span> : null}
        </>
      ) : (
        <>
          <SlidersHorizontal size={15} style={{ color: 'var(--fg3)' }} />
          <span>模型与工具</span>
        </>
      )}
      <ChevronDown size={13} style={{ color: 'var(--fg4)' }} />
    </button>
  )
}
