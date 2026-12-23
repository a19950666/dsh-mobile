import { EventEmitter } from 'node:events'
import { ApprovalQueue } from './approval-queue.js'
import {
  BRIDGE_VERSION,
  PROTOCOL_VERSION,
  pickReason,
  summarizeToolArguments,
  toolLabel,
  truncateText,
} from './protocol.js'

/**
 * Product-level bridge state: turns DSH tasks and approval requests into one
 * versioned snapshot that HTTP handlers and SSE subscribers consume.
 */
export class MobileBridge extends EventEmitter {
  /** @type {any} */
  #cache
  /** @type {string | undefined} */
  #lastCanonical
  #revision = 0
  #refreshing
  #refreshAgain = false
  #refreshTimer
  #disposed = false
  #lastApprovals = []

  /**
   * @param {object} options
   * @param {import('./store.js').JsonStateStore} options.store
   * @param {{ collect(): Promise<any[]>, describeSession?(session: any): any, readConversation?(sessionId: string, options?: any): Promise<any>, sendMessage?(sessionId: string, text: string, mode?: string, clientRequestId?: string): Promise<any> }} options.taskSource
   * @param {number} options.fallbackTimeoutMs
   * @param {(error: unknown) => void} [options.onError]
   * @param {() => number} [options.now]
   */
  constructor({ store, taskSource, fallbackTimeoutMs, onError, now = Date.now }) {
    super()
    this.store = store
    this.taskSource = taskSource
    this.fallbackTimeoutMs = fallbackTimeoutMs
    this.onError = onError
    this.now = now
    this.balanceMonitor = undefined
    this.queue = new ApprovalQueue({
      fallbackTimeoutMs,
      onChange: () => { this.requestRefresh(25) },
      now,
    })
  }

  /**
   * DSH `approval/request` waterfall listener. Returning the outcome claims the
   * request; timing out delegates to the next answerer (the desktop UI).
   * @param {any} request
   * @param {() => Promise<any>} next
   */
  handleApproval(request, next) {
    const session = request?.agent?.session
    const sessionId = session === undefined ? undefined : String(session.id)
    const meta = this.#describeSession(session)
    const toolName = String(request?.toolName || 'unknown')
    const call = findToolCall(session, request?.callId)
    const summary = summarizeToolArguments(call?.arguments)
    const view = {
      kind: 'permission',
      sessionId,
      sessionTitle: meta.sessionTitle,
      workspaceId: meta.workspaceId,
      workspaceTitle: meta.workspaceTitle,
      toolName,
      toolLabel: toolLabel(toolName),
      reason: pickReason(request) ?? '该操作需要你的确认后才能继续。',
      callId: request?.callId === undefined ? undefined : String(request.callId),
      argsText: summary.text,
      signal: request?.signal,
    }
    const pending = this.queue.add(view, next)
    return pending.promise
  }

  /**
   * Admin-only safe connectivity check. It never calls a tool or executes a
   * command, and its approval promise always resolves to `'unavailable'`.
   * @param {string | undefined} reason
   */
  createTestApproval(reason) {
    const view = {
      kind: 'test',
      sessionId: null,
      sessionTitle: '连通性测试',
      workspaceId: null,
      workspaceTitle: 'DSH 随行',
      toolName: 'connectivity_test',
      toolLabel: toolLabel('connectivity_test'),
      reason: truncateText(
        typeof reason === 'string' && reason.trim() !== ''
          ? reason
          : '这是一条手机端连通性测试，不会执行任何命令。请选择“允许一次”或“拒绝”。',
        600,
      ),
      argsText: undefined,
    }
    return this.queue.add(view, () => Promise.resolve('unavailable')).id
  }

  /**
   * Read human-visible conversation text for an existing task.
   * @param {string} sessionId
   * @param {{ limit?: number, beforeSeq?: number }} [options]
   */
  async readConversation(sessionId, options) {
    if (typeof this.taskSource.readConversation !== 'function') {
      throw new Error('conversation sync is unavailable')
    }
    return this.taskSource.readConversation(sessionId, options)
  }

  /**
   * Send a follow-up message so DSH continues the task conversation. The
   * message text is never written to the bridge audit; only the fact that a
   * paired device continued a task is recorded.
   * @param {string} sessionId
   * @param {string} text
   * @param {'queue' | 'steer'} mode
   * @param {string | undefined} clientRequestId
   * @param {{ id: string, name: string }} device
   */
  async sendMessage(sessionId, text, mode, clientRequestId, device, images = []) {
    if (typeof this.taskSource.sendMessage !== 'function') {
      throw new Error('conversation continue is unavailable')
    }
    const result = await this.taskSource.sendMessage(sessionId, text, mode, clientRequestId, images)
    if (result.accepted === true) {
      void this.store.audit({
        action: 'message_sent',
        sessionId,
        deviceId: device.id,
        deviceName: device.name,
        imageCount: Array.isArray(images) ? images.length : 0,
        outcome: 'accepted',
      })
      this.requestRefresh(0)
    }
    return result
  }

  /**
   * Create a new DSH task conversation and queue its first prompt.
   * @param {string | undefined} workspaceId
   * @param {string} text
   * @param {string | undefined} clientRequestId
   * @param {{ id: string, name: string }} device
   */
  async createTask(workspaceId, text, clientRequestId, device, images = []) {
    if (typeof this.taskSource.createTask !== 'function') {
      throw new Error('task creation is unavailable')
    }
    const result = await this.taskSource.createTask({ workspaceId, text, clientRequestId, images })
    if (result.accepted === true) {
      void this.store.audit({
        action: 'task_created',
        sessionId: result.sessionId,
        workspaceId: result.workspaceId ?? undefined,
        deviceId: device.id,
        deviceName: device.name,
        imageCount: Array.isArray(images) ? images.length : 0,
        outcome: 'accepted',
      })
      this.requestRefresh(0)
    }
    return result
  }

  /**
   * Stop the live turn of an existing DSH task from the paired phone.
   * @param {string} sessionId
   * @param {{ id: string, name: string }} device
   */
  async cancelTask(sessionId, device) {
    if (typeof this.taskSource.cancelTask !== 'function') {
      throw new Error('task cancellation is unavailable')
    }
    const result = await this.taskSource.cancelTask(sessionId)
    if (result.accepted === true) {
      void this.store.audit({
        action: 'task_stop_requested',
        sessionId,
        deviceId: device.id,
        deviceName: device.name,
        outcome: 'accepted',
      })
      this.requestRefresh(0)
    }
    return result
  }

  /** Available preset/model choices for the phone runtime menus. */
  async getRuntimeControls(sessionId) {
    if (typeof this.taskSource.getRuntimeControls !== 'function') return { sessionId, permissionOptions: [], models: [] }
    const result = await this.taskSource.getRuntimeControls(sessionId)
    return {
      sessionId,
      permissionOptions: Array.isArray(result?.permissionOptions) ? result.permissionOptions : [],
      models: Array.isArray(result?.models) ? result.models : [],
    }
  }

  async setSessionPermission(sessionId, preset, device) {
    if (typeof this.taskSource.setPermission !== 'function') throw Object.assign(new Error('Permission presets are unavailable.'), { code: 'runtime_unavailable' })
    const result = await this.taskSource.setPermission(sessionId, preset)
    if (result?.ok === true) {
      void this.store.audit({ action: 'runtime_permission_changed', sessionId, deviceId: device.id, deviceName: device.name, value: preset, outcome: 'changed' })
      this.requestRefresh(0)
    }
    return result
  }

  async setSessionModel(sessionId, selection, device) {
    if (typeof this.taskSource.setModel !== 'function') throw Object.assign(new Error('Session model selection is unavailable.'), { code: 'runtime_unavailable' })
    const result = await this.taskSource.setModel(sessionId, selection)
    if (result?.ok === true) {
      void this.store.audit({
        action: 'runtime_model_changed', sessionId, deviceId: device.id, deviceName: device.name,
        value: `${selection.provider}/${selection.model}${selection.reasoningEffort ? '/' + selection.reasoningEffort : ''}`, outcome: 'changed',
      })
      this.requestRefresh(0)
    }
    return result
  }

  async setCraftBridge(enabled, device) {
    if (typeof this.taskSource.setCraftBridge !== 'function') throw Object.assign(new Error('Craft Anything is unavailable.'), { code: 'craft_unavailable' })
    const result = await this.taskSource.setCraftBridge(enabled)
    if (result?.ok === true) {
      void this.store.audit({ action: 'runtime_craft_bridge_changed', deviceId: device.id, deviceName: device.name, value: enabled ? 'on' : 'off', outcome: 'changed' })
      this.requestRefresh(0)
    }
    return result
  }

  async setCraftMode(mode, device) {
    if (typeof this.taskSource.setCraftMode !== 'function') throw Object.assign(new Error('Craft Anything is unavailable.'), { code: 'craft_unavailable' })
    const result = await this.taskSource.setCraftMode(mode)
    if (result?.ok === true) {
      void this.store.audit({ action: 'runtime_craft_mode_changed', deviceId: device.id, deviceName: device.name, value: mode, outcome: 'changed' })
      this.requestRefresh(0)
    }
    return result
  }

  /** Read the signed-in DSH account's wallet balances (no credentials/profile). */
  async getAccountBalance() {
    if (typeof this.taskSource.readAccountBalance !== 'function') {
      return { status: 'unavailable', wallets: [] }
    }
    const result = await this.taskSource.readAccountBalance()
    return {
      status: typeof result?.status === 'string' ? result.status : 'failed',
      wallets: Array.isArray(result?.wallets) ? result.wallets : [],
      topUpUrl: typeof result?.topUpUrl === 'string' && /^https:\/\//i.test(result.topUpUrl) ? result.topUpUrl : '',
    }
  }

  /** Update low-balance alert settings owned by the desktop monitor. */
  async updateBalanceAlertSettings(settings, device) {
    if (this.balanceMonitor === undefined) throw new Error('balance alert monitor is unavailable')
    const state = await this.balanceMonitor.updateSettings({
      ...(typeof settings?.enabled === 'boolean' ? { enabled: settings.enabled } : {}),
      ...(settings?.thresholdCny !== undefined ? { thresholdCny: settings.thresholdCny } : {}),
    })
    void this.store.audit({
      action: 'balance_alert_settings_changed',
      enabled: state.enabled,
      thresholdCny: state.thresholdCny,
      deviceId: device.id,
      deviceName: device.name,
      outcome: 'updated',
    })
    this.requestRefresh(0)
    return state
  }

  /** Safe deployment limits for mobile image selection. */
  getImagePolicy() {
    if (typeof this.taskSource.getImagePolicy !== 'function') {
      return { maxImageBytes: 0, maxImagesPerMessage: 0, maxMessageImageBytes: 0, maxImagePixels: 0, maxImageDimension: 0, mediaTypes: [] }
    }
    return this.taskSource.getImagePolicy()
  }

  /** Read an image persisted in this session. */
  async readAttachment(sessionId, attachmentId) {
    if (typeof this.taskSource.readAttachment !== 'function') return { ok: false, code: 'attachment_not_found' }
    return this.taskSource.readAttachment(sessionId, attachmentId)
  }

  /**
   * List final deliverable files explicitly presented by DSH in this task.
   * Returns metadata only; host paths stay on the desktop.
   * @param {string} sessionId
   */
  async listDeliverables(sessionId) {
    if (typeof this.taskSource.listDeliverables !== 'function') {
      throw new Error('deliverable sync is unavailable')
    }
    return this.taskSource.listDeliverables(sessionId)
  }

  /**
   * Read one presented deliverable after re-verifying its event coordinates.
   * @param {string} sessionId
   * @param {number} seq
   * @param {number} index
   */
  async readDeliverable(sessionId, seq, index) {
    if (typeof this.taskSource.readDeliverable !== 'function') {
      throw new Error('deliverable download is unavailable')
    }
    return this.taskSource.readDeliverable(sessionId, seq, index)
  }

  /** Unified list of presented deliverables and generated/modified workspace files. */
  async listFiles(sessionId) {
    if (typeof this.taskSource.listFiles !== 'function') return this.listDeliverables(sessionId)
    return this.taskSource.listFiles(sessionId)
  }

  /** Read a presented or changed file by verified event coordinates. */
  async readSessionFile(sessionId, source, seq, index) {
    if (typeof this.taskSource.readSessionFile !== 'function') {
      return source === 'presented' ? this.readDeliverable(sessionId, seq, index) : { ok: false, code: 'deliverable_not_found' }
    }
    return this.taskSource.readSessionFile(sessionId, source, seq, index)
  }

  /**
   * @param {string} id
   * @param {'allow' | 'reject'} decision
   * @param {{ id: string, name: string }} device
   */
  decide(id, decision, device) {
    const before = this.queue.list().find(entry => entry.id === id)
    const result = this.queue.decide(id, decision)
    if (result.ok) {
      void this.store.audit({
        action: decision === 'allow' ? 'approval_allowed' : 'approval_rejected',
        approvalId: id,
        toolName: before?.toolName,
        sessionId: before?.sessionId ?? undefined,
        deviceId: device.id,
        deviceName: device.name,
        outcome: result.outcome,
      })
      this.requestRefresh(0)
    }
    return result
  }

  #describeSession(session) {
    if (!session) {
      return { sessionTitle: '未知会话', workspaceId: null, workspaceTitle: '未归入工作区' }
    }
    try {
      const meta = this.taskSource.describeSession?.(session)
      if (meta) return meta
    } catch {
      // Presentation metadata must never prevent a permission request arriving.
    }
    const cached = this.#cache?.payload?.tasks?.find(task => task.sessionId === String(session.id))
    if (cached) {
      return {
        sessionTitle: cached.sessionTitle,
        workspaceId: cached.workspaceId,
        workspaceTitle: cached.workspaceTitle,
      }
    }
    return { sessionTitle: '未命名会话', workspaceId: null, workspaceTitle: '未归入工作区' }
  }

  /** Debounced recomputation used by DSH event subscriptions and queue changes. */
  requestRefresh(delayMs = 80) {
    if (this.#disposed) return
    if (this.#refreshTimer !== undefined) clearTimeout(this.#refreshTimer)
    this.#refreshTimer = setTimeout(() => {
      this.#refreshTimer = undefined
      void this.refreshNow().catch(error => this.onError?.(error))
    }, delayMs)
    this.#refreshTimer.unref?.()
  }

  /**
   * Recompute tasks and publish a new revision only when serialized content
   * changed. Concurrent callers share one in-flight build.
   */
  refreshNow() {
    if (this.#disposed) return Promise.resolve(this.#currentSnapshot())
    if (this.#refreshing !== undefined) {
      this.#refreshAgain = true
      return this.#refreshing
    }
    this.#refreshing = this.#buildAndPublish().finally(() => {
      this.#refreshing = undefined
      if (this.#refreshAgain && !this.#disposed) {
        this.#refreshAgain = false
        this.requestRefresh(0)
      }
    })
    return this.#refreshing
  }

  async #buildAndPublish() {
    const rawTasks = await this.taskSource.collect()
    const approvals = this.queue.list().map(entry => presentApproval(entry))
    const waitingSessions = new Set(
      approvals
        .filter(item => item.kind === 'permission' && item.sessionId)
        .map(item => item.sessionId),
    )
    const tasks = (Array.isArray(rawTasks) ? rawTasks : []).map(task => ({
      ...task,
      waitingApproval: waitingSessions.has(task.sessionId),
      state: waitingSessions.has(task.sessionId) ? 'waiting_approval' : task.running ? 'running' : 'idle',
    }))
    const payload = {
      protocol: PROTOCOL_VERSION,
      bridgeVersion: BRIDGE_VERSION,
      approvalFallbackMs: this.fallbackTimeoutMs,
      tasks,
      approvals,
      balanceAlert: this.balanceMonitor?.getState?.() ?? null,
    }
    const canonical = JSON.stringify(payload)
    const changed = canonical !== this.#lastCanonical
    if (changed) {
      this.#revision += 1
      this.#lastCanonical = canonical
    }
    this.#lastApprovals = approvals
    this.#cache = { payload, at: this.now() }
    const snapshot = this.#currentSnapshot()
    if (changed && !this.#disposed) this.emit('snapshot', snapshot)
    return snapshot
  }

  /**
   * Current snapshot. A very short cache coalesces bursts of REST and SSE
   * readers without delaying approval arrivals.
   * @param {{ maxAgeMs?: number }} [options]
   */
  async getSnapshot({ maxAgeMs = 400 } = {}) {
    if (this.#cache !== undefined && this.now() - this.#cache.at <= maxAgeMs) {
      return this.#currentSnapshot()
    }
    return this.refreshNow()
  }

  #currentSnapshot() {
    if (this.#cache === undefined) {
      return {
        protocol: PROTOCOL_VERSION,
        bridgeVersion: BRIDGE_VERSION,
        revision: this.#revision,
        serverTime: this.now(),
        approvalFallbackMs: this.fallbackTimeoutMs,
        tasks: [],
        approvals: [],
        balanceAlert: this.balanceMonitor?.getState?.() ?? null,
      }
    }
    return { ...this.#cache.payload, revision: this.#revision, serverTime: this.now() }
  }

  /** True while a fresh serialized snapshot is not yet available. */
  get hasSnapshot() {
    return this.#cache !== undefined
  }

  dispose() {
    if (this.#disposed) return
    this.#disposed = true
    if (this.#refreshTimer !== undefined) clearTimeout(this.#refreshTimer)
    this.queue.disposeAll()
  }
}

/**
 * @param {any} entry
 */
function presentApproval(entry) {
  return {
    id: entry.id,
    kind: entry.kind ?? 'permission',
    sessionId: entry.sessionId ?? null,
    sessionTitle: entry.sessionTitle ?? '未命名会话',
    workspaceId: entry.workspaceId ?? null,
    workspaceTitle: entry.workspaceTitle ?? '未归入工作区',
    toolName: entry.toolName,
    toolLabel: entry.toolLabel,
    reason: entry.reason,
    callId: entry.callId,
    argsText: entry.argsText,
    createdAt: entry.createdAt,
    fallbackAt: entry.fallbackAt,
  }
}

/**
 * Locate the tool call correlated with an approval inside the live session log.
 * Only the already-presented call's arguments are copied for phone display.
 * @param {any} session
 * @param {unknown} callId
 */
function findToolCall(session, callId) {
  if (!session || callId === undefined || typeof session.snapshotEvents !== 'function') return undefined
  try {
    const events = session.snapshotEvents()
    for (let index = events.length - 1; index >= Math.max(0, events.length - 2000); index--) {
      const event = events[index]
      if (event?.type === 'tool/call' && event.data?.callId === callId) return event.data
    }
  } catch {
    // Missing argument context is non-fatal; the phone still shows tool + reason.
  }
  return undefined
}
