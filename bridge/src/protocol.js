import { createHash, randomBytes, randomUUID } from 'node:crypto'
import { truncateText } from './text.js'

export { truncateText } from './text.js'

export const PROTOCOL_VERSION = 1
export const BRIDGE_VERSION = '1.14.0'
export const TOOL_CALL_TEXT_LIMIT = 4000
export const TOOL_STRING_LIMIT = 1200
export const TODO_TEXT_LIMIT = 500

const SECRET_KEY = /(pass(word|wd)?|secret|token|api[-_]?key|authorization|cookie|credential|private[-_]?key|access[-_]?key)/i
const SECRET_VALUE = /\b(Bearer\s+)[A-Za-z0-9._~+/-]+=*/gi

/**
 * Redact obvious secrets and bound both individual strings and the whole result.
 * Presentation-only: the real tool arguments never leave the desktop process.
 * @param {unknown} value
 * @param {{ depth?: number, seen?: WeakSet<object> }} [state]
 * @returns {unknown}
 */
export function sanitizeArguments(value, state = {}) {
  const depth = state.depth ?? 0
  const seen = state.seen ?? new WeakSet()
  if (depth > 8) return '[层级过深]'
  if (typeof value === 'string') {
    return truncateText(value.replace(SECRET_VALUE, '$1[已隐藏]'), TOOL_STRING_LIMIT)
  }
  if (value === null || typeof value === 'number' || typeof value === 'boolean') return value
  if (value === undefined) return null
  if (typeof value !== 'object') return truncateText(String(value), TOOL_STRING_LIMIT)
  if (seen.has(value)) return '[循环引用]'
  seen.add(value)
  if (Array.isArray(value)) {
    return value.slice(0, 40).map(item => sanitizeArguments(item, { depth: depth + 1, seen }))
  }
  /** @type {Record<string, unknown>} */
  const output = {}
  for (const [key, item] of Object.entries(value).slice(0, 60)) {
    output[key] = SECRET_KEY.test(key)
      ? '[已隐藏]'
      : sanitizeArguments(item, { depth: depth + 1, seen })
  }
  return output
}

/**
 * @param {string | undefined} raw
 * @returns {{ text: string | undefined, parsed: unknown }}
 */
export function summarizeToolArguments(raw) {
  if (typeof raw !== 'string' || raw.trim() === '') return { text: undefined, parsed: null }
  let parsed
  try {
    parsed = JSON.parse(raw)
  } catch {
    return {
      text: truncateText(raw.replace(SECRET_VALUE, '$1[已隐藏]'), TOOL_CALL_TEXT_LIMIT),
      parsed: null,
    }
  }
  const safe = sanitizeArguments(parsed)
  let text
  try {
    text = JSON.stringify(safe, null, 2)
  } catch {
    text = '无法显示参数'
  }
  return { text: truncateText(text, TOOL_CALL_TEXT_LIMIT), parsed: safe }
}

const TOOL_LABELS = {
  bash: '终端命令',
  pwsh: 'PowerShell 命令',
  exec: '执行命令',
  run_code: '运行代码',
  edit: '编辑文件',
  write: '写入文件',
  read: '读取文件',
  apply_patch: '修改文件',
  web_fetch: '访问网页',
  web_search: '搜索网页',
  cua_run_code: '操作桌面应用',
  plugin_manager: '管理插件',
  connectivity_test: '手机连通性测试',
}

/** @param {string} name */
export function toolLabel(name) {
  return TOOL_LABELS[name] ?? (name ? truncateText(name, 80) : '未知工具')
}

/**
 * Pick the most useful human-readable reason from DSH's localized copy.
 * @param {{ reason?: string, displayReason?: Record<string, string> } | undefined} value
 */
export function pickReason(value) {
  const shown = value?.displayReason
  if (shown && typeof shown === 'object') {
    const preferred = shown.zh ?? shown['zh-CN'] ?? shown['zh-Hans'] ?? shown.en
    if (typeof preferred === 'string' && preferred.trim() !== '') return truncateText(preferred, 1200)
  }
  if (typeof value?.reason === 'string' && value.reason.trim() !== '') {
    return truncateText(value.reason, 1200)
  }
  return undefined
}

/** @param {string} value */
export function sha256(value) {
  return createHash('sha256').update(value).digest('hex')
}

export function randomToken() {
  return randomBytes(32).toString('base64url')
}

export function randomId() {
  return randomUUID()
}

/**
 * Normalize a user-typed pairing code: grouping dashes and spaces are ignored.
 * @param {unknown} value
 */
export function normalizePairingCode(value) {
  if (typeof value !== 'string') return ''
  return value.toUpperCase().replace(/[^A-Z0-9]/g, '')
}

export const PAIRING_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'

export function createPairingCode() {
  const bytes = randomBytes(12)
  let raw = ''
  for (let i = 0; i < 12; i++) raw += PAIRING_ALPHABET[bytes[i] % PAIRING_ALPHABET.length]
  return `${raw.slice(0, 4)}-${raw.slice(4, 8)}-${raw.slice(8, 12)}`
}

/**
 * @param {unknown} value
 * @returns {value is Record<string, unknown>}
 */
export function isRecord(value) {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}
