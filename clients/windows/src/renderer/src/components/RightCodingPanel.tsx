import React, { useEffect, useMemo, useState } from 'react'
import {
  Check,
  ChevronDown,
  ChevronRight,
  Copy,
  ExternalLink,
  File,
  FileCode,
  FileImage,
  FileJson,
  FileText,
  Folder,
  FolderOpen,
  FolderPlus,
  GitBranch,
  Link2,
  ListTree,
  Plus,
  RefreshCw,
  Search,
  Trash2,
  X
} from 'lucide-react'
import type { AgyFileEntry, AgyGitWorktree, AgyProject, RightCodingTab } from '@shared/types'
import { api } from '../core/api'
import { useApp, type ServerRuntime } from '../core/appStore'
import { formatFileSize } from '../core/format'
import { AgentIcon, BotAvatar, MonochromeSwitch, Spinner, WindowControls } from './UIPrimitives'

export function RightCodingPanel() {
  const {
    servers,
    activeServer,
    codingSelection,
    prefs,
    rightCodingTab,
    setRightCodingTab,
    setModal,
    refreshCodingStore
  } = useApp()

  const server = useMemo(
    () =>
      codingSelection
        ? servers.find((s) => s.config.id === codingSelection.server) ?? activeServer
        : activeServer,
    [activeServer, codingSelection, servers]
  )

  const [refreshTick, setRefreshTick] = useState(0)

  return (
    <aside className="inspector-col" style={{ width: prefs.rightWidth }}>
      <header className="topbar" style={{ gap: 6 }}>
        <div className="segmented" style={{ padding: 2 }}>
          {(
            [
              ['fileTree', '文件树', ListTree],
              ['projects', '项目列表', Folder]
            ] as [RightCodingTab, string, React.ElementType][]
          ).map(([id, label, Icon]) => (
            <button
              key={id}
              type="button"
              className={rightCodingTab === id ? 'is-on' : ''}
              style={{ padding: '0 9px', height: 28, fontSize: 13, gap: 5 }}
              onClick={() => setRightCodingTab(id)}
            >
              <Icon size={13} />
              {label}
            </button>
          ))}
        </div>

        <div className="topbar-spacer" />

        <WindowControls />
      </header>

      {!server ? (
        <div style={{ padding: 24, textAlign: 'center', color: 'var(--fg4)', fontSize: 12 }}>未选择服务器</div>
      ) : rightCodingTab === 'fileTree' ? (
        <FileTreeTab server={server} refreshTick={refreshTick} />
      ) : (
        <ProjectsListTab server={server} />
      )}
    </aside>
  )
}

function FileTreeTab({ server, refreshTick }: { server: ServerRuntime; refreshTick: number }) {
  const { codingSelection, setModal } = useApp()
  const [selectedProjId, setSelectedProjId] = useState(codingSelection?.projectID || server.projects[0]?.id || '')
  const [worktrees, setWorktrees] = useState<AgyGitWorktree[]>([])
  const [activeWorktreeRoot, setActiveWorktreeRoot] = useState<string>('')
  const [filter, setFilter] = useState('')
  const [rootEntries, setRootEntries] = useState<AgyFileEntry[]>([])
  const [childrenByDir, setChildrenByDir] = useState<Record<string, AgyFileEntry[]>>({})
  const [expandedDirs, setExpandedDirs] = useState<Record<string, boolean>>({})
  const [loadingRoot, setLoadingRoot] = useState(false)
  const [previewFile, setPreviewFile] = useState<{
    name: string
    relPath: string
    content?: string
    isBinary?: boolean
    loading: boolean
    error?: string
  } | null>(null)

  useEffect(() => {
    if (codingSelection?.projectID) {
      setSelectedProjId(codingSelection.projectID)
    } else if (!selectedProjId && server.projects[0]) {
      setSelectedProjId(server.projects[0].id)
    }
  }, [codingSelection?.projectID, server.projects])

  const currentProject = useMemo(
    () => server.projects.find((p) => p.id === selectedProjId) ?? null,
    [selectedProjId, server.projects]
  )

  useEffect(() => {
    setActiveWorktreeRoot('')
    setExpandedDirs({})
    setChildrenByDir({})
    if (!selectedProjId || server.status.kind !== 'online') return
    void api
      .getAgyWorktrees(server.config.id, {
        projectId: selectedProjId,
        path: currentProject?.path
      })
      .then((list) => setWorktrees(list))
      .catch(() => setWorktrees([]))
  }, [currentProject?.path, selectedProjId, server.config.id, server.status.kind, refreshTick])

  const loadRoot = async () => {
    if (!selectedProjId || server.status.kind !== 'online') return
    setLoadingRoot(true)
    try {
      const list = await api.listAgyFiles(server.config.id, {
        projectId: selectedProjId,
        root: activeWorktreeRoot || undefined
      })
      setRootEntries(sortFileEntries(list))
    } catch {
      setRootEntries([])
    } finally {
      setLoadingRoot(false)
    }
  }

  useEffect(() => {
    void loadRoot()
  }, [selectedProjId, activeWorktreeRoot, refreshTick, server.config.id, server.status.kind])

  const toggleDir = async (dirPath: string) => {
    const nextOpen = !expandedDirs[dirPath]
    setExpandedDirs((m) => ({ ...m, [dirPath]: nextOpen }))
    if (nextOpen && !childrenByDir[dirPath]) {
      try {
        const list = await api.listAgyFiles(server.config.id, {
          projectId: selectedProjId,
          dir: dirPath,
          root: activeWorktreeRoot || undefined
        })
        setChildrenByDir((m) => ({ ...m, [dirPath]: sortFileEntries(list) }))
      } catch {
        setChildrenByDir((m) => ({ ...m, [dirPath]: [] }))
      }
    }
  }

  const openFilePreview = async (entry: AgyFileEntry, relPath: string) => {
    setPreviewFile({ name: entry.name, relPath, loading: true })
    if ((entry.size ?? 0) > 1_000_000) {
      setPreviewFile({ name: entry.name, relPath, loading: false, error: '文件大于 1 MB，无法直接预览。' })
      return
    }
    try {
      const res = await api.readAgyFile(server.config.id, {
        projectId: selectedProjId,
        path: relPath,
        root: activeWorktreeRoot || undefined
      })
      const bytes = Uint8Array.from(atob(res.base64), (c) => c.charCodeAt(0))
      const hasNull = bytes.slice(0, 4096).some((b) => b === 0)
      if (hasNull) {
        setPreviewFile({ name: entry.name, relPath, loading: false, isBinary: true })
      } else {
        const text = new TextDecoder('utf-8', { fatal: false }).decode(bytes)
        setPreviewFile({ name: entry.name, relPath, loading: false, content: text })
      }
    } catch (e) {
      setPreviewFile({
        name: entry.name,
        relPath,
        loading: false,
        error: e instanceof Error ? e.message : String(e)
      })
    }
  }

  const renderTree = (entries: AgyFileEntry[], parentPath: string, depth: number) => {
    const q = filter.trim().toLowerCase()
    return entries
      .filter((e) => !q || e.is_dir || e.name.toLowerCase().includes(q))
      .map((entry) => {
        const rel = entry.path || (parentPath ? `${parentPath}/${entry.name}` : entry.name)
        const isOpen = Boolean(expandedDirs[rel])
        return (
          <React.Fragment key={rel}>
            <button
              type="button"
              className="tree-session-row"
              style={{ paddingLeft: 8 + depth * 13 }}
              onClick={() => (entry.is_dir ? void toggleDir(rel) : void openFilePreview(entry, rel))}
            >
              {entry.is_dir ? (
                <>
                  {isOpen ? <ChevronDown size={14} style={{ color: 'var(--fg4)' }} /> : <ChevronRight size={14} style={{ color: 'var(--fg4)' }} />}
                  {isOpen ? <FolderOpen size={15} style={{ color: 'var(--fg3)' }} /> : <Folder size={15} style={{ color: 'var(--fg3)' }} />}
                </>
              ) : (
                <>
                  <span style={{ width: 14 }} />
                  <FileKindIcon name={entry.name} />
                </>
              )}
              <span style={{ flex: 1, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', fontSize: 13.5 }}>
                {entry.name}
              </span>
              {entry.git_status ? (
                <span
                  className="mono"
                  style={{
                    fontSize: 12,
                    fontWeight: 700,
                    color:
                      entry.git_status === 'M'
                        ? 'var(--warn)'
                        : entry.git_status === 'D'
                          ? 'var(--danger)'
                          : 'var(--ok)'
                  }}
                >
                  {entry.git_status}
                </span>
              ) : !entry.is_dir && entry.size ? (
                <span style={{ fontSize: 11.5, color: 'var(--fg4)' }}>{formatFileSize(entry.size)}</span>
              ) : null}
            </button>
            {entry.is_dir && isOpen ? renderTree(childrenByDir[rel] ?? [], rel, depth + 1) : null}
          </React.Fragment>
        )
      })
  }

  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', padding: 10, gap: 8 }}>
      {/* Project switcher */}
      <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
        <select
          className="select-input"
          style={{ flex: 1, padding: '6px 9px', fontSize: 13.5 }}
          value={selectedProjId}
          onChange={(e) => {
            if (e.target.value === '__link__') {
              setModal({ kind: 'newProject', serverId: server.config.id })
            } else {
              setSelectedProjId(e.target.value)
            }
          }}
        >
          {server.projects.length === 0 ? <option value="">未关联项目</option> : null}
          {server.projects.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
          <option value="__link__">+ 关联项目文件夹…</option>
        </select>

        <button
          type="button"
          className="icon-btn"
          title="刷新文件树"
          onClick={() => void loadRoot()}
        >
          <RefreshCw size={15} />
        </button>

        <button
          type="button"
          className="icon-btn"
          title="关联项目文件夹…"
          disabled={server.status.kind !== 'online'}
          onClick={() => setModal({ kind: 'newProject', serverId: server.config.id })}
        >
          <FolderPlus size={15} />
        </button>

        {server.config.isLocalHost && currentProject ? (
          <button
            type="button"
            className="icon-btn"
            title="在资源管理器中打开"
            onClick={() => void window.frog.windowControls.showInFolder(activeWorktreeRoot || currentProject.path)}
          >
            <ExternalLink size={15} />
          </button>
        ) : null}
      </div>

      {/* Git Branch / Worktree Quick Strip */}
      {worktrees.length > 1 ? (
        <div style={{ display: 'flex', gap: 5, overflowX: 'auto', paddingBottom: 2 }}>
          {worktrees.map((wt) => {
            const active = activeWorktreeRoot ? activeWorktreeRoot === wt.path : wt.is_main
            return (
              <button
                key={wt.path}
                type="button"
                className={`chip is-btn mono ${active ? 'is-on' : ''}`}
                onClick={() => setActiveWorktreeRoot(wt.is_main ? '' : wt.path)}
              >
                <GitBranch size={10} />
                {wt.branch}
                {wt.changed_files ? <span>({wt.changed_files})</span> : null}
              </button>
            )
          })}
        </div>
      ) : currentProject?.branch || currentProject?.changed_files ? (
        <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
          {currentProject.branch ? (
            <span className="chip mono">
              <GitBranch size={10} /> {currentProject.branch}
            </span>
          ) : null}
          {currentProject.changed_files ? (
            <span className="chip is-warn">{currentProject.changed_files} 改动</span>
          ) : null}
        </div>
      ) : null}

      <div className="search-box">
        <Search size={15} />
        <input value={filter} onChange={(e) => setFilter(e.target.value)} placeholder="过滤文件名…" />
      </div>

      <div style={{ flex: 1, overflowY: 'auto' }}>
        {loadingRoot ? (
          <div style={{ padding: 24, display: 'grid', placeItems: 'center' }}>
            <Spinner size={18} />
          </div>
        ) : rootEntries.length === 0 ? (
          <div style={{ padding: 20, textAlign: 'center', color: 'var(--fg4)', fontSize: 13.5 }}>目录为空或未选择项目</div>
        ) : (
          renderTree(rootEntries, '', 0)
        )}
      </div>

      {/* File Preview Modal */}
      {previewFile ? (
        <div className="modal-backdrop" onClick={() => setPreviewFile(null)}>
          <div className="modal-card" style={{ width: 680, height: 520 }} onClick={(e) => e.stopPropagation()}>
            <div className="modal-head">
              <div style={{ minWidth: 0 }}>
                <div style={{ fontWeight: 600, fontSize: 13.5 }}>{previewFile.name}</div>
                <div className="mono" style={{ fontSize: 11, color: 'var(--fg3)' }}>
                  {previewFile.relPath}
                </div>
              </div>
              <div style={{ display: 'flex', gap: 6 }}>
                {previewFile.content ? (
                  <CopyQuickBtn text={previewFile.content} />
                ) : null}
                <button type="button" className="icon-btn" onClick={() => setPreviewFile(null)}>
                  <X size={15} />
                </button>
              </div>
            </div>
            <div className="modal-body" style={{ padding: 0, background: 'var(--code)' }}>
              {previewFile.loading ? (
                <div style={{ padding: 36, display: 'grid', placeItems: 'center' }}>
                  <Spinner size={18} />
                </div>
              ) : previewFile.error ? (
                <div style={{ padding: 24, color: 'var(--danger)' }}>{previewFile.error}</div>
              ) : previewFile.isBinary ? (
                <div style={{ padding: 24, color: 'var(--fg3)' }}>二进制文件，暂不支持文本预览。</div>
              ) : (
                <pre
                  className="selectable"
                  style={{
                    margin: 0,
                    padding: 14,
                    fontSize: 12,
                    lineHeight: 1.55,
                    whiteSpace: 'pre',
                    overflow: 'auto',
                    height: '100%'
                  }}
                >
                  {previewFile.content}
                </pre>
              )}
            </div>
          </div>
        </div>
      ) : null}
    </div>
  )
}

function CopyQuickBtn({ text }: { text: string }) {
  const [copied, setCopied] = useState(false)
  return (
    <button
      type="button"
      className="pill-btn secondary compact"
      onClick={() => {
        void navigator.clipboard.writeText(text)
        setCopied(true)
        setTimeout(() => setCopied(false), 1500)
      }}
    >
      {copied ? <Check size={12} /> : <Copy size={12} />}
      {copied ? '已复制' : '复制'}
    </button>
  )
}

function ProjectsListTab({ server }: { server: ServerRuntime }) {
  const { selectCoding, refreshCodingStore, refreshWorkspaceConfigs } = useApp()
  const [filter, setFilter] = useState<'all' | 'changed' | 'linked'>('all')
  const [search, setSearch] = useState('')
  const [linkingProjId, setLinkingProjId] = useState<string | null>(null)

  const localBots = useMemo(
    () => server.devices.find((d) => d.id === 'local')?.bots ?? [],
    [server.devices]
  )

  const getLinkedBotIds = (projId: string) => {
    const ids: string[] = []
    for (const [botId, cfg] of Object.entries(server.workspaceConfigs)) {
      if (cfg.linked_projects?.some((lp) => lp.project_id === projId)) {
        ids.push(botId)
      }
    }
    return ids
  }

  const toggleProjectBotLink = async (projId: string, botId: string, on: boolean) => {
    const cur = server.workspaceConfigs[botId] ?? {
      thinking_enabled: true,
      agents: [],
      linked_projects: [],
      linked_bots: []
    }
    const nextProjects = on
      ? [...cur.linked_projects.filter((lp) => lp.project_id !== projId), { project_id: projId, writable: true }]
      : cur.linked_projects.filter((lp) => lp.project_id !== projId)
    await api.saveWorkspaceConfig(server.config.id, 'local', botId, {
      ...cur,
      linked_projects: nextProjects
    })
    await refreshWorkspaceConfigs(server.config.id)
  }

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase()
    return server.projects.filter((p) => {
      if (filter === 'changed' && !(p.changed_files && p.changed_files > 0)) return false
      if (filter === 'linked' && getLinkedBotIds(p.id).length === 0) return false
      if (q && !`${p.name} ${p.path} ${p.branch ?? ''}`.toLowerCase().includes(q)) return false
      return true
    })
  }, [filter, search, server.projects, server.workspaceConfigs])

  return (
    <div style={{ flex: 1, minHeight: 0, display: 'flex', flexDirection: 'column', padding: 10, gap: 8 }}>
      <div className="segmented" style={{ width: '100%' }}>
        {(
          [
            ['all', '全部'],
            ['changed', '有改动'],
            ['linked', '已关联 Bot']
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            style={{ flex: 1 }}
            className={filter === id ? 'is-on' : ''}
            onClick={() => setFilter(id)}
          >
            {label}
          </button>
        ))}
      </div>

      <div className="search-box">
        <Search size={15} />
        <input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="搜索项目名、路径或分支…" />
      </div>

      <div style={{ flex: 1, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 10 }}>
        {filtered.length === 0 ? (
          <div style={{ padding: 24, textAlign: 'center', color: 'var(--fg4)', fontSize: 13.5 }}>暂无匹配的项目</div>
        ) : (
          filtered.map((p: AgyProject) => {
            const sessions = server.codingSessions.filter((s) => s.project_id === p.id)
            const busy = sessions.some((s) => s.busy)
            const agents = Array.from(new Set(sessions.map((s) => s.agent).filter(Boolean) as string[]))
            const linkedIds = getLinkedBotIds(p.id)
            const isLinking = linkingProjId === p.id

            return (
              <div key={p.id} className="card-box" style={{ padding: '12px 13px', display: 'flex', flexDirection: 'column', gap: 8 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Folder size={16} style={{ color: 'var(--fg3)', flex: 'none' }} />
                  {busy ? <span className="status-dot online" /> : null}
                  <strong style={{ fontSize: 14, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', flex: 1 }}>
                    {p.name}
                  </strong>
                  {p.branch ? (
                    <span className="chip mono" style={{ height: 22, fontSize: 12 }}>
                      {p.branch}
                    </span>
                  ) : null}
                  {p.changed_files ? (
                    <span className="chip is-warn" style={{ height: 22, fontSize: 12 }}>
                      {p.changed_files} 改动
                    </span>
                  ) : null}
                </div>

                <div className="mono" style={{ fontSize: 12, color: 'var(--fg4)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {p.path}
                </div>

                <div style={{ display: 'flex', alignItems: 'center', gap: 6, marginTop: 2 }}>
                  {agents.slice(0, 4).map((ag) => (
                    <AgentIcon key={ag} id={ag} size={17} />
                  ))}
                  <span style={{ fontSize: 12.5, color: 'var(--fg4)' }}>{sessions.length} 会话</span>
                  <div style={{ flex: 1 }} />
                  <button
                    type="button"
                    className="pill-btn quiet compact"
                    title="管理关联 Bot"
                    onClick={() => setLinkingProjId(isLinking ? null : p.id)}
                  >
                    <Link2 size={13} />
                    {linkedIds.length > 0 ? `${linkedIds.length} Bot` : '关联 Bot'}
                  </button>
                  <button
                    type="button"
                    className="pill-btn secondary compact"
                    onClick={async () => {
                      const res = await api.createAgySession(
                        server.config.id,
                        p.id,
                        server.agyStatus?.default_agent,
                        server.agyStatus?.default_mode,
                        server.agyStatus?.default_model
                      )
                      await refreshCodingStore(server.config.id)
                      if (res.session) {
                        selectCoding({
                          server: server.config.id,
                          projectID: p.id,
                          sessionID: res.session.id,
                          title: res.session.title || '新对话'
                        })
                      }
                    }}
                  >
                    <Plus size={13} /> 对话
                  </button>
                  <button
                    type="button"
                    className="icon-btn"
                    style={{ width: 28, height: 28 }}
                    title="移除项目关联"
                    onClick={async () => {
                      if (!window.confirm(`确定移除项目关联「${p.name}」吗？（不会删除本地文件）`)) return
                      await api.deleteAgyProject(server.config.id, p.id, false)
                      await refreshCodingStore(server.config.id)
                    }}
                  >
                    <Trash2 size={14} style={{ color: 'var(--danger)' }} />
                  </button>
                </div>

                {isLinking ? (
                  <div
                    style={{
                      borderTop: '1px solid var(--line)',
                      paddingTop: 10,
                      marginTop: 4,
                      display: 'flex',
                      flexDirection: 'column',
                      gap: 8
                    }}
                  >
                    <div style={{ fontSize: 12.5, color: 'var(--fg3)' }}>允许以下本机 Bot 访问此项目：</div>
                    {localBots.map((b) => (
                      <div key={b.id} style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                        <BotAvatar profile={b} size={22} />
                        <span style={{ flex: 1, fontSize: 13.5 }}>{b.name}</span>
                        <MonochromeSwitch
                          checked={linkedIds.includes(b.id)}
                          onChange={(on) => void toggleProjectBotLink(p.id, b.id, on)}
                        />
                      </div>
                    ))}
                  </div>
                ) : null}
              </div>
            )
          })
        )}
      </div>
    </div>
  )
}

function sortFileEntries(list: AgyFileEntry[]): AgyFileEntry[] {
  return [...list].sort((a, b) => {
    if (a.is_dir !== b.is_dir) return a.is_dir ? -1 : 1
    return a.name.localeCompare(b.name)
  })
}

function FileKindIcon({ name }: { name: string }) {
  const lower = name.toLowerCase()
  if (/\.(png|jpe?g|gif|webp|svg)$/.test(lower)) return <FileImage size={15} style={{ color: 'var(--fg3)' }} />
  if (/\.(json|yaml|yml|toml)$/.test(lower)) return <FileJson size={15} style={{ color: 'var(--fg3)' }} />
  if (/\.(ts|tsx|js|jsx|go|swift|rs|py|cs|c|cpp|h|sh|ps1)$/.test(lower))
    return <FileCode size={15} style={{ color: 'var(--fg3)' }} />
  if (/\.(md|txt|log)$/.test(lower)) return <FileText size={15} style={{ color: 'var(--fg3)' }} />
  return <File size={15} style={{ color: 'var(--fg4)' }} />
}
