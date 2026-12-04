// Shared domain & wire-protocol types for Frog Bot Windows Client
// Wire field names match the Go backend and macOS client verbatim.

export type ServerStatus =
  | { kind: 'connecting' }
  | { kind: 'online' }
  | { kind: 'needsLogin' }
  | { kind: 'offline'; error: string }

export interface ServerConfig {
  id: string
  name: string
  url: string
  username: string
  tunnelURI?: string | null
  isLocalHost: boolean
}

export interface AuthInfo {
  enabled: boolean
  authenticated?: boolean
  username?: string
}

export interface LocalHostDiscovery {
  port: number
  url: string
  version: string
  authRequired: boolean
  authenticated: boolean
  username?: string
}

export interface BotProfile {
  id: string
  name: string
  instructions?: string
  avatarSlot?: number
}

export interface DeviceGroup {
  id: string // 'local' or remote device id
  name: string
  online: boolean
  bots: BotProfile[]
}

export interface BotRef {
  server: string
  device: string
  bot: string
}

export function botRefKey(ref: BotRef): string {
  return `${ref.server}|${ref.device}|${ref.bot}`
}

export function parseBotRefKey(key: string): BotRef | null {
  const parts = key.split('|')
  if (parts.length !== 3 || !parts[0] || !parts[1] || !parts[2]) return null
  return { server: parts[0], device: parts[1], bot: parts[2] }
}

export function botBasePath(device: string, bot: string): string {
  const b = encodeURIComponent(bot)
  if (!device || device === 'local') return `/api/bots/${b}`
  return `/api/devices/${encodeURIComponent(device)}/bots/${b}`
}

export interface BotInfo {
  name?: string
  chat_model?: string
  agent_model?: string
  chat_engine?: string // 'api' | 'cli'
  chat_cli?: string
  chat_cli_model?: string
  chat_cli_effort?: string
  policy?: string
  max_concurrent?: number
  stall_sec?: number
  version?: string
}

export interface Attachment {
  path: string
  name: string
  size: number
  mime?: string
}

export interface Card {
  id: string
  question: string
  options: string[]
  status: 'pending' | 'answered' | 'dismissed'
  answer?: string
}

export interface SecretRequest {
  id: string
  name: string
  description?: string
  status: 'pending' | 'saved' | 'cancelled'
  exists: boolean
}

export interface Reaction {
  by: string // 'user' | 'bot'
  emoji: string
}

export interface WireMsg {
  id: string
  role: 'user' | 'assistant' | 'notice' | string
  text: string
  hidden?: boolean
  card?: Card | null
  secret?: SecretRequest | null
  tools?: string[]
  created_at?: string
  thinking?: string
  thinking_ms?: number
  files?: Attachment[]
  reactions?: Reaction[]
}

export interface ChatMsg {
  id: string
  role: 'user' | 'assistant'
  text: string
  card?: Card | null
  secret?: SecretRequest | null
  tools: string[]
  created: number // epoch ms
  thinking?: string
  thinkingMs?: number
  files: Attachment[]
  reactions: Reaction[]
}

export interface TaskStep {
  id: string
  tool: string
  args: unknown
  thought: string
  output?: string
  error: boolean
  denied: boolean
  done: boolean
  at: number
  doneAt?: number
}

export type TaskStatus = 'queued' | 'running' | 'paused' | 'completed' | 'failed' | 'cancelled'

export interface BotTask {
  id: string
  title: string
  input: string
  status: TaskStatus
  steps: TaskStep[]
  text: string
  thinking: string
  output?: string
  error?: string
  stopReason?: string
  created: number
  started?: number
  ended?: number
  awaiting: number
  prio: number
  pausing: boolean
  files: string[]
  summary?: string
  duration?: number
  lastEvent: number
  lastBeat: number
  activeMs: number
}

export interface Approval {
  id: string
  taskID: string
  toolName: string
  args: unknown
  risk: string
  reason: string
  status: 'pending' | 'allow' | 'deny' | 'expired' | string
  scope?: string
  created: number
}

export interface TimelineItem {
  kind: 'msg' | 'task' | 'approval'
  id: string
}

// Settings / Channels / Routes
export interface APIChannel {
  id: string
  name: string
  base_url: string
  enabled: boolean
  auth_required: boolean
  api_key?: string
  has_api_key?: boolean
  models?: string[]
  hidden_models?: string[]
}

export interface APISettings {
  base_url?: string
  model?: string
  has_api_key?: boolean
  providers?: APIChannel[]
  default_provider_id?: string
  agent_provider_id?: string
  agent_model?: string
  chat_engine?: string
  chat_cli?: string
  chat_cli_model?: string
  chat_cli_effort?: string
  chat_cli_fallback_api?: boolean
  env_override?: boolean
}

export interface RoutesPayload {
  default_provider_id: string
  model: string
  agent_provider_id: string
  agent_model: string
  chat_engine: string
  chat_cli: string
  chat_cli_model: string
  chat_cli_effort: string
  chat_cli_fallback_api: boolean
}

export interface ChannelProbe {
  provider_id: string
  base_url: string
  api_key?: string
  model?: string
}

export interface PrivilegeStatus {
  available: boolean
  reason?: string
  error?: string
  sandbox?: { available: boolean; reason?: string }
  status?: {
    configured: boolean
    enabled: boolean
    grant_left_sec?: number
    locked_left_sec?: number
  }
}

export interface UpdateStatus {
  current?: string
  latest?: string
  channel?: string
  release_url?: string
  state?: string
  can_apply?: boolean
  need_password?: boolean
  releases?: { tag: string; prerelease?: boolean }[]
}

// Memory / Focus / Knowledge / WorkspaceConfig / Schedules / Calendar / Usage
export interface BotFocusUsage {
  used_chars: number
  max_chars: number
  ratio?: number
  near_capacity?: boolean
}

export interface BotFocusResponse {
  action?: string
  content: string
  usage: BotFocusUsage
  note?: string
}

export interface BotMemoryView {
  user?: { usage?: { used_chars: number; max_chars: number }; entries?: { id: string; content: string }[] }
  memory?: { usage?: { used_chars: number; max_chars: number }; entries?: { id: string; content: string }[] }
  focus?: { content?: string; usage?: BotFocusUsage }
  history_count?: number
  dirty?: boolean
}

export interface BotWorkspaceAgent {
  id: string
  enabled: boolean
  permission?: string
  model?: string
  effort?: string
}

export interface BotWorkspaceConfig {
  thinking_enabled: boolean
  primary_agent?: string | null
  agents: BotWorkspaceAgent[]
  linked_projects: { project_id: string; writable: boolean }[]
  linked_bots: string[]
  updated_at?: string | null
}

export type ScheduleKind = 'once' | 'daily' | 'weekly' | 'monthly' | 'interval' | 'cron'

export interface Schedule {
  id: string
  title: string
  prompt?: string
  enabled: boolean
  kind?: ScheduleKind | string
  timezone?: string
  hour?: number
  minute?: number
  weekdays?: number[]
  month_days?: number[]
  interval_minutes?: number
  window_start?: string
  window_end?: string
  cron_expr?: string
  overlap?: 'skip' | 'queue' | string
  summary?: string
  next_run_local?: string
  last_run_local?: string
  last_status?: string
  at_local?: string
}

export interface AggregatedSchedule extends Schedule {
  bot_id: string
  bot_name: string
  bot_avatar_slot?: number
}

export interface ScheduleDraftPayload {
  title: string
  prompt: string
  kind: ScheduleKind
  timezone: string
  at_local?: string
  hour?: number
  minute?: number
  weekdays?: number[]
  month_days?: number[]
  interval_minutes?: number
  window_start?: string
  window_end?: string
  cron_expr?: string
  overlap?: 'skip' | 'queue'
  enabled: boolean
}

export type CalendarEventColor = 'blue' | 'green' | 'amber' | 'purple' | 'rose' | 'gray'

export interface PersonalCalendarEvent {
  id: string
  title: string
  date: string // YYYY-MM-DD
  start_hour: number
  start_minute: number
  duration_minutes: number
  repeat_rule: 'once' | 'daily' | 'weekdays' | 'weekly'
  color?: CalendarEventColor | string
  note?: string
  completed?: boolean
  updated_at?: string
}

/** 宿主机全局备忘录：所有 Bot 可主动读取；access 控制 AI 是否能修改。 */
export type MemoAccess = 'read' | 'readwrite'

export interface Memo {
  id: string
  title: string
  content: string
  access: MemoAccess
  pinned?: boolean
  updated_by?: string
  created_at?: string
  updated_at?: string
}

export type MemoDraft = Pick<Memo, 'title' | 'content' | 'access'> & { pinned?: boolean }

export interface UsageQuotaWindow {
  id: string
  label: string
  remaining_pct: number
  reset_at?: string
}

export interface UsageSummaryItem {
  id: string
  name: string
  kind: 'cli' | 'budget' | 'channel' | string
  detail: string
  used_text: string
  remaining_pct: number
  healthy: boolean
  windows: UsageQuotaWindow[]
}

export interface UsageSummaryResponse {
  items: UsageSummaryItem[]
}

export interface KnowledgeMeta {
  id: string
  title: string
  category: string
  tags: string[]
  summary: string
  excerpt: string
  chars: number
  updated_by: string
  created_at: string
  updated_at: string
}

export interface KnowledgeDoc extends KnowledgeMeta {
  content: string
}

export interface KnowledgeListResult {
  items: KnowledgeMeta[]
  categories: string[]
  total: number
  total_chars: number
}

export interface KnowledgeDraftPayload {
  title: string
  content: string
  category: string
  tags: string[]
  summary: string
}

// V2 Gateway, CLI Tasks, CLI Auth, Proxy Gateway
export interface V2ApprovalCard {
  id: string
  bot_id: string
  action: string
  trigger_source?: string
  tainted?: boolean
  taint_sources?: { kind: string; origin: string }[]
  target_domain?: string
  recipient?: string
  summary: string
  secret_handles?: string[]
  reason?: string
  can_whitelist?: boolean
  whitelist_secret?: string
  whitelist_domain?: string
}

export interface V2VerifySession {
  id: string
  bot_id: string
  url: string
  reason: string
  status: string
  viewport_width?: number
  viewport_height?: number
}

export interface V2CLITask {
  id: string
  bot_id?: string
  cli: string
  role?: string
  mode?: string
  model?: string
  status: string
  branch?: string
  base_branch?: string
  merged?: boolean
  cleaned_up?: boolean
  prompt_brief?: string
  worktree?: string
  created_at?: string
  updated_at?: string
}

export interface V2MeshPeer {
  node_id: string
  name?: string
  online?: boolean
  network_tag?: string
  connected_via?: string
  bots?: string[]
}

export interface V2StatusResponse {
  node_id?: string
  pending_approvals?: V2ApprovalCard[]
  pending_verifications?: V2VerifySession[]
  cli_tasks?: V2CLITask[]
  peers?: V2MeshPeer[]
}

export interface V2CLIDiffReport {
  task_id: string
  base_branch?: string
  branch?: string
  files?: string[]
  stat?: string
  patch?: string
  truncated?: boolean
}

export interface V2CLIMergeResult {
  task_id: string
  branch?: string
  base_branch?: string
  merged: boolean
  conflicted?: boolean
  conflict_files?: string[]
  cleaned_up?: boolean
  summary: string
}

export interface CLIAuthSession {
  id: string
  cli: string
  mode: string
  status: string
  auth_url?: string
  user_code?: string
  needs_input: boolean
  input_prompt?: string
  output?: string
  error?: string
}

export interface CLIAuthItem {
  id: string
  name: string
  installed: boolean
  path?: string
  logged_in: boolean
  auth_method?: string
  account_hint?: string
  supports_device_auth: boolean
  supports_oauth_bridge: boolean
  supports_oauth_token: boolean
  oauth_token_env?: string
  api_key_env: string
  login_hint: string
  install_hint: string
  active_session?: CLIAuthSession
}

export interface ProxyEngine {
  id: string
  name: string
  installed: boolean
  binary_path?: string
  default_url: string
  default_args?: string
  probe_alive: boolean
  description?: string
}

export interface ProxyConfig {
  enabled: boolean
  disclaimer_accepted: boolean
  engine: string
  base_url: string
  channel_name: string
  auth_required: boolean
  has_api_key: boolean
  auto_start: boolean
  binary_path?: string
  start_args?: string
}

export interface ProxyStatus {
  config: ProxyConfig
  disclaimer_version: string
  disclaimer_text: string
  detected_engines: ProxyEngine[]
  managed_running: boolean
  managed_pid?: number
  last_logs?: string[]
  probe_ok: boolean
  probe_error?: string
  live_models?: string[]
}

export interface ProxySavePayload {
  enabled: boolean
  disclaimer_accepted: boolean
  engine: string
  base_url: string
  channel_name: string
  auth_required: boolean
  api_key?: string
  auto_start: boolean
  binary_path: string
  start_args: string
  sync_channel: boolean
}

// Coding / Agy Workspace
export interface AgyGitWorktree {
  path: string
  name: string
  branch: string
  is_main: boolean
  changed_files?: number
  diff_summary?: string
}

export interface AgyModeOption {
  id: string
  name: string
  description?: string
}

export interface AgyModelOption {
  id: string
  name: string
}

export interface AgyCommandOption {
  name: string
  description?: string
  input_hint?: string
}

export interface AgyQueuedPrompt {
  id: string
  text: string
  behavior: 'follow_up' | 'steer' | string
}

export interface AgyAgentCLI {
  id: string
  name: string
  installed: boolean
  path?: string
  version?: string
  modes?: AgyModeOption[]
  models?: AgyModelOption[]
  efforts?: string[]
  default_mode?: string
  default_model?: string
}

export interface AgyStatus {
  installed: boolean
  default_agent?: string
  agents?: AgyAgentCLI[]
  path?: string
  agent_version?: string
  projects_root: string
  modes: AgyModeOption[]
  models: AgyModelOption[]
  commands?: AgyCommandOption[]
  default_mode: string
  default_model?: string
  error?: string
}

export interface AgyProject {
  id: string
  name: string
  path: string
  managed: boolean
  created_at?: string
  branch?: string
  git_repo_root?: string
  changed_files?: number
  diff_summary?: string
}

export interface AgyDirShortcut {
  name: string
  path: string
  kind: string
  already_linked: boolean
}

export interface AgyDirEntry {
  name: string
  path: string
  is_git: boolean
  already_linked: boolean
  hidden: boolean
}

export interface AgyDirBrowseResult {
  path: string
  parent: string
  home?: string
  projects_root?: string
  can_select: boolean
  already_linked: boolean
  is_git: boolean
  shortcuts: AgyDirShortcut[]
  discovered: AgyDirShortcut[]
  entries: AgyDirEntry[]
}

export interface AgyFileEntry {
  name: string
  path?: string
  is_dir: boolean
  size?: number
  git_status?: string
}

export interface AgySessionSummary {
  id: string
  project_id: string
  cwd: string
  git_branch?: string
  git_repo_root?: string
  git_worktree?: string
  agent?: string
  agent_name?: string
  title: string
  mode: string
  model?: string
  thinking_depth?: string
  fast_mode?: boolean
  busy: boolean
  pending_permissions: number
  queued_count?: number
  updated_at: string
}

export interface AgyToolCall {
  id: string
  name: string
  title: string
  kind?: string
  status: string
  detail?: string
  output?: string
}

export interface AgyMessage {
  id: string
  role: 'user' | 'assistant' | string
  text: string
  thinking?: string
  thinking_ms?: number
  tools?: AgyToolCall[]
  error?: string
  created_at?: string
}

export interface AgyPermOption {
  optionId: string
  name: string
  kind?: string
}

export interface AgyPermission {
  id: string
  session_id: string
  tool_name?: string
  title: string
  detail?: string
  options: AgyPermOption[]
  status: 'pending' | string
  chosen_id?: string
}

export interface CodingSelection {
  server: string
  projectID: string
  sessionID: string
  title: string
}

export type WorkspaceMode = 'bot' | 'coding'
export type BotRoute = 'chat' | 'scheduler'
export type RightBotTab = 'schedule' | 'automations' | 'connectors' | 'knowledge'
export type RightCodingTab = 'fileTree' | 'projects'
export type AppearancePref = 'system' | 'light' | 'dark'

export interface AppPreferences {
  keepRunning: boolean
  openAtLogin: boolean
  appearance: AppearancePref
  notifyApproval: boolean
  notifyTask: boolean
  notifyReply: boolean
  dockBadge: boolean
  leftWidth: number
  rightWidth: number
  goalsRatio: number
  leftSidebarVisible: boolean
  rightSidebarVisible: boolean
  groupedByPinned: boolean
  pinnedBots: string[]
  workspaceMode: WorkspaceMode
  activeServerID: string | null
  selectionKey: string | null
}

export type RelayServerState =
  | { kind: 'off' }
  | { kind: 'connecting' }
  | { kind: 'waiting' }
  | { kind: 'active' }
  | { kind: 'unsupported' }
  | { kind: 'failed'; error: string }

export interface RelayConfigState {
  enabled: boolean
  offServers: string[]
  offBots: string[]
  states: Record<string, RelayServerState>
}

export interface GatewayFrame {
  type: string
  req_id?: string
  target?: string
  payload?: unknown
  error?: string
}

export interface PersistedState {
  servers: ServerConfig[]
  prefs: AppPreferences
  relay: {
    clientID: string
    enabled: boolean
    offServers: string[]
    offBots: string[]
  }
}
