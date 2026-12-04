import React, { useEffect, useState } from 'react'
import { Check, Copy, Plus, Radar, Server } from 'lucide-react'
import { COMPATIBLE_SERVER_LABEL, evaluateServerCompatibility } from '@shared/version'
import { useApp } from '../core/appStore'
import { Spinner, WindowControls } from './UIPrimitives'

const INSTALL_CMD = 'curl -fsSL https://raw.githubusercontent.com/llc370219/frog-bot/main/scripts/install.sh | CHANNEL=beta bash'

export function FirstRunView() {
  const { detectedLocal, scanningLocal, localScanMessage, scanLocalNow, setModal, addServer } = useApp()
  const [connectingLocal, setConnectingLocal] = useState(false)
  const [copied, setCopied] = useState(false)
  const [err, setErr] = useState<string | null>(null)
  const [appVersion, setAppVersion] = useState('')

  useEffect(() => {
    void window.frog.windowControls.getAppVersion().then(setAppVersion)
  }, [])

  const localCompat = detectedLocal?.version ? evaluateServerCompatibility(detectedLocal.version) : null

  const connectLocal = async () => {
    if (!detectedLocal) return
    setConnectingLocal(true)
    setErr(null)
    try {
      const id = crypto.randomUUID()
      await addServer({
        id,
        name: '本机',
        url: detectedLocal.url,
        username: detectedLocal.username || 'admin',
        isLocalHost: true
      })
      if (detectedLocal.authRequired && !detectedLocal.authenticated) {
        setModal({ kind: 'login', serverId: id })
      }
    } catch (e) {
      setErr(e instanceof Error ? e.message : String(e))
    } finally {
      setConnectingLocal(false)
    }
  }

  return (
    <div className="first-run">
      <header className="topbar" style={{ background: 'var(--canvas)', borderBottomColor: 'transparent' }}>
        <div className="topbar-spacer" />
        <WindowControls />
      </header>

      <div className="first-run-center">
        <img
          src="frog-asset://app/frog.png"
          alt="Frog Bot"
          width={68}
          height={68}
          style={{ borderRadius: 8, border: '1px solid var(--line2)' }}
          draggable={false}
        />
        <div>
          <h1 style={{ margin: '0 0 8px', fontSize: 24, fontWeight: 600 }}>欢迎使用 Frog Bot</h1>
          <p style={{ margin: 0, color: 'var(--fg3)', fontSize: 15, lineHeight: 1.6 }}>
            连接你的本机或远程 Frog 宿主机，使用多 Bot 协同对话、Coding 工作台、定时日程与专属资料库。
          </p>
          <div className="mono" style={{ marginTop: 8, fontSize: 12, color: 'var(--fg4)' }}>
            客户端 v{appVersion || '0.1.15-beta.1'} · 适配服务端：{COMPATIBLE_SERVER_LABEL}
          </div>
        </div>

        {detectedLocal ? (
          <div
            className="card-box"
            style={{
              width: '100%',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 14,
              textAlign: 'left'
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
              <span className="status-dot online" />
              <div>
                <div style={{ fontWeight: 600, fontSize: 15 }}>发现本机 Frog Bot</div>
                <div className="mono" style={{ fontSize: 13, color: 'var(--fg3)' }}>
                  {detectedLocal.url}
                  {detectedLocal.version ? ` · ${detectedLocal.version}` : ''}
                  {localCompat ? ` · ${localCompat.label}` : ''}
                </div>
              </div>
            </div>
            <button type="button" className="pill-btn primary" disabled={connectingLocal} onClick={connectLocal}>
              {connectingLocal ? <Spinner size={14} /> : <Server size={15} />}
              立即接入
            </button>
          </div>
        ) : null}

        <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap', justifyContent: 'center' }}>
          <button type="button" className="pill-btn primary" style={{ height: 38, padding: '0 16px' }} onClick={() => setModal({ kind: 'addServer' })}>
            <Plus size={16} />
            添加主机 / 粘贴连接码…
          </button>
          <button
            type="button"
            className="pill-btn secondary"
            style={{ height: 38, padding: '0 16px' }}
            disabled={scanningLocal}
            onClick={() => void scanLocalNow(false)}
          >
            {scanningLocal ? <Spinner size={15} /> : <Radar size={16} />}
            扫描本机 Frog Bot
          </button>
        </div>

        {localScanMessage ? <div style={{ fontSize: 13.5, color: 'var(--fg3)' }}>{localScanMessage}</div> : null}
        {err ? <div className="banner danger" style={{ width: '100%' }}>{err}</div> : null}

        <div
          style={{
            marginTop: 14,
            width: '100%',
            background: 'var(--s2)',
            border: '1px solid var(--line)',
            borderRadius: 6,
            padding: '12px 14px',
            textAlign: 'left'
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
            <span style={{ fontSize: 13, color: 'var(--fg3)' }}>Linux / macOS 一键部署 Beta 服务端</span>
            <button
              type="button"
              className="pill-btn quiet compact"
              onClick={() => {
                void navigator.clipboard.writeText(INSTALL_CMD)
                setCopied(true)
                setTimeout(() => setCopied(false), 1600)
              }}
            >
              {copied ? <Check size={14} /> : <Copy size={14} />}
              {copied ? '已复制' : '复制'}
            </button>
          </div>
          <code className="selectable" style={{ fontSize: 13, color: 'var(--fg2)', wordBreak: 'break-all' }}>
            {INSTALL_CMD}
          </code>
        </div>
      </div>
    </div>
  )
}
