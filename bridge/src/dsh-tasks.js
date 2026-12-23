import { randomUUID } from 'node:crypto'
import { basename, isAbsolute, relative, resolve as resolvePath } from 'node:path'
import { TODO_TEXT_LIMIT, truncateText } from './protocol.js'
import {
  conversationMessagesFromEvents,
  conversationProgressFromEvents,
  sessionMetricsFromProjections,
} from './domain/conversation-presenter.js'
import { permissionLabel, runtimeFromEvents } from './domain/runtime-presenter.js'
import { readCraftStatus } from './craft-status.js'
import { updateCraftState } from './craft-control.js'

export {
  conversationMessagesFromEvents,
  conversationProgressFromEvents,
  sessionMetricsFromProjections,
} from './domain/conversation-presenter.js'
export { runtimeFromEvents } from './domain/runtime-presenter.js'

const COLD_HISTORY_PAGE_MESSAGES = 160
const COLD_HISTORY_MAX_PAGES = 3
const COLD_DELIVERABLE_PAGE_MESSAGES = 240
const COLD_DELIVERABLE_MAX_PAGES = 6
const MAX_DELIVERABLES = 50
let fileReadChunkBytes = 1024 * 1024

/**
 * Read a verified regular file with bounded DSH range requests. There is no
 * total-file cap: every chunk advances by its actual byte count until EOF.
 */
async function readAllBytes(workspaceFiles, scope, absolutePath) {
  const chunks = []
  let offset = 0
  let total = 0
  let expected = null
  for (;;) {
    let result
    for (;;) {
      try {
        result = await workspaceFiles.readBytes(
          scope, absolutePath, { range: { offset, length: fileReadChunkBytes } }, AbortSignal.timeout(60_000))
        break
      } catch (error) {
        // DSH versions cap one range request differently. Shrink only the
        // transport chunk; the total file has no cap.
        if ((error?.code === 'workspace-file/too-large' || error?.code === 'FS_TOO_LARGE')
          && fileReadChunkBytes > 64 * 1024) {
          fileReadChunkBytes = Math.floor(fileReadChunkBytes / 2)
          continue
        }
        throw error
      }
    }
    if (!(result?.data instanceof Uint8Array)) {
      throw Object.assign(new Error('DSH returned invalid file data.'), { code: 'deliverables_unavailable' })
    }
    if (Number.isSafeInteger(result.bytes) && result.bytes >= 0) expected = result.bytes
    if (result.data.byteLength === 0) {
      if (result.eof === true || (expected !== null && offset >= expected)) break
      throw Object.assign(new Error('DSH returned an incomplete file range.'), { code: 'deliverables_unavailable' })
    }
    chunks.push(result.data)
    total += result.data.byteLength
    offset += result.data.byteLength
    if (result.eof === true || (expected !== null && offset >= expected)) break
  }
  const data = new Uint8Array(total)
  let position = 0
  for (const chunk of chunks) {
    data.set(chunk, position)
    position += chunk.byteLength
  }
  return data
}

/** Effective permission preset of a live session, resolved through DSH's catalog when available. */
function livePermission(ctx, session) {
  try {
    const service = typeof ctx.get === 'function' ? ctx.get('permissionPresets') : ctx.permissionPresets
    if (typeof service?.current !== 'function') return null
    const id = service.current(session)
    if (typeof id !== 'string' || id.length === 0) return null
    let label = ''
    try {
      const option = service.optionOf?.(id)
      // The live catalog's display property has varied between builds; ignore a
      // raw id echo so the shared pure presenter can localize known presets.
      for (const candidate of [option?.label, option?.name, option?.title]) {
        if (typeof candidate === 'string' && candidate.length > 0 && candidate !== id) {
          label = candidate
          break
        }
      }
    } catch {
      label = ''
    }
    return { id: truncateText(id, 40), label: truncateText(label, 40) }
  } catch {
    return null
  }
}

/**
 * Read-only adapter from DSH's live + persisted sessions to the mobile task
 * model, plus the two explicit conversation operations. Host paths never leave
 * the desktop process.
 *
 * History is derived from durable `todo/write` + `turn/start` session events:
 * the latest snapshot of each turn is kept. DSH's `todos` projection resets at
 * `turn/start`, so the event log is the only complete source for past lists.
 *
 * @param {any} ctx
 * @param {{ maxSessions?: number, maxHistoryTurns?: number }} [options]
 */
export function createDshTaskSource(ctx, { maxSessions = 24, maxHistoryTurns = 8 } = {}) {
  /** @type {Map<string, { updatedAt: number, history: any[] }>} */
  const coldHistoryCache = new Map()
  /** @type {Map<string, { updatedAt: number, events: any[] }>} */
  const coldDeliverableCache = new Map()

  const describeSession = session => {
    const sessionId = String(session.id)
    const workspace = workspaceFor(ctx, sessionId)
    let title = '未命名会话'
    try {
      const projected = ctx.sessionProjections.getProjections(session, ['title'])
      if (typeof projected?.values?.title === 'string' && projected.values.title.trim() !== '') {
        title = truncateText(projected.values.title.trim(), 120)
      }
    } catch {
      // The generic title is still more useful than dropping the request.
    }
    return {
      sessionTitle: title,
      workspaceId: workspace?.id ?? null,
      workspaceTitle: workspace ? truncateText(workspace.title || '未命名工作区', 80) : '未归入工作区',
    }
  }

  async function historyFor(summary, liveSession) {
    const sessionId = String(summary.sessionId)
    if (liveSession !== undefined && typeof liveSession.snapshotEvents === 'function') {
      try {
        return extractTurnTodoHistory(liveSession.snapshotEvents())
      } catch {
        return []
      }
    }
    const updatedAt = Number(summary.updatedAt) || 0
    const cached = coldHistoryCache.get(sessionId)
    if (cached !== undefined && cached.updatedAt === updatedAt) return cached.history
    try {
      const history = await readColdHistory(sessionId)
      coldHistoryCache.set(sessionId, { updatedAt, history })
      if (coldHistoryCache.size > 100) {
        const oldest = coldHistoryCache.keys().next().value
        if (oldest !== undefined) coldHistoryCache.delete(oldest)
      }
      return history
    } catch {
      return []
    }
  }

  async function readColdHistory(sessionId) {
    let collected = []
    let beforeSeq
    for (let pageIndex = 0; pageIndex < COLD_HISTORY_MAX_PAGES; pageIndex++) {
      /** @type {any} */
      const options = {
        address: { kind: 'session', sessionId },
        maxMessages: COLD_HISTORY_PAGE_MESSAGES,
      }
      if (beforeSeq !== undefined) options.beforeSeq = beforeSeq
      const page = await ctx.sessionController.events(options, AbortSignal.timeout(3500))
      const events = pageEvents(page)
      if (events.length === 0) break
      collected = events.concat(collected)
      if (page?.hasMore !== true) break
      if (extractTurnTodoHistory(collected).length >= maxHistoryTurns) break
      const firstSeq = Number(events[0]?.seq)
      if (!Number.isFinite(firstSeq) || firstSeq <= 0) break
      beforeSeq = firstSeq
    }
    return extractTurnTodoHistory(collected)
  }

  async function eventsForDeliverables(sessionId) {
    const liveSession = ctx.sessions.get(sessionId)
    if (liveSession !== undefined && typeof liveSession.snapshotEvents === 'function') {
      return liveSession.snapshotEvents()
    }
    let updatedAt = 0
    try {
      const summaryList = await ctx.sessionController.list({}, AbortSignal.timeout(4000))
      const summary = (Array.isArray(summaryList?.items) ? summaryList.items : [])
        .find(item => String(item?.sessionId) === sessionId)
      updatedAt = Number(summary?.updatedAt) || 0
    } catch {
      updatedAt = 0
    }
    const cached = coldDeliverableCache.get(sessionId)
    if (cached !== undefined && updatedAt > 0 && cached.updatedAt === updatedAt) return cached.events
    let collected = []
    let beforeSeq
    for (let pageIndex = 0; pageIndex < COLD_DELIVERABLE_MAX_PAGES; pageIndex++) {
      /** @type {any} */
      const options = {
        address: { kind: 'session', sessionId },
        maxMessages: COLD_DELIVERABLE_PAGE_MESSAGES,
      }
      if (beforeSeq !== undefined) options.beforeSeq = beforeSeq
      const page = await ctx.sessionController.events(options, AbortSignal.timeout(5000))
      const events = pageEvents(page)
      if (events.length === 0) break
      collected = events.concat(collected)
      if (page?.hasMore !== true) break
      const firstSeq = Number(events[0]?.seq)
      if (!Number.isFinite(firstSeq) || firstSeq <= 0) break
      beforeSeq = firstSeq
    }
    if (updatedAt > 0) {
      coldDeliverableCache.set(sessionId, { updatedAt, events: collected })
      if (coldDeliverableCache.size > 100) {
        const oldest = coldDeliverableCache.keys().next().value
        if (oldest !== undefined) coldDeliverableCache.delete(oldest)
      }
    }
    return collected
  }

  return {
    describeSession,

    async collect() {
      const summaryList = await ctx.sessionController.list({}, AbortSignal.timeout(5000))
      const summaries = (Array.isArray(summaryList?.items) ? summaryList.items : [])
        .filter(summary => summary && summary.blank !== true && summary.origin === undefined)
        .sort((a, b) => Number(b.updatedAt || 0) - Number(a.updatedAt || 0))
        .slice(0, Math.max(maxSessions * 3, maxSessions + 8))

      /** @type {any[]} */
      const tasks = []
      for (const summary of summaries) {
        if (tasks.length >= maxSessions) break
        const sessionId = String(summary.sessionId)
        const workspace = workspaceFor(ctx, sessionId)
        const liveSession = ctx.sessions.get(sessionId)
        let values = {}
        if (liveSession !== undefined) {
          try {
            values = ctx.sessionProjections.getProjections(liveSession, ['todos', 'title'])?.values ?? {}
          } catch {
            values = {}
          }
        } else {
          try {
            const projection = await ctx.sessionController.projections(
              { sessionId },
              AbortSignal.timeout(2500),
            )
            if (projection?.values && typeof projection.values === 'object') values = projection.values
          } catch {
            values = {}
          }
        }

        const hasProjectedList = Array.isArray(values.todos)
        const currentTodos = hasProjectedList ? normalizeTodos(values.todos) : []
        const currentCounts = countTodos(currentTodos)
        const running = Boolean(summary.running) || ctx.agents?.get?.(sessionId)?.status === 'running'

        const turnSnapshots = await historyFor(summary, liveSession)
        let lastTurnOutcome = null
        if (liveSession !== undefined && typeof liveSession.snapshotEvents === 'function') {
          try {
            lastTurnOutcome = extractLastTurnOutcome(liveSession.snapshotEvents())
          } catch {
            lastTurnOutcome = null
          }
        }
        let historicalTurns = turnSnapshots
        if (hasProjectedList) {
          // The projection mirrors the latest todo/write. Do not show that same
          // snapshot twice: current list above, older turns as history.
          const currentCanonical = JSON.stringify(currentTodos)
          for (let index = historicalTurns.length - 1; index >= 0; index--) {
            if (JSON.stringify(historicalTurns[index].todos) === currentCanonical) {
              historicalTurns = historicalTurns.filter((_, candidate) => candidate !== index)
              break
            }
          }
        }
        const history = [...historicalTurns]
          .sort((a, b) => b.turn - a.turn)
          .slice(0, maxHistoryTurns)
          .map(entry => ({
            id: `${sessionId}:turn:${entry.turn}`,
            turn: entry.turn,
            capturedAt: entry.capturedAt,
            todos: entry.todos,
            counts: entry.counts,
          }))

        // WorkBuddy-style task list: every ordinary conversation is a task,
        // even when it has no todo list. Todo progress/history are optional
        // rich metadata on top of the conversation, not the visibility gate.

        // Backward compatibility for already-installed 1.0.0 clients: when the
        // new turn has not produced a todo list yet, they still render `todos`.
        // New clients see `todosAreHistory` and show this under History instead.
        let publicTodos = currentTodos
        let publicCounts = currentCounts
        let publicCurrentTask = currentTodos.find(item => item.status === 'in_progress')?.content
        let todosAreHistory = false
        if (publicTodos.length === 0 && history.length > 0) {
          publicTodos = history[0].todos
          publicCounts = history[0].counts
          publicCurrentTask = undefined
          todosAreHistory = true
        }

        const summaryTitle = summary.projections?.values?.title
        const projectedTitle = values.title
        const sessionTitle = cleanTitle(
          typeof projectedTitle === 'string' && projectedTitle.trim() !== ''
            ? projectedTitle
            : typeof summaryTitle === 'string' && summaryTitle.trim() !== ''
              ? summaryTitle
              : undefined,
        )
        tasks.push({
          id: sessionId,
          sessionId,
          sessionTitle,
          workspaceId: workspace?.id ?? null,
          workspaceTitle: workspace ? truncateText(workspace.title || '未命名工作区', 80) : '未归入工作区',
          running,
          state: running ? 'running' : 'idle',
          waitingApproval: false,
          todos: publicTodos,
          counts: publicCounts,
          currentTask: publicCurrentTask,
          todosAreHistory,
          history,
          lastTurnKind: lastTurnOutcome?.kind ?? null,
          lastTurnEndedAt: lastTurnOutcome?.endedAt ?? 0,
          updatedAt: Number(summary.updatedAt) || Date.now(),
        })
      }
      return tasks.sort((a, b) => {
        const priority = (task => task.running ? 0 : 1)
        return priority(a) - priority(b) || b.updatedAt - a.updatedAt
      })
    },

    /**
     * Read human-visible conversation text for one session. This is explicit:
     * task snapshots never include chat history by default.
     * @param {string} sessionId
     * @param {{ limit?: number, beforeSeq?: number }} [options]
     */
    async readConversation(sessionId, { limit = 40, beforeSeq } = {}) {
      const bound = Math.min(100, Math.max(1, Math.floor(Number(limit) || 40)))
      const liveSession = ctx.sessions.get(sessionId)
      if (liveSession !== undefined && typeof liveSession.snapshotEvents === 'function') {
        const events = liveSession.snapshotEvents()
        const running = ctx.agents?.get?.(sessionId)?.status === 'running'
        const messages = conversationMessagesFromEvents(events)
        let metrics = null
        try {
          metrics = sessionMetricsFromProjections(
            ctx.sessionProjections?.getProjections?.(liveSession, ['sessionStats', 'tokenUsage', 'contextPressure'])?.values,
          )
        } catch {
          metrics = null
        }
        const eligible = Number.isFinite(beforeSeq) && beforeSeq > 0
          ? messages.filter(message => message.seq < beforeSeq)
          : messages
        const start = Math.max(0, eligible.length - bound)
        const page = eligible.slice(start)
        const hasMore = start > 0
        return {
          messages: page,
          hasMore,
          nextBeforeSeq: hasMore ? page[0].seq : undefined,
          running,
          progress: conversationProgressFromEvents(events, running),
          metrics,
          runtime: runtimeFromEvents(events, { permission: livePermission(ctx, liveSession), craft: readCraftStatus() }),
        }
      }
      /** @type {any} */
      const options = {
        address: { kind: 'session', sessionId },
        maxMessages: Math.min(400, Math.max(60, bound * 3)),
      }
      if (Number.isFinite(beforeSeq) && beforeSeq > 0) options.beforeSeq = beforeSeq
      const result = await ctx.sessionController.events(options, AbortSignal.timeout(5000))
      const events = pageEvents(result)
      const running = ctx.agents?.get?.(sessionId)?.status === 'running'
      const messages = conversationMessagesFromEvents(events)
      let metrics = null
      try {
        const projections = await ctx.sessionController.projections({ sessionId }, AbortSignal.timeout(2500))
        metrics = sessionMetricsFromProjections(projections?.values)
      } catch {
        metrics = null
      }
      const start = Math.max(0, messages.length - bound)
      const page = messages.slice(start)
      const hasMore = result?.hasMore === true || start > 0
      return {
        messages: page,
        hasMore,
        nextBeforeSeq: hasMore ? page[0]?.seq : undefined,
        running,
        progress: conversationProgressFromEvents(events, running),
        metrics,
        runtime: runtimeFromEvents(events, { craft: readCraftStatus() }),
      }
    },

    /**
     * Continue the task conversation through the supported Host controller.
     * This resumes a cold Agent when needed, uses DSH's idempotent requestId,
     * and never writes session events directly.
     * @param {string} sessionId
     * @param {string} text
     * @param {'queue' | 'steer'} [mode]
     * @param {string | undefined} [clientRequestId]
     */
    async sendMessage(sessionId, text, mode = 'queue', clientRequestId, images = []) {
      const requestId = `mobile-${typeof clientRequestId === 'string' && clientRequestId.length > 0
        ? clientRequestId
        : randomUUID()}`
      const content = []
      if (typeof text === 'string' && text.trim().length > 0) content.push({ type: 'text', text })
      for (const image of Array.isArray(images) ? images : []) {
        content.push({ type: 'image', mediaType: image.mediaType, data: image.data, name: image.name })
      }
      const result = await ctx.sessionController.prompt({
        requestId,
        sessionId,
        mode: mode === 'steer' ? 'steer' : 'queue',
        content,
      }, AbortSignal.timeout(45_000))
      return { accepted: result?.accepted === true, requestId }
    },

    /**
     * Start a new task conversation in an existing workspace through DSH's
     * supported create + prompt controllers. The first prompt is queued.
     * @param {{ workspaceId?: string, text: string, clientRequestId?: string }} input
     */
    async createTask({ workspaceId, text, clientRequestId, images = [] }) {
      const workspaces = safeWorkspaces(ctx)
      let workspace
      if (typeof workspaceId === 'string' && workspaceId.length > 0) {
        workspace = workspaces.find(item => String(item?.id) === workspaceId)
        if (workspace === undefined) {
          const error = new Error('Workspace not found')
          error.code = 'workspace/not-found'
          throw error
        }
      } else if (workspaces.length > 0) {
        workspace = workspaces[0]
      }
      const created = await ctx.sessionController.create(workspace === undefined ? {} : { workspaceId: workspace.id })
      const sessionId = String(created?.sessionId ?? '')
      if (sessionId.length === 0) throw new Error('DSH session creation returned no identifier')
      const requestId = `mobile-${typeof clientRequestId === 'string' && clientRequestId.length > 0
        ? clientRequestId
        : randomUUID()}`
      const content = []
      if (typeof text === 'string' && text.trim().length > 0) content.push({ type: 'text', text })
      for (const image of Array.isArray(images) ? images : []) {
        content.push({ type: 'image', mediaType: image.mediaType, data: image.data, name: image.name })
      }
      const result = await ctx.sessionController.prompt({
        requestId,
        sessionId,
        mode: 'queue',
        content,
      }, AbortSignal.timeout(45_000))
      return {
        accepted: result?.accepted === true,
        sessionId,
        requestId,
        workspaceId: workspace?.id ?? null,
        workspaceTitle: workspace?.title ?? '未归入工作区',
      }
    },

    /**
     * Ask DSH to stop the live turn. Pending inbox messages are kept by DSH;
     * the UI refresh will report the actual aborted/completed turn outcome.
     * @param {string} sessionId
     */
    async cancelTask(sessionId) {
      const result = await ctx.sessionController.cancel({ sessionId })
      return { accepted: result?.accepted === true }
    },

    /**
     * Options for the runtime status strip's menus. Session permission presets
     * come from DSH's catalog; models/efforts come from the live model catalog.
     */
    async getRuntimeControls(sessionId) {
      let permissionOptions = []
      try {
        const service = typeof ctx.get === 'function' ? ctx.get('permissionPresets') : ctx.permissionPresets
        const catalog = typeof service?.catalog === 'function' ? await service.catalog() : null
        for (const option of catalog?.options ?? []) {
          if (typeof option?.value === 'string' && option.value.length > 0) {
            const rawLabel = option.name ?? option.label ?? option.value
            permissionOptions.push({
              id: truncateText(option.value, 40),
              label: truncateText(rawLabel === option.value ? permissionLabel(option.value) : rawLabel, 40),
            })
          }
        }
      } catch {
        permissionOptions = []
      }
      const models = []
      try {
        const controller = typeof ctx.get === 'function' ? ctx.get('modelController') : ctx.modelController
        const catalog = typeof controller?.catalog === 'function' ? await controller.catalog() : null
        let preferredProvider = ''
        try {
          const live = ctx.sessions.get(sessionId)
          preferredProvider = runtimeFromEvents(live?.snapshotEvents?.() ?? [])?.model?.provider
            ?? live?.requestHeader?.()?.config?.provider ?? ''
        } catch {
          preferredProvider = ''
        }
        const groups = [...(catalog?.groups ?? [])].sort((left, right) =>
          Number(right?.id === preferredProvider) - Number(left?.id === preferredProvider))
        const seenModels = new Set()
        for (const group of groups) {
          for (const model of group?.models ?? []) {
            if (typeof model?.id !== 'string' || typeof group?.id !== 'string') continue
            if (seenModels.has(model.id)) continue
            seenModels.add(model.id)
            const efforts = []
            for (const effort of model.reasoning?.efforts ?? []) {
              if (typeof effort?.id === 'string') efforts.push({ id: truncateText(effort.id, 32), label: truncateText(effort.name ?? effort.id, 32) })
            }
            models.push({
              provider: truncateText(group.id, 64),
              providerName: truncateText(group.name ?? group.id, 64),
              id: truncateText(model.id, 120),
              name: truncateText(model.name ?? model.id, 80),
              efforts,
              defaultEffort: typeof model.reasoning?.defaultEffort === 'string' ? truncateText(model.reasoning.defaultEffort, 32) : '',
            })
          }
        }
      } catch {
        // A missing catalog leaves an empty model menu; no core state is touched.
      }
      return { sessionId, permissionOptions, models }
    },

    /** Switch the effective permission preset of a live session through DSH's own setter. */
    async setPermission(sessionId, preset) {
      const service = typeof ctx.get === 'function' ? ctx.get('permissionPresets') : ctx.permissionPresets
      const liveSession = ctx.sessions.get(sessionId)
      if (typeof service?.set !== 'function' || typeof service?.catalog !== 'function') {
        throw Object.assign(new Error('Permission presets are unavailable.'), { code: 'runtime_unavailable' })
      }
      if (liveSession === undefined) {
        throw Object.assign(new Error('This task must be live on the desktop before changing its permission preset.'), { code: 'runtime_not_live' })
      }
      const catalog = await service.catalog()
      if (!catalog?.options?.some(option => option?.value === preset)) {
        throw Object.assign(new Error('Unknown permission preset.'), { code: 'gateway/bad-request' })
      }
      await service.set(liveSession, preset)
      return { ok: true, preset }
    },

    /** Use DSH's session-controller selection so the change is durable and resumes if needed. */
    async setModel(sessionId, { provider, model, reasoningEffort }) {
      if (typeof ctx.sessionController?.selectModel !== 'function') {
        throw Object.assign(new Error('Session model selection is unavailable.'), { code: 'runtime_unavailable' })
      }
      const request = { sessionId, provider, model }
      if (typeof reasoningEffort === 'string' && reasoningEffort.length > 0) request.reasoningEffort = reasoningEffort
      const result = await ctx.sessionController.selectModel(request)
      return { ok: true, selected: result?.selected ?? request }
    },

    /** Toggle the optional Craft plugin bridge via its authenticated local API. */
    async setCraftBridge(enabled) {
      const web = typeof ctx.get === 'function' ? ctx.get('webServer') : ctx.webServer
      const origin = typeof web?.getOrigin === 'function' ? web.getOrigin() : process.env.DSH_WEB_URL
      return updateCraftState({ kind: 'bridge', value: enabled, origin })
    },

    /** Switch the optional Craft plugin clean/deep mode and wait for its drain. */
    async setCraftMode(mode) {
      const web = typeof ctx.get === 'function' ? ctx.get('webServer') : ctx.webServer
      const origin = typeof web?.getOrigin === 'function' ? web.getOrigin() : process.env.DSH_WEB_URL
      return updateCraftState({ kind: 'mode', value: mode, origin })
    },

    /**
     * Read only the signed-in DeepSeek account's wallet balances through DSH's
     * account service. Credentials, profile, email and tokens never leave the
     * desktop process; only currency/decimal strings are returned.
     */
    async readAccountBalance() {
      const account = typeof ctx.get === 'function' ? ctx.get('deepseekAccount') : undefined
      if (account === undefined || typeof account.getState !== 'function' || typeof account.getBalance !== 'function') {
        return { status: 'unavailable', wallets: [] }
      }
      try {
        const state = await account.getState()
        if (state?.status !== 'credential-stored') return { status: 'signed_out', wallets: [] }
        const result = await account.getBalance({
          version: '1.15.0',
          locale: 'zh-CN',
          timezoneOffsetSeconds: -new Date().getTimezoneOffset() * 60,
        })
        if (result === null) return { status: 'signed_out', wallets: [] }
        if (result.status !== 'ready') return { status: 'failed', wallets: [] }
        const wallets = []
        for (const wallet of result.value ?? []) {
          wallets.push({ currency: String(wallet.currency), balance: String(wallet.balance), kind: 'normal' })
        }
        for (const wallet of result.bonusWallets ?? []) {
          wallets.push({ currency: String(wallet.currency), balance: String(wallet.balance), kind: 'bonus' })
        }
        const topUpUrl = typeof state?.links?.topUpUrl === 'string' && /^https:\/\//i.test(state.links.topUpUrl)
          ? state.links.topUpUrl
          : ''
        return { status: 'ready', wallets, topUpUrl }
      } catch {
        return { status: 'failed', wallets: [] }
      }
    },

    /**
     * List only files explicitly declared as final deliverables through DSH's
     * present tool. Absolute host paths are used for verification but never
     * returned to the phone. Repeated presentations keep the newest event.
     * @param {string} sessionId
     */
    async listDeliverables(sessionId) {
      const workspaceFiles = ctx.workspaceFiles
      if (workspaceFiles === undefined || typeof workspaceFiles.scopeOf !== 'function'
        || typeof workspaceFiles.stat !== 'function') return []
      const candidates = extractPresentedCandidates(await eventsForDeliverables(sessionId))
      if (candidates.length === 0) return []
      const scope = await workspaceFiles.scopeOf(sessionId, AbortSignal.timeout(5000))
      if (scope === undefined) return []
      const output = []
      for (const candidate of candidates) {
        if (output.length >= MAX_DELIVERABLES) break
        try {
          const info = await workspaceFiles.stat(scope, candidate.path, AbortSignal.timeout(4000))
          if (typeof info?.absolutePath !== 'string') continue
          if (pathKey(info.absolutePath) !== pathKey(candidate.path)) continue
          output.push({
            id: `${candidate.seq}:${candidate.index}`,
            seq: candidate.seq,
            index: candidate.index,
            turn: candidate.turn,
            name: candidate.name,
            description: truncateText(candidate.description, 300),
            presentedAt: candidate.presentedAt,
            size: Number.isSafeInteger(info.bytes) && info.bytes >= 0 ? info.bytes : null,
          })
        } catch {
          // A previously presented file may have been moved or deleted; it is
          // simply unavailable rather than a reason to hide other outputs.
        }
      }
      return output
    },

    /**
     * Re-resolve a presented file from its durable Session event coordinates,
     * verify it through DSH's workspaceFiles service, then read its bytes.
     * @param {string} sessionId
     * @param {number} seq
     * @param {number} index
     */
    async readDeliverable(sessionId, seq, index) {
      const workspaceFiles = ctx.workspaceFiles
      if (workspaceFiles === undefined || typeof workspaceFiles.scopeOf !== 'function'
        || typeof workspaceFiles.stat !== 'function' || typeof workspaceFiles.readBytes !== 'function') {
        return { ok: false, code: 'deliverables_unavailable' }
      }
      const events = await eventsForDeliverables(sessionId)
      const event = events.find(entry => entry?.type === 'deliverables/presented' && Number(entry.seq) === seq)
      const file = event?.data?.files?.[index]
      if (event === undefined || file === undefined || typeof file.path !== 'string' || file.path.length === 0) {
        return { ok: false, code: 'deliverable_not_found' }
      }
      const signal = AbortSignal.timeout(30_000)
      const scope = await workspaceFiles.scopeOf(sessionId, signal)
      if (scope === undefined) return { ok: false, code: 'deliverable_not_found' }
      const info = await workspaceFiles.stat(scope, file.path, signal)
      if (typeof info?.absolutePath !== 'string' || pathKey(info.absolutePath) !== pathKey(file.path)) {
        return { ok: false, code: 'deliverable_not_found' }
      }
      const data = await readAllBytes(workspaceFiles, scope, info.absolutePath)
      return {
        ok: true,
        name: basename(file.path),
        description: truncateText(typeof file.description === 'string' ? file.description : '', 300),
        data,
      }
    },

    /**
     * Unified phone file catalog: explicitly presented deliverables plus files
     * generated/modified inside the workspace during recent live turns.
     */
    async listFiles(sessionId) {
      const presented = await this.listDeliverables(sessionId)
      const output = presented.map(item => ({
        ...item,
        id: `presented:${item.seq}:${item.index}`,
        source: 'presented',
        description: item.description || 'DSH 交付的文件',
        modifiedAt: item.presentedAt,
      }))
      const changes = typeof ctx.get === 'function' ? ctx.get('workspaceChanges') : undefined
      const workspaceFiles = ctx.workspaceFiles
      const live = ctx.sessions.get(sessionId)
      if (changes === undefined || typeof changes.summary !== 'function' || workspaceFiles === undefined
        || typeof workspaceFiles.scopeOf !== 'function' || typeof workspaceFiles.stat !== 'function'
        || live === undefined || typeof live.snapshotEvents !== 'function') return output
      let scope
      try {
        scope = await workspaceFiles.scopeOf(sessionId, AbortSignal.timeout(5000))
      } catch {
        return output
      }
      if (scope === undefined) return output
      const root = resolvePath(scope.workspaceRoot)
      const presentedPaths = new Set(extractPresentedCandidates(await eventsForDeliverables(sessionId)).map(item => pathKey(item.path)))
      const events = live.snapshotEvents().filter(event => event?.type === 'workspace/changes').slice(-8).reverse()
      for (const event of events) {
        let summary
        try {
          summary = changes.summary(sessionId, Number(event.seq))
        } catch {
          summary = undefined
        }
        if (!summary || !Array.isArray(summary.files)) continue
        const cwd = typeof summary.cwd === 'string' && summary.cwd.length > 0 ? summary.cwd : root
        for (let index = 0; index < summary.files.length && output.length < 200; index++) {
          const file = summary.files[index]
          if (!file || typeof file.path !== 'string' || file.path.length === 0) continue
          let absolute
          try {
            absolute = resolvePath(isAbsolute(file.path) ? file.path : resolvePath(cwd, file.path))
          } catch {
            continue
          }
          const rel = relative(root, absolute)
          if (rel === '' || rel.startsWith('..') || isAbsolute(rel) || presentedPaths.has(pathKey(absolute))) continue
          try {
            const info = await workspaceFiles.stat(scope, absolute, AbortSignal.timeout(4000))
            if (typeof info?.absolutePath !== 'string' || pathKey(info.absolutePath) !== pathKey(absolute)) continue
            const added = Number.isSafeInteger(file.added) ? file.added : 0
            const deleted = Number.isSafeInteger(file.deleted) ? file.deleted : 0
            const displayPath = rel.split('\\').join('/')
            presentedPaths.add(pathKey(absolute))
            output.push({
              id: `changed:${event.seq}:${index}`,
              seq: Number(event.seq),
              index,
              source: 'changed',
              turn: Number.isSafeInteger(summary.turn) ? summary.turn : 0,
              name: basename(absolute),
              description: `${displayPath}${added + deleted > 0 ? ` · +${added} / -${deleted} 行` : ''}`,
              displayPath,
              presentedAt: Number(event.time) || 0,
              modifiedAt: Number(event.time) || 0,
              size: Number.isSafeInteger(info.bytes) && info.bytes >= 0 ? info.bytes : null,
              added,
              deleted,
            })
          } catch {
            // Deleted or no-longer-regular files are simply not offered.
          }
        }
      }
      return output
    },

    /** Deployment image attachment limits for the phone picker. */
    getImagePolicy() {
      const attachments = typeof ctx.get === 'function' ? ctx.get('attachments') : undefined
      const limits = attachments?.imageLimits
      return {
        maxImageBytes: Number.isSafeInteger(limits?.maxImageBytes) ? limits.maxImageBytes : 0,
        maxImagesPerMessage: Number.isSafeInteger(limits?.maxImagesPerMessage) ? limits.maxImagesPerMessage : 0,
        maxMessageImageBytes: Number.isSafeInteger(limits?.maxMessageImageBytes) ? limits.maxMessageImageBytes : 0,
        maxImagePixels: Number.isSafeInteger(limits?.maxImagePixels) ? limits.maxImagePixels : 0,
        maxImageDimension: Number.isSafeInteger(limits?.maxImageDimension) ? limits.maxImageDimension : 0,
        mediaTypes: Array.isArray(limits?.mediaTypes) ? limits.mediaTypes.filter(type => typeof type === 'string') : [],
      }
    },

    /**
     * Read an image attachment referenced by this session's durable events.
     * The full verified reference is resolved from the session, never from
     * paths supplied by the phone.
     */
    async readAttachment(sessionId, attachmentId) {
      if (typeof attachmentId !== 'string' || !/^[A-Za-z0-9_:-]{1,200}$/.test(attachmentId)) {
        return { ok: false, code: 'attachment_not_found' }
      }
      const live = ctx.sessions.get(sessionId)
      const events = live !== undefined && typeof live.snapshotEvents === 'function'
        ? live.snapshotEvents()
        : await eventsForDeliverables(sessionId)
      for (const event of events) {
        if (event?.type !== 'user/message' || !Array.isArray(event.data?.content)) continue
        for (const block of event.data.content) {
          const ref = block?.type === 'image' ? block.attachment : undefined
          if (ref && String(ref.attachmentId) === attachmentId) {
            const result = await ctx.sessionController.attachment({ sessionId, attachment: ref })
            if (!result || typeof result.data !== 'string') return { ok: false, code: 'attachment_not_found' }
            const bytes = Buffer.from(result.data, 'base64')
            return { ok: true, name: typeof ref.name === 'string' ? ref.name : '图片', mediaType: ref.mediaType, data: new Uint8Array(bytes) }
          }
        }
      }
      return { ok: false, code: 'attachment_not_found' }
    },

    /**
     * Download either an explicitly presented file or a workspace file that
     * DSH recorded as changed in this task. Both paths are re-verified.
     * @param {string} sessionId
     * @param {'presented' | 'changed'} source
     * @param {number} seq
     * @param {number} index
     */
    async readSessionFile(sessionId, source, seq, index) {
      if (source === 'presented') return this.readDeliverable(sessionId, seq, index)
      if (source !== 'changed') return { ok: false, code: 'deliverable_not_found' }
      const workspaceFiles = ctx.workspaceFiles
      const changes = typeof ctx.get === 'function' ? ctx.get('workspaceChanges') : undefined
      if (workspaceFiles === undefined || typeof workspaceFiles.readBytes !== 'function' || changes === undefined
        || typeof changes.summary !== 'function') return { ok: false, code: 'deliverables_unavailable' }
      const summary = changes.summary(sessionId, seq)
      const file = summary?.files?.[index]
      if (!file || typeof file.path !== 'string') return { ok: false, code: 'deliverable_not_found' }
      const scope = await workspaceFiles.scopeOf(sessionId, AbortSignal.timeout(5000))
      if (scope === undefined) return { ok: false, code: 'deliverable_not_found' }
      const root = resolvePath(scope.workspaceRoot)
      const cwd = typeof summary.cwd === 'string' && summary.cwd.length > 0 ? summary.cwd : root
      const absolute = resolvePath(isAbsolute(file.path) ? file.path : resolvePath(cwd, file.path))
      const rel = relative(root, absolute)
      if (rel === '' || rel.startsWith('..') || isAbsolute(rel)) return { ok: false, code: 'deliverable_not_found' }
      const info = await workspaceFiles.stat(scope, absolute, AbortSignal.timeout(5000))
      if (typeof info?.absolutePath !== 'string' || pathKey(info.absolutePath) !== pathKey(absolute)) {
        return { ok: false, code: 'deliverable_not_found' }
      }
      const data = await readAllBytes(workspaceFiles, scope, info.absolutePath)
      return { ok: true, name: basename(absolute), description: '本轮生成或修改的文件', data }
    },
  }
}

/**
 * Latest presentation of every unique path from durable deliverables events.
 * Keeps host paths internal; callers expose only a sanitized basename.
 * @param {readonly any[]} events
 */
export function extractPresentedCandidates(events) {
  /** @type {Map<string, any>} */
  const latest = new Map()
  if (!Array.isArray(events)) return []
  for (const event of events) {
    if (!event || event.type !== 'deliverables/presented' || !Array.isArray(event.data?.files)) continue
    for (let index = 0; index < event.data.files.length; index++) {
      const file = event.data.files[index]
      if (!file || typeof file.path !== 'string' || file.path.trim() === '') continue
      let absolute
      try {
        absolute = resolvePath(file.path)
      } catch {
        continue
      }
      const key = pathKey(absolute)
      const previous = latest.get(key)
      const seq = Number(event.seq)
      if (previous !== undefined && previous.seq > seq) continue
      latest.set(key, {
        path: absolute,
        seq,
        index,
        turn: Number.isFinite(Number(event.data.turn)) ? Number(event.data.turn) : 0,
        presentedAt: Number(event.time) || 0,
        name: basename(absolute),
        description: typeof file.description === 'string' ? file.description.trim() : '',
      })
    }
  }
  return [...latest.values()].sort((a, b) => b.presentedAt - a.presentedAt || b.seq - a.seq)
}

/**
 * Last finished turn's outcome for notification classification. Only a small
 * status label and timestamp are exposed; failure details stay on the desktop.
 * @param {readonly any[]} events
 */
export function extractLastTurnOutcome(events) {
  if (!Array.isArray(events)) return null
  for (let index = events.length - 1; index >= 0; index--) {
    const event = events[index]
    if (event?.type !== 'turn/end') continue
    const raw = event.data?.reason?.kind
    const kind = typeof raw === 'string' && raw.length > 0 ? raw : 'completed'
    return {
      kind: truncateText(kind, 32),
      endedAt: Number(event.time) || 0,
    }
  }
  return null
}

/** @param {string} value */
function pathKey(value) {
  const absolute = resolvePath(value)
  return process.platform === 'win32' ? absolute.toLowerCase() : absolute
}

/**
 * Latest non-empty todo snapshot of every turn, ascending by turn number.
 * Pure and exported so it can be unit tested without a DSH process.
 * @param {readonly any[]} events
 */
export function extractTurnTodoHistory(events) {
  /** @type {Map<number, any>} */
  const byTurn = new Map()
  let currentTurn = 0
  if (!Array.isArray(events)) return []
  for (const event of events) {
    if (!event || typeof event.type !== 'string') continue
    if (event.type === 'turn/start') {
      const raw = Number(event.data?.turn)
      currentTurn = Number.isFinite(raw) ? raw : currentTurn + 1
      continue
    }
    if (event.type !== 'todo/write') continue
    const turn = currentTurn
    const todos = normalizeTodos(event.data?.todos)
    if (todos.length === 0) {
      byTurn.delete(turn)
      continue
    }
    byTurn.set(turn, {
      turn,
      seq: Number(event.seq),
      capturedAt: Number(event.time) || 0,
      todos,
      counts: countTodos(todos),
    })
  }
  return [...byTurn.values()].sort((a, b) => a.turn - b.turn)
}

/**
 * @param {unknown} records
 */
function pageEvents(page) {
  if (!Array.isArray(page?.records)) return []
  const events = []
  for (const record of page.records) {
    if (record?.type === 'event' && record.event && typeof record.event.type === 'string') {
      events.push(record.event)
    }
  }
  return events
}

/** @param {any} ctx */
function safeWorkspaces(ctx) {
  try {
    const list = ctx.workspaceRegistry?.list?.()
    return Array.isArray(list) ? list : []
  } catch {
    return []
  }
}

/** @param {any} ctx @param {string} sessionId */
function workspaceFor(ctx, sessionId) {
  return safeWorkspaces(ctx).find(workspace => {
    try {
      return Array.isArray(workspace.sessionIds) && workspace.sessionIds.map(String).includes(sessionId)
    } catch {
      return false
    }
  })
}

/** @param {unknown} raw */
function normalizeTodos(raw) {
  if (!Array.isArray(raw)) return []
  const output = []
  for (const item of raw.slice(0, 100)) {
    if (!item || typeof item.content !== 'string') continue
    const content = item.content.trim()
    if (content === '') continue
    const status = item.status === 'completed'
      ? 'completed'
      : item.status === 'in_progress'
        ? 'in_progress'
        : 'pending'
    output.push({ content: truncateText(content, TODO_TEXT_LIMIT), status })
  }
  return output
}

/** @param {Array<{status: string}>} todos */
function countTodos(todos) {
  const counts = { pending: 0, inProgress: 0, completed: 0, total: todos.length }
  for (const item of todos) {
    if (item.status === 'completed') counts.completed += 1
    else if (item.status === 'in_progress') counts.inProgress += 1
    else counts.pending += 1
  }
  return counts
}

/** @param {string | undefined} title */
function cleanTitle(title) {
  if (typeof title !== 'string' || title.trim() === '') return '未命名会话'
  return truncateText(title.trim().replace(/\s+/g, ' '), 120)
}
