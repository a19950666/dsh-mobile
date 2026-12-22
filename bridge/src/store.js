import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import path from 'node:path'
import {
  createPairingCode,
  normalizePairingCode,
  randomId,
  randomToken,
  sha256,
} from './protocol.js'

const DEFAULT_STATE = () => ({
  version: 1,
  pairing: null,
  devices: [],
  audit: [],
})

export function defaultDataDir(env = process.env) {
  const home = env.DSH_HOME || path.join(homedir(), '.dsh')
  return path.join(home, 'mobile-bridge')
}

/**
 * @param {string} file
 * @param {string} text
 */
async function atomicWrite(file, text) {
  const temporary = `${file}.${process.pid}.${Date.now()}.${randomId()}.tmp`
  await writeFile(temporary, text, { encoding: 'utf8', mode: 0o600 })
  await rename(temporary, file)
}

/**
 * Plugin-owned local state. Secrets never enter plugin config:
 * device tokens are stored only as SHA-256 digests, and the admin token stays
 * in a separate local file read only by the desktop admin script.
 */
export class JsonStateStore {
  /** @type {any} */
  state = DEFAULT_STATE()
  /** @type {Promise<void>} */
  #writes = Promise.resolve()
  /** @type {Map<string, number>} */
  #touched = new Map()

  /**
   * @param {{ dataDir?: string, now?: () => number }} [options]
   */
  constructor({ dataDir, now = Date.now } = {}) {
    this.dataDir = dataDir || defaultDataDir()
    this.now = now
    this.stateFile = path.join(this.dataDir, 'state.json')
    this.adminTokenFile = path.join(this.dataDir, 'admin-token.txt')
    this.runtimeFile = path.join(this.dataDir, 'runtime.json')
  }

  async init() {
    await mkdir(this.dataDir, { recursive: true, mode: 0o700 })
    try {
      const parsed = JSON.parse(await readFile(this.stateFile, 'utf8'))
      this.state = {
        ...DEFAULT_STATE(),
        ...parsed,
        devices: Array.isArray(parsed.devices) ? parsed.devices : [],
        audit: Array.isArray(parsed.audit) ? parsed.audit : [],
      }
    } catch (error) {
      if (error?.code !== 'ENOENT') {
        const backup = `${this.stateFile}.corrupt-${Date.now()}`
        await rename(this.stateFile, backup).catch(() => {})
      }
      this.state = DEFAULT_STATE()
      await this.#flush()
    }
    try {
      this.adminToken = (await readFile(this.adminTokenFile, 'utf8')).trim()
    } catch (error) {
      if (error?.code !== 'ENOENT') throw error
    }
    if (!this.adminToken || this.adminToken.length < 32) {
      this.adminToken = randomToken()
      await atomicWrite(this.adminTokenFile, `${this.adminToken}\n`)
    }
    if (this.state.pairing && this.state.pairing.expiresAt <= this.now()) {
      this.state.pairing = null
      await this.persist()
    }
  }

  async #flush() {
    const text = JSON.stringify(this.state, null, 2)
    const previous = this.#writes
    const next = previous.catch(() => {}).then(() => atomicWrite(this.stateFile, text))
    this.#writes = next
    return next
  }

  async persist() {
    return this.#flush()
  }

  async writeRuntime(runtime) {
    await atomicWrite(this.runtimeFile, JSON.stringify(runtime, null, 2))
  }

  async removeRuntime(startedAt) {
    try {
      const runtime = JSON.parse(await readFile(this.runtimeFile, 'utf8'))
      if (runtime.startedAt === startedAt && runtime.pid === process.pid) await rm(this.runtimeFile, { force: true })
    } catch {
      // A missing or replaced runtime file is not ours to remove.
    }
  }

  /**
   * @param {number} ttlSeconds
   */
  async issuePairing(ttlSeconds = 600) {
    const bounded = Number.isFinite(ttlSeconds) ? Math.min(3600, Math.max(60, Math.floor(ttlSeconds))) : 600
    const code = createPairingCode()
    const expiresAt = this.now() + bounded * 1000
    this.state.pairing = { code, createdAt: this.now(), expiresAt }
    await this.persist()
    return { ...this.state.pairing }
  }

  clearPairing() {
    this.state.pairing = null
  }

  /**
   * @param {string} rawCode
   * @param {{ name: string, platform?: string, appVersion?: string }} deviceInfo
   */
  async pair(rawCode, deviceInfo) {
    const active = this.state.pairing
    const supplied = normalizePairingCode(rawCode)
    const expected = active ? normalizePairingCode(active.code) : ''
    if (!active || active.expiresAt <= this.now() || expected.length === 0 || supplied !== expected) {
      return { ok: false, code: 'invalid_or_expired_code' }
    }
    const id = randomId()
    const token = randomToken()
    const nowIso = new Date(this.now()).toISOString()
    const device = {
      id,
      name: String(deviceInfo.name || 'HarmonyOS 手机').trim().slice(0, 64) || 'HarmonyOS 手机',
      platform: String(deviceInfo.platform || 'HarmonyOS').slice(0, 40),
      appVersion: String(deviceInfo.appVersion || '').slice(0, 32),
      tokenHash: sha256(token),
      createdAt: nowIso,
      lastSeenAt: nowIso,
      revokedAt: null,
    }
    this.state.devices.push(device)
    this.state.pairing = null
    this.#audit({ action: 'paired', deviceId: id, deviceName: device.name })
    await this.persist()
    return { ok: true, device, token }
  }

  /** @param {string} token */
  authenticate(token) {
    if (typeof token !== 'string' || token.length < 20) return undefined
    const digest = sha256(token)
    const device = this.state.devices.find(entry => entry.tokenHash === digest && entry.revokedAt === null)
    if (device !== undefined) this.#touch(device.id)
    return device
  }

  #touch(deviceId) {
    const previous = this.#touched.get(deviceId) ?? 0
    const now = this.now()
    if (now - previous < 60_000) return
    this.#touched.set(deviceId, now)
    const device = this.state.devices.find(entry => entry.id === deviceId)
    if (device !== undefined) {
      device.lastSeenAt = new Date(now).toISOString()
      void this.persist().catch(() => {})
    }
  }

  listDevices() {
    return this.state.devices.map(({ tokenHash: _tokenHash, ...device }) => ({ ...device }))
  }

  /** @param {string} id */
  async revoke(id) {
    const device = this.state.devices.find(entry => entry.id === id)
    if (!device) return { ok: false, code: 'device_not_found' }
    if (device.revokedAt === null) {
      device.revokedAt = new Date(this.now()).toISOString()
      this.#audit({ action: 'device_revoked', deviceId: id, deviceName: device.name })
      await this.persist()
    }
    return { ok: true }
  }

  /**
   * @param {{ action: string, deviceId?: string, deviceName?: string, approvalId?: string, toolName?: string, sessionId?: string, outcome?: string }} entry
   */
  audit(entry) {
    this.#audit(entry)
    return this.persist().catch(() => {})
  }

  #audit(entry) {
    this.state.audit.push({ at: new Date(this.now()).toISOString(), ...entry })
    if (this.state.audit.length > 200) this.state.audit.splice(0, this.state.audit.length - 200)
  }
}
