/** Read-only aggregate of the optional dsh-craft-anything plugin's local state files. */
import { existsSync, readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

function readJson(file) {
  try {
    return JSON.parse(readFileSync(file, 'utf8'))
  } catch {
    return null
  }
}

/**
 * @param {{ dshHome?: string }} [options]
 * @returns {{ available: boolean, bridgeEnabled: boolean, mode: 'clean' | 'deep' } | null}
 */
export function readCraftStatus({ dshHome = process.env.DSH_HOME || join(homedir(), '.dsh') } = {}) {
  const root = join(dshHome, 'plugins-data', 'craft-anything')
  if (!existsSync(root)) return null
  const bridge = readJson(join(root, 'bridge.json'))
  const mode = readJson(join(root, 'mode.json'))
  return {
    available: true,
    bridgeEnabled: bridge?.enabled !== false,
    mode: mode?.mode === 'deep' ? 'deep' : 'clean',
  }
}
