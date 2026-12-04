// Client <-> Server version compatibility and semver helpers.

export const MIN_SERVER_VERSION = 'v0.1.14'
export const RECOMMENDED_SERVER_VERSION = 'v0.1.15-beta.1'
export const COMPATIBLE_SERVER_LABEL = `推荐 ${RECOMMENDED_SERVER_VERSION}+（基础兼容 ${MIN_SERVER_VERSION}+）`
export const COMPATIBLE_SERVER_NOTE =
  '基础对话与编码兼容 v0.1.14+；6 模式定时任务、AI 个人日程管理与全局备忘录需服务端 v0.1.15-beta.1+'

export interface ParsedSemver {
  major: number
  minor: number
  patch: number
  pre: string
}

export function parseSemver(raw: string): ParsedSemver | null {
  const m = raw.trim().match(/^(?:clients-)?v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$/)
  if (!m) return null
  return {
    major: Number(m[1]),
    minor: Number(m[2]),
    patch: Number(m[3]),
    pre: m[4] ?? ''
  }
}

/** Returns >0 if a > b, <0 if a < b, 0 if equal, null if either is non-semver. */
export function compareSemver(aRaw: string, bRaw: string): number | null {
  const a = parseSemver(aRaw)
  const b = parseSemver(bRaw)
  if (!a || !b) return null
  if (a.major !== b.major) return a.major > b.major ? 1 : -1
  if (a.minor !== b.minor) return a.minor > b.minor ? 1 : -1
  if (a.patch !== b.patch) return a.patch > b.patch ? 1 : -1
  if (a.pre === b.pre) return 0
  if (!a.pre && b.pre) return 1
  if (a.pre && !b.pre) return -1
  const pa = a.pre.split('.')
  const pb = b.pre.split('.')
  const n = Math.max(pa.length, pb.length)
  for (let i = 0; i < n; i++) {
    const sa = pa[i]
    const sb = pb[i]
    if (sa === undefined) return -1
    if (sb === undefined) return 1
    if (sa === sb) continue
    const na = /^\d+$/.test(sa) ? Number(sa) : NaN
    const nb = /^\d+$/.test(sb) ? Number(sb) : NaN
    if (!Number.isNaN(na) && !Number.isNaN(nb)) return na > nb ? 1 : -1
    return sa > sb ? 1 : -1
  }
  return 0
}

export function isSemverNewer(currentRaw: string, candidateRaw: string): boolean {
  const cmp = compareSemver(candidateRaw, currentRaw)
  return cmp !== null && cmp > 0
}

export interface ServerCompatResult {
  status: 'compatible' | 'dev' | 'partial' | 'outdated' | 'unknown'
  label: string
  detail: string
}

export function evaluateServerCompatibility(serverVersion?: string | null): ServerCompatResult {
  const raw = (serverVersion ?? '').trim()
  if (!raw) {
    return {
      status: 'unknown',
      label: '未检测到版本',
      detail: `当前客户端适配服务端 ${RECOMMENDED_SERVER_VERSION}+（基础兼容 ${MIN_SERVER_VERSION}+）`
    }
  }
  if (raw === '开发版' || /-0\.\d{14}-[0-9a-f]+/i.test(raw) || raw.toLowerCase().includes('dev')) {
    return {
      status: 'dev',
      label: '开发版已适配',
      detail: `推荐搭配服务端 ${RECOMMENDED_SERVER_VERSION}+`
    }
  }
  const cmpRec = compareSemver(raw, RECOMMENDED_SERVER_VERSION)
  if (cmpRec !== null && cmpRec >= 0) {
    return {
      status: 'compatible',
      label: '版本已适配',
      detail: `已满足完整功能要求（推荐 ${RECOMMENDED_SERVER_VERSION}+）`
    }
  }
  const cmpMin = compareSemver(raw, MIN_SERVER_VERSION)
  if (cmpMin !== null && cmpMin >= 0) {
    return {
      status: 'partial',
      label: '建议升级服务端',
      detail: `基础兼容，但 6 模式定时任务 / AI 日程 / 全局备忘录需升级至 ${RECOMMENDED_SERVER_VERSION}+`
    }
  }
  return {
    status: 'outdated',
    label: '服务端版本过旧',
    detail: `最低要求 ${MIN_SERVER_VERSION}，推荐升级至 ${RECOMMENDED_SERVER_VERSION}+`
  }
}
