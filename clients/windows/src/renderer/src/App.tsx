import React, { useState } from 'react'
import { AppProvider, useApp } from './core/appStore'
import { BotWorkspace } from './components/BotWorkspace'
import { CLIAuthModal, ProxyGatewayModal } from './components/CLIAndProxyModals'
import { CodingWorkspace } from './components/CodingWorkspace'
import { FirstRunView } from './components/FirstRun'
import { BotEditorModal, FolderPickerModal, ServerModal } from './components/Modals'
import { RightBotPanel } from './components/RightBotPanel'
import { RightCodingPanel } from './components/RightCodingPanel'
import { SettingsModal } from './components/SettingsModal'
import { Sidebar } from './components/Sidebar'
import { Spinner } from './components/UIPrimitives'

export function App() {
  return (
    <AppProvider>
      <RootShell />
    </AppProvider>
  )
}

function RootShell() {
  const {
    loaded,
    servers,
    prefs,
    resolvedTheme,
    workspaceMode,
    modal,
    setModal,
    updatePrefs
  } = useApp()

  const [draggingLeft, setDraggingLeft] = useState(false)
  const [draggingRight, setDraggingRight] = useState(false)

  const startResizeLeft = (e: React.MouseEvent) => {
    e.preventDefault()
    setDraggingLeft(true)
    const onMove = (ev: MouseEvent) => {
      const next = Math.max(260, Math.min(420, ev.clientX))
      updatePrefs({ leftWidth: next })
    }
    const onUp = () => {
      setDraggingLeft(false)
      window.removeEventListener('mousemove', onMove)
      window.removeEventListener('mouseup', onUp)
    }
    window.addEventListener('mousemove', onMove)
    window.addEventListener('mouseup', onUp)
  }

  const startResizeRight = (e: React.MouseEvent) => {
    e.preventDefault()
    setDraggingRight(true)
    const onMove = (ev: MouseEvent) => {
      const next = Math.max(320, Math.min(500, window.innerWidth - ev.clientX))
      updatePrefs({ rightWidth: next })
    }
    const onUp = () => {
      setDraggingRight(false)
      window.removeEventListener('mousemove', onMove)
      window.removeEventListener('mouseup', onUp)
    }
    window.addEventListener('mousemove', onMove)
    window.addEventListener('mouseup', onUp)
  }

  return (
    <div className="shell" data-theme={resolvedTheme}>
      {!loaded ? (
        <div style={{ flex: 1, display: 'grid', placeItems: 'center' }}>
          <Spinner size={22} />
        </div>
      ) : servers.length === 0 ? (
        <FirstRunView />
      ) : (
        <>
          {prefs.leftSidebarVisible ? (
            <>
              <Sidebar />
              <div
                className={`split-handle-v ${draggingLeft ? 'is-dragging' : ''}`}
                onMouseDown={startResizeLeft}
              />
            </>
          ) : null}

          {workspaceMode === 'bot' ? <BotWorkspace /> : <CodingWorkspace />}

          {prefs.rightSidebarVisible ? (
            <>
              <div
                className={`split-handle-v ${draggingRight ? 'is-dragging' : ''}`}
                onMouseDown={startResizeRight}
              />
              {workspaceMode === 'bot' ? <RightBotPanel /> : <RightCodingPanel />}
            </>
          ) : null}
        </>
      )}

      {/* Global Modals */}
      {modal?.kind === 'addServer' ? <ServerModal mode="add" onClose={() => setModal(null)} /> : null}
      {modal?.kind === 'login' ? (
        <ServerModal mode="login" serverId={modal.serverId} onClose={() => setModal(null)} />
      ) : null}
      {modal?.kind === 'editServer' ? (
        <ServerModal mode="edit" serverId={modal.serverId} onClose={() => setModal(null)} />
      ) : null}
      {modal?.kind === 'newBot' ? (
        <BotEditorModal mode="create" serverId={modal.serverId} device={modal.device} onClose={() => setModal(null)} />
      ) : null}
      {modal?.kind === 'editBot' ? (
        <BotEditorModal
          mode="edit"
          serverId={modal.ref.server}
          device={modal.ref.device}
          botRef={modal.ref}
          onClose={() => setModal(null)}
        />
      ) : null}
      {modal?.kind === 'cliAuth' ? <CLIAuthModal serverId={modal.serverId} onClose={() => setModal(null)} /> : null}
      {modal?.kind === 'proxyGateway' ? (
        <ProxyGatewayModal serverId={modal.serverId} onClose={() => setModal(null)} />
      ) : null}
      {modal?.kind === 'newProject' ? (
        <FolderPickerModal serverId={modal.serverId} onClose={() => setModal(null)} />
      ) : null}
      {modal?.kind === 'settings' ? (
        <SettingsModal
          initialServerId={modal.serverId}
          initialSubTab={modal.tab}
          onClose={() => setModal(null)}
        />
      ) : null}
    </div>
  )
}
