/** Narrow adapter to the optional Craft Anything plugin's own authenticated management API. */
import { readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { readCraftStatus } from './craft-status.js'

function failure(code, message) {
  const error = new Error(message)
  error.code = code
  return error
}

/**
 * Toggle the Craft MCP bridge or choose clean/deep analysis mode through the
 * plugin's loopback-only API. Its per-process bearer token stays in memory.
 * @param {{ kind: 'bridge' | 'mode', value: boolean | 'clean' | 'deep', origin?: string, dshHome?: string, fetchImpl?: typeof fetch }} options
 */
export async function updateCraftState({ kind, value, origin, dshHome, fetchImpl = fetch }) {
  if (kind !== 'bridge' && kind !== 'mode') throw failure('craft_invalid_change', 'Unsupported Craft control.')
  if (kind === 'bridge' && typeof value !== 'boolean') throw failure('craft_invalid_change', 'Bridge value must be boolean.')
  if (kind === 'mode' && value !== 'clean' && value !== 'deep') throw failure('craft_invalid_change', 'Mode must be clean or deep.')
  const home = dshHome || process.env.DSH_HOME || join(homedir(), '.dsh')
  const root = join(home, 'plugins-data', 'craft-anything')
  if (readCraftStatus({ dshHome: home }) === null) throw failure('craft_unavailable', 'Craft Anything is not installed on the desktop.')
  let token = ''
  try {
    token = readFileSync(join(root, 'http.token'), 'utf8').trim()
  } catch {
    token = ''
  }
  const base = origin || process.env.DSH_WEB_URL || ''
  if (token.length < 32 || base.length === 0) throw failure('craft_unavailable', 'Craft Anything control is not ready. Open its page on the desktop and retry.')
  let url
  try {
    url = new URL(base)
    if (!['127.0.0.1', 'localhost', '[::1]', '::1'].includes(url.hostname)) throw new Error('not loopback')
    url.pathname = kind === 'bridge' ? '/craft-anything/api/bridge' : '/craft-anything/api/mode'
    url.search = ''
    url.hash = ''
  } catch {
    throw failure('craft_unavailable', 'Desktop local web origin is unavailable.')
  }
  const body = kind === 'bridge' ? { enabled: value } : { mode: value }
  let response
  try {
    response = await fetchImpl(url, {
      method: 'POST',
      headers: { Accept: 'application/json', 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(30000),
    })
  } catch {
    throw failure('craft_unavailable', 'Craft Anything did not answer on the desktop.')
  }
  let payload = null
  try {
    payload = await response.json()
  } catch {
    payload = null
  }
  if (!response.ok || payload?.ok === false) {
    throw failure('craft_unavailable', typeof payload?.error === 'string' && payload.error.length < 200
      ? payload.error : 'Craft Anything rejected the change.')
  }
  return { ok: true, status: readCraftStatus({ dshHome: home }) }
}
