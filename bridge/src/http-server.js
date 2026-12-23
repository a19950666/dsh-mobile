import http from 'node:http'
import { Buffer } from 'node:buffer'
import { timingSafeEqual, createHash } from 'node:crypto'
import { BRIDGE_VERSION, PROTOCOL_VERSION, isRecord } from './protocol.js'

const MAX_BODY_BYTES = 16 * 1024
const PAIR_WINDOW_MS = 10 * 60 * 1000
const PAIR_MAX_ATTEMPTS = 12
const MAX_SSE_CLIENTS = 32
const MESSAGE_WINDOW_MS = 60_000
const MESSAGE_MAX_PER_WINDOW = 30
const MAX_MESSAGE_CHARS = 4000
const MAX_IMAGE_BODY_BYTES = 64 * 1024 * 1024
const ALLOWED_IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/webp', 'image/gif']
const SESSION_ID = /^[A-Za-z0-9_-]{1,128}$/

class HttpFailure extends Error {
  constructor(status, code, message, headers = {}) {
    super(message)
    this.status = status
    this.code = code
    this.headers = headers
  }
}

/**
 * Create the isolated HTTP/SSE listener for the mobile companion.
 * Auth is a bearer token obtained by one-time pairing; browser Origins are
 * rejected and administrative routes require both loopback and a local token.
 *
 * @param {object} options
 * @param {import('./bridge.js').MobileBridge} options.bridge
 * @param {import('./store.js').JsonStateStore} options.store
 * @param {any} options.config
 * @param {{ info?: Function, warn?: Function, error?: Function }} [options.logger]
 */
export function createBridgeHttpServer({ bridge, store, config, logger }) {
  const basePath = normalizeBasePath(config.basePath)
  const maxPairs = Number.isFinite(config.pairRateLimit) ? Math.max(1, Math.floor(config.pairRateLimit)) : PAIR_MAX_ATTEMPTS
  /** @type {Map<string, { count: number, windowStart: number }>} */
  const pairBuckets = new Map()
  /** @type {Map<string, { count: number, windowStart: number }>} */
  const messageBuckets = new Map()
  /** @type {Map<string, any>} */
  const sseClients = new Map()
  let nextClientId = 0
  let closed = false

  const server = http.createServer((request, response) => {
    handleRequest(request, response).catch(error => {
      if (response.headersSent) {
        response.destroy()
        return
      }
      if (error instanceof HttpFailure) {
        sendJson(response, error.status, { error: error.code, message: error.message }, error.headers)
      } else {
        logger?.error?.('[dsh-mobile-bridge] request failed: ' + (error?.stack || error))
        sendJson(response, 500, { error: 'internal_error', message: 'The bridge could not complete this request.' })
      }
    })
  })

  server.requestTimeout = 30_000
  server.headersTimeout = 15_000
  server.keepAliveTimeout = 30_000

  /** @param {any} snapshot */
  function broadcastSnapshot(snapshot) {
    const frame = formatSse(snapshot)
    for (const client of sseClients.values()) {
      if (client.revoked) continue
      try {
        client.res.write(frame)
      } catch {
        cleanupClient(client.id)
      }
    }
  }

  bridge.on('snapshot', broadcastSnapshot)
  const offSnapshot = () => { bridge.off('snapshot', broadcastSnapshot) }

  /** @param {string} id */
  function cleanupClient(id) {
    const client = sseClients.get(id)
    if (!client) return
    sseClients.delete(id)
    if (client.heartbeat !== undefined) clearInterval(client.heartbeat)
    if (!client.res.destroyed) {
      try { client.res.end() } catch { /* already gone */ }
    }
  }

  /** @param {string} deviceId */
  function closeDeviceStreams(deviceId) {
    for (const client of [...sseClients.values()]) {
      if (client.deviceId === deviceId) {
        client.revoked = true
        cleanupClient(client.id)
      }
    }
  }

  /**
   * @param {import('node:http').IncomingMessage} request
   * @param {import('node:http').ServerResponse} response
   */
  async function handleRequest(request, response) {
    setCommonHeaders(response)
    if (request.headers.origin !== undefined) {
      throw new HttpFailure(403, 'origin_not_allowed', 'Browser Origins are not accepted by this native mobile API.')
    }
    let url
    try {
      url = new URL(request.url || '/', 'http://dsh-bridge.local')
    } catch {
      throw new HttpFailure(400, 'bad_request', 'Invalid request URL.')
    }
    let pathname = url.pathname
    if (basePath !== '') {
      if (pathname !== basePath && !pathname.startsWith(`${basePath}/`)) {
        throw new HttpFailure(404, 'not_found', 'Not found.')
      }
      pathname = pathname.slice(basePath.length) || '/'
    }

    if (pathname === '/health') {
      requireMethod(request, ['GET'])
      sendJson(response, 200, {
        ok: true,
        service: 'dsh-mobile-bridge',
        protocol: PROTOCOL_VERSION,
        version: BRIDGE_VERSION,
      })
      return
    }

    if (pathname.startsWith('/_admin')) {
      if (!isLoopback(request.socket.remoteAddress)) {
        throw new HttpFailure(403, 'admin_local_only', 'The desktop admin API is available only from localhost.')
      }
      requireAdmin(request)
      await handleAdmin(request, response, pathname, url)
      return
    }

    if (pathname.startsWith('/v1/') || pathname === '/v1') {
      requireSecurePath(request)
      await handleMobile(request, response, pathname)
      return
    }

    throw new HttpFailure(404, 'not_found', 'Not found.')
  }

  /** @param {import('node:http').IncomingMessage} request */
  function requireSecurePath(request) {
    if (!isSecureRequest(request, config)) {
      throw new HttpFailure(403, 'https_required', 'Public mobile access must terminate TLS at a reverse proxy on localhost.')
    }
  }

  /** @param {import('node:http').IncomingMessage} request */
  function requireAdmin(request) {
    const supplied = request.headers['x-dsh-admin-token']
    if (typeof supplied !== 'string' || !safeEqual(supplied, store.adminToken)) {
      throw new HttpFailure(403, 'admin_unauthorized', 'Missing or invalid desktop admin token.')
    }
  }

  /**
   * @param {import('node:http').IncomingMessage} request
   * @param {import('node:http').ServerResponse} response
   * @param {string} pathname
   * @param {URL} url
   */
  async function handleAdmin(request, response, pathname, url) {
    if (pathname === '/_admin/status') {
      requireMethod(request, ['GET'])
      sendJson(response, 200, adminStatus())
      return
    }
    if (pathname === '/_admin/pairing/new') {
      requireMethod(request, ['POST'])
      const body = await readJson(request)
      const ttl = isRecord(body) ? body.ttlSeconds : undefined
      const pairing = await store.issuePairing(typeof ttl === 'number' ? ttl : 600)
      sendJson(response, 201, { ok: true, ...pairing })
      return
    }
    if (pathname === '/_admin/devices') {
      requireMethod(request, ['GET'])
      sendJson(response, 200, { devices: store.listDevices() })
      return
    }
    const revokeMatch = /^\/_admin\/devices\/([^/]+)\/revoke$/.exec(pathname)
    if (revokeMatch !== null) {
      requireMethod(request, ['POST'])
      const deviceId = decodeURIComponent(revokeMatch[1])
      const result = await store.revoke(deviceId)
      if (!result.ok) throw new HttpFailure(404, result.code, 'No such device.')
      closeDeviceStreams(deviceId)
      sendJson(response, 200, { ok: true })
      return
    }
    if (pathname === '/_admin/audit') {
      requireMethod(request, ['GET'])
      const requested = Number(url.searchParams.get('limit') || 30)
      const limit = Number.isFinite(requested) ? Math.min(200, Math.max(1, Math.floor(requested))) : 30
      sendJson(response, 200, { audit: store.state.audit.slice(-limit).reverse() })
      return
    }
    if (pathname === '/_admin/test-approval') {
      requireMethod(request, ['POST'])
      if (config.testApprovalEnabled === false) throw new HttpFailure(404, 'not_found', 'Test approvals are disabled.')
      const body = await readJson(request)
      const id = bridge.createTestApproval(isRecord(body) ? body.reason : undefined)
      bridge.requestRefresh(0)
      const pending = bridge.queue.list().find(entry => entry.id === id)
      sendJson(response, 201, {
        ok: true,
        id,
        fallbackAt: pending?.fallbackAt ?? null,
        message: 'This is a connectivity test. No command will be executed on the desktop.',
      })
      return
    }
    throw new HttpFailure(404, 'not_found', 'Not found.')
  }

  function adminStatus() {
    const address = server.address()
    return {
      ok: true,
      bridgeVersion: BRIDGE_VERSION,
      protocol: PROTOCOL_VERSION,
      pid: process.pid,
      startedAt: server.startedAt,
      listenHost: config.listenHost,
      port: typeof address === 'object' && address !== null ? address.port : config.listenPort,
      basePath,
      publicBaseUrl: typeof config.publicBaseUrl === 'string' && config.publicBaseUrl !== '' ? config.publicBaseUrl : null,
      pendingApprovals: bridge.queue.size,
      onlineStreams: sseClients.size,
      pairedDevices: store.listDevices().filter(device => device.revokedAt === null).length,
      pairingActive: Boolean(store.state.pairing && store.state.pairing.expiresAt > Date.now()),
      approvalFallbackMs: bridge.fallbackTimeoutMs,
    }
  }

  /**
   * @param {import('node:http').IncomingMessage} request
   * @param {import('node:http').ServerResponse} response
   * @param {string} pathname
   */
  async function handleMobile(request, response, pathname) {
    if (pathname === '/v1/pair') {
      requireMethod(request, ['POST'])
      enforcePairRateLimit(request)
      const body = await readJson(request)
      if (!isRecord(body) || typeof body.code !== 'string' || body.code.length > 128) {
        throw new HttpFailure(400, 'bad_request', 'A pairing code is required.')
      }
      const result = await store.pair(body.code, {
        name: typeof body.deviceName === 'string' ? body.deviceName : 'HarmonyOS 手机',
        platform: typeof body.platform === 'string' ? body.platform : 'HarmonyOS',
        appVersion: typeof body.appVersion === 'string' ? body.appVersion : '',
      })
      if (!result.ok) throw new HttpFailure(401, result.code, 'The pairing code is invalid or expired. Create a new one on the desktop.')
      sendJson(response, 201, {
        ok: true,
        protocol: PROTOCOL_VERSION,
        bridgeVersion: BRIDGE_VERSION,
        deviceId: result.device.id,
        deviceName: result.device.name,
        token: result.token,
        approvalFallbackMs: bridge.fallbackTimeoutMs,
      })
      return
    }

    const device = authenticate(request)
    if (pathname === '/v1/snapshot') {
      requireMethod(request, ['GET'])
      sendJson(response, 200, await bridge.getSnapshot({ maxAgeMs: 250 }))
      return
    }
    if (pathname === '/v1/image-policy') {
      requireMethod(request, ['GET'])
      sendJson(response, 200, { protocol: PROTOCOL_VERSION, ...bridge.getImagePolicy() })
      return
    }
    if (pathname === '/v1/account/balance') {
      requireMethod(request, ['GET'])
      const balance = await bridge.getAccountBalance()
      sendJson(response, 200, {
        protocol: PROTOCOL_VERSION,
        status: balance.status,
        wallets: balance.wallets,
        topUpUrl: balance.topUpUrl,
        fetchedAt: Date.now(),
      })
      return
    }
    if (pathname === '/v1/balance-alert/settings') {
      requireMethod(request, ['POST'])
      const body = await readJson(request)
      if (!isRecord(body) || (body.enabled === undefined && body.thresholdCny === undefined)) {
        throw new HttpFailure(400, 'bad_request', 'Provide enabled and/or thresholdCny.')
      }
      if (body.enabled !== undefined && typeof body.enabled !== 'boolean') {
        throw new HttpFailure(400, 'bad_request', 'enabled must be a boolean.')
      }
      if (body.thresholdCny !== undefined && (typeof body.thresholdCny !== 'number' || !Number.isFinite(body.thresholdCny)
        || body.thresholdCny < 0.01 || body.thresholdCny > 100000)) {
        throw new HttpFailure(400, 'bad_request', 'thresholdCny must be a number from 0.01 to 100000.')
      }
      if (bridge.balanceMonitor === undefined) {
        throw new HttpFailure(503, 'balance_alert_unavailable', 'Low-balance monitoring is not available on the desktop bridge.')
      }
      try {
        const state = await bridge.updateBalanceAlertSettings(body, device)
        sendJson(response, 200, { ok: true, ...state })
      } catch (error) {
        if (error?.code === 'balance/alert-invalid-threshold') throw new HttpFailure(400, 'bad_request', error.message)
        throw error
      }
      return
    }
    if (pathname === '/v1/events') {
      requireMethod(request, ['GET'])
      await openEventStream(request, response, device)
      return
    }
    if (pathname === '/v1/tasks') {
      requireMethod(request, ['POST'])
      enforceMessageRateLimit(device)
      const body = await readJson(request, MAX_IMAGE_BODY_BYTES)
      if (!isRecord(body) || (body.text !== undefined && typeof body.text !== 'string')) {
        throw new HttpFailure(400, 'bad_request', 'text must be a string when supplied.')
      }
      const text = typeof body.text === 'string' ? body.text.trim() : ''
      const images = normalizeImageParts(body.images)
      if (text.length > MAX_MESSAGE_CHARS) {
        throw new HttpFailure(400, 'bad_request', `Task prompt must not exceed ${MAX_MESSAGE_CHARS} characters.`)
      }
      if (text.length === 0 && images.length === 0) {
        throw new HttpFailure(400, 'bad_request', 'Task prompt must contain text or at least one image.')
      }
      if (body.workspaceId !== undefined
        && (typeof body.workspaceId !== 'string' || body.workspaceId.length < 1 || body.workspaceId.length > 200)) {
        throw new HttpFailure(400, 'bad_request', 'workspaceId must be a non-empty string.')
      }
      if (body.clientRequestId !== undefined
        && (typeof body.clientRequestId !== 'string' || !/^[A-Za-z0-9_-]{1,80}$/.test(body.clientRequestId))) {
        throw new HttpFailure(400, 'bad_request', 'clientRequestId must use letters, digits, underscore or hyphen only.')
      }
      try {
        const result = await bridge.createTask(body.workspaceId, text, body.clientRequestId, device, images)
        if (result?.accepted !== true) {
          throw new HttpFailure(409, 'task_not_accepted', 'DSH created the task but did not accept its first prompt. Check the desktop and retry from the task.')
        }
        sendJson(response, 201, {
          ok: true,
          accepted: true,
          sessionId: result.sessionId,
          requestId: result.requestId,
          workspaceId: result.workspaceId,
          workspaceTitle: result.workspaceTitle,
          imageCount: images.length,
        })
      } catch (error) {
        if (error instanceof HttpFailure) throw error
        throw conversationFailure(error)
      }
      return
    }
    if (pathname === '/v1/unpair') {
      requireMethod(request, ['POST'])
      const result = await store.revoke(device.id)
      closeDeviceStreams(device.id)
      sendJson(response, 200, { ok: result.ok })
      return
    }
    const cancelMatch = /^\/v1\/sessions\/([^/]+)\/cancel$/.exec(pathname)
    if (cancelMatch !== null) {
      requireMethod(request, ['POST'])
      const sessionId = decodePathPart(cancelMatch[1])
      if (!SESSION_ID.test(sessionId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      }
      try {
        const result = await bridge.cancelTask(sessionId, device)
        if (result?.accepted !== true) {
          throw new HttpFailure(409, 'task_not_stopped', 'DSH did not accept the stop request. Check the desktop and try again.')
        }
        sendJson(response, 202, { ok: true, accepted: true, sessionId })
      } catch (error) {
        if (error instanceof HttpFailure) throw error
        throw conversationFailure(error)
      }
      return
    }
    const runtimeOptionsMatch = /^\/v1\/sessions\/([^/]+)\/runtime\/options$/.exec(pathname)
    if (runtimeOptionsMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(runtimeOptionsMatch[1])
      if (!SESSION_ID.test(sessionId)) throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      try {
        const result = await bridge.getRuntimeControls(sessionId)
        sendJson(response, 200, {
          protocol: PROTOCOL_VERSION,
          sessionId,
          permissionOptions: Array.isArray(result?.permissionOptions) ? result.permissionOptions : [],
          models: Array.isArray(result?.models) ? result.models : [],
          generatedAt: Date.now(),
        })
      } catch (error) {
        throw conversationFailure(error)
      }
      return
    }

    const permissionMatch = /^\/v1\/sessions\/([^/]+)\/runtime\/permission$/.exec(pathname)
    if (permissionMatch !== null) {
      requireMethod(request, ['POST'])
      const sessionId = decodePathPart(permissionMatch[1])
      if (!SESSION_ID.test(sessionId)) throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      enforceMessageRateLimit(device)
      const body = await readJson(request)
      if (!isRecord(body) || typeof body.preset !== 'string' || body.preset.length === 0 || body.preset.length > 80) {
        throw new HttpFailure(400, 'bad_request', 'preset must be a non-empty string of at most 80 characters.')
      }
      try {
        const result = await bridge.setSessionPermission(sessionId, body.preset, device)
        sendJson(response, 200, { ok: true, sessionId, preset: result?.preset ?? body.preset })
      } catch (error) {
        throw conversationFailure(error)
      }
      return
    }

    const modelMatch = /^\/v1\/sessions\/([^/]+)\/runtime\/model$/.exec(pathname)
    if (modelMatch !== null) {
      requireMethod(request, ['POST'])
      const sessionId = decodePathPart(modelMatch[1])
      if (!SESSION_ID.test(sessionId)) throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      enforceMessageRateLimit(device)
      const body = await readJson(request)
      if (!isRecord(body) || typeof body.provider !== 'string' || body.provider.length === 0 || body.provider.length > 64
        || typeof body.model !== 'string' || body.model.length === 0 || body.model.length > 120
        || (body.reasoningEffort !== undefined && body.reasoningEffort !== null
          && (typeof body.reasoningEffort !== 'string' || body.reasoningEffort.length > 32))) {
        throw new HttpFailure(400, 'bad_request', 'provider/model are required; reasoningEffort is optional.')
      }
      try {
        const result = await bridge.setSessionModel(sessionId, {
          provider: body.provider,
          model: body.model,
          reasoningEffort: typeof body.reasoningEffort === 'string' ? body.reasoningEffort : undefined,
        }, device)
        sendJson(response, 200, { ok: true, sessionId, selected: result?.selected ?? null })
      } catch (error) {
        throw conversationFailure(error)
      }
      return
    }

    if (pathname === '/v1/craft/bridge' || pathname === '/v1/craft/mode') {
      requireMethod(request, ['POST'])
      enforceMessageRateLimit(device)
      const body = await readJson(request)
      try {
        let result
        if (pathname === '/v1/craft/bridge') {
          if (!isRecord(body) || typeof body.enabled !== 'boolean') throw new HttpFailure(400, 'bad_request', 'enabled must be boolean.')
          result = await bridge.setCraftBridge(body.enabled, device)
        } else {
          if (!isRecord(body) || (body.mode !== 'clean' && body.mode !== 'deep')) throw new HttpFailure(400, 'bad_request', 'mode must be clean or deep.')
          result = await bridge.setCraftMode(body.mode, device)
        }
        sendJson(response, 200, { ok: true, craft: result?.status ?? null })
      } catch (error) {
        if (error instanceof HttpFailure) throw error
        throw conversationFailure(error)
      }
      return
    }

    const conversationMatch = /^\/v1\/sessions\/([^/]+)\/conversation$/.exec(pathname)
    if (conversationMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(conversationMatch[1])
      if (!SESSION_ID.test(sessionId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      }
      const url = new URL(request.url || '/', 'http://dsh-bridge.local')
      const rawLimit = url.searchParams.get('limit')
      const limit = rawLimit === null ? 40 : Number(rawLimit)
      if (!Number.isInteger(limit) || limit < 1 || limit > 100) {
        throw new HttpFailure(400, 'bad_request', 'limit must be an integer from 1 to 100.')
      }
      const rawBefore = url.searchParams.get('beforeSeq')
      let beforeSeq
      if (rawBefore !== null) {
        beforeSeq = Number(rawBefore)
        if (!Number.isSafeInteger(beforeSeq) || beforeSeq < 0) {
          throw new HttpFailure(400, 'bad_request', 'beforeSeq must be a non-negative integer.')
        }
      }
      try {
        const result = await bridge.readConversation(sessionId, { limit, beforeSeq })
        sendJson(response, 200, {
          protocol: PROTOCOL_VERSION,
          sessionId,
          messages: Array.isArray(result?.messages) ? result.messages : [],
          hasMore: result?.hasMore === true,
          nextBeforeSeq: Number.isSafeInteger(result?.nextBeforeSeq) ? result.nextBeforeSeq : null,
          running: result?.running === true,
          progress: result?.progress ?? null,
          metrics: result?.metrics ?? null,
          runtime: result?.runtime ?? null,
          generatedAt: Date.now(),
        })
      } catch (error) {
        throw conversationFailure(error)
      }
      return
    }
    const messageMatch = /^\/v1\/sessions\/([^/]+)\/messages$/.exec(pathname)
    if (messageMatch !== null) {
      requireMethod(request, ['POST'])
      const sessionId = decodePathPart(messageMatch[1])
      if (!SESSION_ID.test(sessionId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      }
      enforceMessageRateLimit(device)
      const body = await readJson(request, MAX_IMAGE_BODY_BYTES)
      if (!isRecord(body) || (body.text !== undefined && typeof body.text !== 'string')) {
        throw new HttpFailure(400, 'bad_request', 'text must be a string when supplied.')
      }
      const text = typeof body.text === 'string' ? body.text.trim() : ''
      const images = normalizeImageParts(body.images)
      if (text.length > MAX_MESSAGE_CHARS) {
        throw new HttpFailure(400, 'bad_request', `Message text must not exceed ${MAX_MESSAGE_CHARS} characters.`)
      }
      if (text.length === 0 && images.length === 0) {
        throw new HttpFailure(400, 'bad_request', 'Message must contain text or at least one image.')
      }
      if (body.mode !== undefined && body.mode !== 'queue' && body.mode !== 'steer') {
        throw new HttpFailure(400, 'bad_request', 'mode must be "queue" or "steer".')
      }
      if (body.clientRequestId !== undefined
        && (typeof body.clientRequestId !== 'string' || !/^[A-Za-z0-9_-]{1,80}$/.test(body.clientRequestId))) {
        throw new HttpFailure(400, 'bad_request', 'clientRequestId must use letters, digits, underscore or hyphen only.')
      }
      const mode = body.mode === 'steer' ? 'steer' : 'queue'
      try {
        const result = await bridge.sendMessage(sessionId, text, mode, body.clientRequestId, device, images)
        if (result?.accepted !== true) {
          throw new HttpFailure(409, 'message_not_accepted', 'DSH did not accept this message. Check the desktop and try again.')
        }
        sendJson(response, 202, {
          ok: true,
          accepted: true,
          sessionId,
          requestId: result.requestId,
          mode,
          imageCount: images.length,
        })
      } catch (error) {
        if (error instanceof HttpFailure) throw error
        throw conversationFailure(error)
      }
      return
    }
    const attachmentMatch = /^\/v1\/sessions\/([^/]+)\/attachments\/([^/]+)$/.exec(pathname)
    if (attachmentMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(attachmentMatch[1])
      const attachmentId = decodePathPart(attachmentMatch[2])
      if (!SESSION_ID.test(sessionId) || !/^[A-Za-z0-9_:-]{1,200}$/.test(attachmentId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid attachment identifier.')
      }
      let result
      try {
        result = await bridge.readAttachment(sessionId, attachmentId)
      } catch (error) {
        throw conversationFailure(error)
      }
      if (result?.ok !== true || !(result.data instanceof Uint8Array)) {
        throw new HttpFailure(404, 'attachment_not_found', 'This image is no longer available.')
      }
      const mediaType = ['image/png', 'image/jpeg', 'image/webp', 'image/gif'].includes(result.mediaType)
        ? result.mediaType : 'application/octet-stream'
      const body = Buffer.from(result.data.buffer, result.data.byteOffset, result.data.byteLength)
      response.writeHead(200, {
        'Content-Type': mediaType,
        'Content-Length': String(body.length),
        'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
      })
      response.end(body)
      return
    }
    const filesMatch = /^\/v1\/sessions\/([^/]+)\/files$/.exec(pathname)
    if (filesMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(filesMatch[1])
      if (!SESSION_ID.test(sessionId)) throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      try {
        const files = await bridge.listFiles(sessionId)
        sendJson(response, 200, { protocol: PROTOCOL_VERSION, sessionId, files: Array.isArray(files) ? files : [], generatedAt: Date.now() })
      } catch (error) {
        throw deliverableFailure(error)
      }
      return
    }
    const fileDownloadMatch = /^\/v1\/sessions\/([^/]+)\/files\/(presented|changed)\/(\d+)\/(\d+)$/.exec(pathname)
    if (fileDownloadMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(fileDownloadMatch[1])
      const source = fileDownloadMatch[2]
      const seq = Number(fileDownloadMatch[3])
      const index = Number(fileDownloadMatch[4])
      if (!SESSION_ID.test(sessionId) || !Number.isSafeInteger(seq) || seq < 0
        || !Number.isSafeInteger(index) || index < 0 || index > 1000) {
        throw new HttpFailure(400, 'bad_request', 'Invalid file coordinates.')
      }
      let result
      try {
        result = await bridge.readSessionFile(sessionId, source, seq, index)
      } catch (error) {
        throw deliverableFailure(error)
      }
      if (result?.ok !== true) {
        if (result?.code === 'deliverables_unavailable') throw new HttpFailure(503, 'deliverables_unavailable', 'The desktop file service is not available.')
        throw new HttpFailure(404, 'deliverable_not_found', 'This file is no longer available. Refresh the file list.')
      }
      if (!(result.data instanceof Uint8Array)) throw new HttpFailure(502, 'deliverable_invalid', 'The desktop returned invalid file data.')
      const fileName = String(result.name || 'deliverable')
      const body = Buffer.from(result.data.buffer, result.data.byteOffset, result.data.byteLength)
      response.writeHead(200, {
        'Content-Type': contentTypeFor(fileName),
        'Content-Length': String(body.length),
        'Content-Disposition': contentDisposition(fileName),
        'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
      })
      response.end(body)
      return
    }
    const deliverablesMatch = /^\/v1\/sessions\/([^/]+)\/deliverables$/.exec(pathname)
    if (deliverablesMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(deliverablesMatch[1])
      if (!SESSION_ID.test(sessionId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      }
      try {
        const deliverables = await bridge.listDeliverables(sessionId)
        sendJson(response, 200, {
          protocol: PROTOCOL_VERSION,
          sessionId,
          deliverables: Array.isArray(deliverables) ? deliverables : [],
          generatedAt: Date.now(),
        })
      } catch (error) {
        throw deliverableFailure(error)
      }
      return
    }
    const deliverableMatch = /^\/v1\/sessions\/([^/]+)\/deliverables\/(\d+)\/(\d+)$/.exec(pathname)
    if (deliverableMatch !== null) {
      requireMethod(request, ['GET'])
      const sessionId = decodePathPart(deliverableMatch[1])
      if (!SESSION_ID.test(sessionId)) {
        throw new HttpFailure(400, 'bad_request', 'Invalid session identifier.')
      }
      const seq = Number(deliverableMatch[2])
      const index = Number(deliverableMatch[3])
      if (!Number.isSafeInteger(seq) || seq < 0 || !Number.isSafeInteger(index) || index < 0 || index > 1000) {
        throw new HttpFailure(400, 'bad_request', 'Invalid deliverable coordinates.')
      }
      let result
      try {
        result = await bridge.readDeliverable(sessionId, seq, index)
      } catch (error) {
        throw deliverableFailure(error)
      }
      if (result?.ok !== true) {
        if (result?.code === 'deliverables_unavailable') {
          throw new HttpFailure(503, 'deliverables_unavailable', 'The desktop file service is not available.')
        }
        throw new HttpFailure(404, 'deliverable_not_found', 'This deliverable is no longer available. Refresh the deliverable list.')
      }
      if (!(result.data instanceof Uint8Array)) {
        throw new HttpFailure(502, 'deliverable_invalid', 'The desktop returned invalid file data.')
      }
      const fileName = String(result.name || 'deliverable')
      const body = Buffer.from(result.data.buffer, result.data.byteOffset, result.data.byteLength)
      response.writeHead(200, {
        'Content-Type': contentTypeFor(fileName),
        'Content-Length': String(body.length),
        'Content-Disposition': contentDisposition(fileName),
        'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
      })
      response.end(body)
      return
    }
    const decisionMatch = /^\/v1\/approvals\/([^/]+)\/decision$/.exec(pathname)
    if (decisionMatch !== null) {
      requireMethod(request, ['POST'])
      const body = await readJson(request)
      if (!isRecord(body) || (body.decision !== 'allow' && body.decision !== 'reject')) {
        throw new HttpFailure(400, 'bad_request', 'decision must be "allow" or "reject".')
      }
      const approvalId = decodeURIComponent(decisionMatch[1])
      const result = bridge.decide(approvalId, body.decision, device)
      if (!result.ok) {
        throw new HttpFailure(409, result.code, 'This permission request is no longer waiting for a phone decision. Check the desktop.')
      }
      sendJson(response, 200, {
        ok: true,
        approvalId,
        outcome: result.outcome,
        oneShot: true,
      })
      return
    }
    throw new HttpFailure(404, 'not_found', 'Not found.')
  }

  /** @param {import('node:http').IncomingMessage} request */
  function authenticate(request) {
    const header = request.headers.authorization
    const match = typeof header === 'string' ? /^Bearer\s+([A-Za-z0-9_-]+)$/.exec(header) : null
    const device = match === null ? undefined : store.authenticate(match[1])
    if (device === undefined) {
      throw new HttpFailure(401, 'unauthorized', 'Pair this phone again. The saved device credential is missing or revoked.', {
        'WWW-Authenticate': 'Bearer realm="dsh-mobile"',
      })
    }
    return device
  }

  /** @param {import('node:http').IncomingMessage} request */
  function enforcePairRateLimit(request) {
    const now = Date.now()
    const key = request.socket.remoteAddress || 'unknown'
    let bucket = pairBuckets.get(key)
    if (!bucket || now - bucket.windowStart > PAIR_WINDOW_MS) {
      bucket = { count: 0, windowStart: now }
      pairBuckets.set(key, bucket)
    }
    if (bucket.count >= maxPairs) {
      const retry = Math.ceil((PAIR_WINDOW_MS - (now - bucket.windowStart)) / 1000)
      throw new HttpFailure(429, 'pair_rate_limited', 'Too many pairing attempts. Wait and try again.', { 'Retry-After': String(retry) })
    }
    bucket.count += 1
  }

  /** @param {{ id: string }} device */
  function enforceMessageRateLimit(device) {
    const now = Date.now()
    let bucket = messageBuckets.get(device.id)
    if (!bucket || now - bucket.windowStart > MESSAGE_WINDOW_MS) {
      bucket = { count: 0, windowStart: now }
      messageBuckets.set(device.id, bucket)
    }
    if (bucket.count >= MESSAGE_MAX_PER_WINDOW) {
      const retry = Math.ceil((MESSAGE_WINDOW_MS - (now - bucket.windowStart)) / 1000)
      throw new HttpFailure(429, 'message_rate_limited', 'Too many messages. Wait a moment and try again.', { 'Retry-After': String(retry) })
    }
    bucket.count += 1
  }

  /**
   * @param {import('node:http').IncomingMessage} request
   * @param {import('node:http').ServerResponse} response
   * @param {{ id: string, name: string }} device
   */
  async function openEventStream(request, response, device) {
    if (sseClients.size >= MAX_SSE_CLIENTS) {
      throw new HttpFailure(429, 'too_many_streams', 'Too many open event streams.')
    }
    response.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      'Connection': 'keep-alive',
      'X-Accel-Buffering': 'no',
    })
    response.flushHeaders?.()
    const id = `sse-${++nextClientId}`
    const client = {
      id,
      res: response,
      deviceId: device.id,
      revoked: false,
      heartbeat: undefined,
    }
    client.heartbeat = setInterval(() => {
      if (response.destroyed) {
        cleanupClient(id)
        return
      }
      try { response.write(': ping\n\n') } catch { cleanupClient(id) }
    }, 20_000)
    client.heartbeat.unref?.()
    sseClients.set(id, client)
    request.on('close', () => cleanupClient(id))
    response.on('error', () => cleanupClient(id))
    try {
      const snapshot = await bridge.getSnapshot({ maxAgeMs: 0 })
      if (sseClients.has(id)) response.write(formatSse(snapshot))
    } catch (error) {
      cleanupClient(id)
      throw error
    }
  }

  return {
    server,
    /**
     * @returns {Promise<{host: string, port: number}>}
     */
    listen() {
      return new Promise((resolve, reject) => {
        const onError = error => { server.off('listening', onListening); reject(error) }
        const onListening = () => {
          server.off('error', onError)
          server.startedAt = new Date().toISOString()
          const address = server.address()
          resolve({
            host: config.listenHost,
            port: typeof address === 'object' && address !== null ? address.port : config.listenPort,
          })
        }
        server.once('error', onError)
        server.once('listening', onListening)
        server.listen(config.listenPort, config.listenHost)
      })
    },
    async close() {
      if (closed) return
      closed = true
      offSnapshot()
      for (const id of [...sseClients.keys()]) cleanupClient(id)
      await new Promise(resolve => {
        server.close(() => resolve(undefined))
        server.closeAllConnections?.()
      })
    },
    closeDeviceStreams,
    broadcastSnapshot,
    get status() { return adminStatus() },
  }
}

export function normalizeBasePath(basePath) {
  if (typeof basePath !== 'string') return ''
  let value = basePath.trim()
  if (value === '' || value === '/') return ''
  if (!value.startsWith('/')) value = `/${value}`
  value = value.replace(/\/+$/, '')
  if (value.includes('?') || value.includes('#')) throw new Error('dsh-mobile-bridge: basePath must be a URL path without query or fragment')
  return value
}

/**
 * @param {string} value
 */
function decodePathPart(value) {
  try {
    return decodeURIComponent(value)
  } catch {
    throw new HttpFailure(400, 'bad_request', 'Invalid URL path encoding.')
  }
}

/**
 * Convert a DSH controller error into a stable mobile API failure.
 * @param {any} error
 */
function conversationFailure(error) {
  if (error instanceof HttpFailure) return error
  const code = typeof error?.code === 'string' ? error.code : ''
  const detail = typeof error?.message === 'string' ? error.message.slice(0, 220) : ''
  if (code === 'session/not-found' || code === 'subagent/not-found' || error?.name === 'NotFoundError') {
    return new HttpFailure(404, 'session_not_found', 'This task session is no longer available on the desktop.')
  }
  if (code === 'workspace/not-found') {
    return new HttpFailure(404, 'workspace_not_found', 'This workspace is no longer available on the desktop.')
  }
  if (code.includes('IMAGE') || code.includes('ATTACH') || String(error?.name || '').includes('Attachment')) {
    return new HttpFailure(422, 'image_rejected', detail || 'DSH rejected one or more images.')
  }
  if (code === 'session/conflict' || code === 'agent-preset/conflict') {
    return new HttpFailure(409, 'session_conflict', 'DSH could not create a task in this workspace. Refresh and try again.')
  }
  if (code === 'gateway/bad-request' || code === 'session/invalid-time-zone') {
    return new HttpFailure(400, 'bad_request', detail || 'DSH rejected this conversation request.')
  }
  if (code === 'session/agent-busy') {
    return new HttpFailure(409, 'agent_busy', detail || 'DSH could not accept this message at the moment.')
  }
  if (code === 'runtime_not_live') {
    return new HttpFailure(409, 'runtime_not_live', detail || 'This task must be live on the desktop before changing its permission preset.')
  }
  if (code === 'runtime_unavailable' || code === 'craft_unavailable') {
    return new HttpFailure(503, code, detail || 'This runtime control is unavailable on the desktop.')
  }
  if (code === 'craft_invalid_change') {
    return new HttpFailure(400, code, detail || 'DSH rejected this runtime control value.')
  }
  if (code === 'ABORT_ERR' || error?.name === 'TimeoutError' || error?.name === 'AbortError') {
    return new HttpFailure(504, 'dsh_timeout', 'DSH did not respond in time. Check the desktop and try again.')
  }
  return new HttpFailure(502, 'dsh_error', detail || 'DSH could not complete this conversation request.')
}

/** @param {any} error */
function deliverableFailure(error) {
  if (error instanceof HttpFailure) return error
  const code = typeof error?.code === 'string' ? error.code : ''
  if (code === 'deliverables_unavailable') {
    return new HttpFailure(503, 'deliverables_unavailable', 'The desktop file service is not available.')
  }
  if (code === 'session/not-found' || code === 'subagent/not-found' || error?.name === 'NotFoundError') {
    return new HttpFailure(404, 'session_not_found', 'This task session is no longer available on the desktop.')
  }
  if (code === 'workspace-file/too-large' || code === 'FS_TOO_LARGE') {
    return new HttpFailure(502, 'deliverable_read_failed', 'The desktop could not return the requested file range. Refresh and retry the download.')
  }
  if (code === 'deliverable_not_found' || code.startsWith('workspace-file/')
    || code === 'ENOENT' || code === 'ENOTDIR' || code === 'FS_NOT_FOUND') {
    return new HttpFailure(404, 'deliverable_not_found', 'This deliverable is no longer available. Refresh the deliverable list.')
  }
  if (code === 'ABORT_ERR' || error?.name === 'TimeoutError' || error?.name === 'AbortError') {
    return new HttpFailure(504, 'dsh_timeout', 'The desktop did not finish reading this file in time. Try again.')
  }
  return new HttpFailure(502, 'deliverable_read_failed', 'The desktop could not read this deliverable. Check that it still exists and retry.')
}

/** @param {string} fileName */
function contentTypeFor(fileName) {
  const lower = fileName.toLowerCase()
  const dot = lower.lastIndexOf('.')
  const extension = dot >= 0 ? lower.slice(dot) : ''
  switch (extension) {
    case '.md': return 'text/markdown; charset=utf-8'
    case '.txt': return 'text/plain; charset=utf-8'
    case '.json': return 'application/json; charset=utf-8'
    case '.csv': return 'text/csv; charset=utf-8'
    case '.pdf': return 'application/pdf'
    case '.png': return 'image/png'
    case '.jpg':
    case '.jpeg': return 'image/jpeg'
    case '.webp': return 'image/webp'
    case '.zip': return 'application/zip'
    case '.doc': return 'application/msword'
    case '.docx': return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
    case '.xls': return 'application/vnd.ms-excel'
    case '.xlsx': return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
    case '.ppt': return 'application/vnd.ms-powerpoint'
    case '.pptx': return 'application/vnd.openxmlformats-officedocument.presentationml.presentation'
    case '.hap': return 'application/octet-stream'
    default: return 'application/octet-stream'
  }
}

/** @param {string} fileName */
function contentDisposition(fileName) {
  const original = String(fileName).replace(/[\r\n]/g, '').trim() || 'deliverable'
  const fallback = original.replace(/[^\x20-\x7E]/g, '_').replace(/["\\]/g, '_').slice(0, 140) || 'deliverable'
  const encoded = encodeURIComponent(original)
    .replace(/['()*]/g, character => '%' + character.charCodeAt(0).toString(16).toUpperCase())
  return `attachment; filename="${fallback}"; filename*=UTF-8''${encoded}`
}

/**
 * Decide whether a mobile request arrived over a trusted path. Direct loopback
 * traffic is the intended deployment (the HTTPS reverse proxy runs locally).
 * Other peers are refused unless the operator explicitly opted into LAN use or
 * trusts a TLS-terminating proxy's X-Forwarded-Proto header.
 * @param {{ socket: { remoteAddress?: string }, headers: Record<string, any> }} request
 * @param {{ allowInsecureLan?: boolean, trustProxyHeaders?: boolean }} config
 */
export function isSecureRequest(request, config) {
  if (isLoopback(request.socket?.remoteAddress)) return true
  if (config.allowInsecureLan === true) return true
  if (config.trustProxyHeaders === true) {
    const forwarded = String(request.headers?.['x-forwarded-proto'] || '').split(',')[0].trim().toLowerCase()
    if (forwarded === 'https') return true
  }
  return false
}

/** @param {unknown} address */
function isLoopback(address) {
  if (typeof address !== 'string') return false
  return address === '127.0.0.1' || address === '::1' || address === '::ffff:127.0.0.1'
}

/** @param {import('node:http').IncomingMessage} request @param {string[]} methods */
function requireMethod(request, methods) {
  if (!methods.includes(request.method || 'GET')) {
    throw new HttpFailure(405, 'method_not_allowed', 'Method not allowed.', { Allow: methods.join(', ') })
  }
}

/** @param {string} a @param {string} b */
function safeEqual(a, b) {
  const left = createHash('sha256').update(a).digest()
  const right = createHash('sha256').update(b).digest()
  return timingSafeEqual(left, right)
}

/** @param {import('node:http').ServerResponse} response */
function setCommonHeaders(response) {
  response.setHeader('X-Content-Type-Options', 'nosniff')
  response.setHeader('Referrer-Policy', 'no-referrer')
  response.setHeader('X-Frame-Options', 'DENY')
}

/**
 * @param {import('node:http').ServerResponse} response
 * @param {number} status
 * @param {unknown} data
 * @param {Record<string, string>} [headers]
 */
function sendJson(response, status, data, headers = {}) {
  if (response.headersSent) return
  const body = JSON.stringify(data)
  response.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
    'Cache-Control': 'no-store',
    ...headers,
  })
  response.end(body)
}

/** @param {any} snapshot */
function formatSse(snapshot) {
  return `id: ${snapshot.revision}\nevent: snapshot\ndata: ${JSON.stringify(snapshot)}\n\n`
}

/** Validate the phone's base64 image parts before handing them to DSH's authoritative admission. */
function normalizeImageParts(raw) {
  if (raw === undefined) return []
  if (!Array.isArray(raw) || raw.length > 10) {
    throw new HttpFailure(400, 'invalid_images', 'images must be an array of at most 10 items.')
  }
  const result = []
  for (const item of raw) {
    if (!isRecord(item) || typeof item.mediaType !== 'string' || !ALLOWED_IMAGE_TYPES.includes(item.mediaType)) {
      throw new HttpFailure(415, 'unsupported_image_type', 'Only PNG, JPEG, WebP and GIF images are accepted.')
    }
    if (typeof item.data !== 'string' || item.data.length < 8 || item.data.length > 24 * 1024 * 1024
      || item.data.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(item.data)) {
      throw new HttpFailure(400, 'invalid_image_data', 'Image data must be non-empty canonical base64 within the upload bound.')
    }
    const name = typeof item.name === 'string'
      ? item.name.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 120)
      : ''
    result.push({ mediaType: item.mediaType, data: item.data, ...(name.length > 0 ? { name } : {}) })
  }
  return result
}

/** @param {import('node:http').IncomingMessage} request */
async function readJson(request, maxBytes = MAX_BODY_BYTES) {
  const chunks = []
  let size = 0
  for await (const chunk of request) {
    size += chunk.length
    if (size > maxBytes) {
      request.resume()
      throw new HttpFailure(413, 'body_too_large', 'JSON body exceeds the size limit.')
    }
    chunks.push(chunk)
  }
  if (size === 0) return {}
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'))
  } catch {
    throw new HttpFailure(400, 'invalid_json', 'Body must be valid JSON.')
  }
}
