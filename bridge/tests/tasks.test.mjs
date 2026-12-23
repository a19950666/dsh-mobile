import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import {
  conversationMessagesFromEvents,
  conversationProgressFromEvents,
  createDshTaskSource,
  extractLastTurnOutcome,
  extractPresentedCandidates,
  extractTurnTodoHistory,
  sessionMetricsFromProjections,
  runtimeFromEvents,
} from '../src/dsh-tasks.js'
import { readCraftStatus } from '../src/craft-status.js'

test('task source reads live and persisted todos while omitting host paths', async () => {
  const live = { id: 'live-1' }
  const ctx = {
    workspaceRegistry: {
      list: () => [
        { id: 'ws-1', title: '项目甲', path: 'C:\\secret\\project-a', sessionIds: ['live-1', 'cold-1', 'idle-empty'] },
      ],
    },
    sessions: { get: id => id === 'live-1' ? live : undefined },
    agents: { get: () => undefined },
    sessionProjections: {
      getProjections: () => ({
        values: {
          title: '正在进行的任务',
          todos: [
            { content: '完成接口', status: 'in_progress' },
            { content: '验证结果', status: 'pending' },
            { content: '准备环境', status: 'completed' },
          ],
        },
      }),
    },
    sessionController: {
      async list() {
        return {
          items: [
            { sessionId: 'live-1', updatedAt: 300, running: true, blank: false, cwd: 'C:\\secret\\project-a' },
            { sessionId: 'cold-1', updatedAt: 200, running: false, blank: false, cwd: 'C:\\secret\\project-a' },
            { sessionId: 'idle-empty', updatedAt: 100, running: false, blank: false },
            { sessionId: 'blank', updatedAt: 50, running: false, blank: true },
            { sessionId: 'child', updatedAt: 400, running: true, blank: false, origin: 'subagent' },
          ],
        }
      },
      async projections({ sessionId }) {
        assert.equal(sessionId, 'cold-1')
        return { kind: 'sequenced', values: { title: '上次任务', todos: [{ content: '已归档的步骤', status: 'completed' }] } }
      },
    },
  }
  const source = createDshTaskSource(ctx, { maxSessions: 10 })
  const tasks = await source.collect()
  assert.equal(tasks.length, 3)
  const liveTask = tasks.find(task => task.id === 'live-1')
  assert.equal(liveTask.running, true)
  assert.equal(liveTask.sessionTitle, '正在进行的任务')
  assert.equal(liveTask.workspaceTitle, '项目甲')
  assert.deepEqual(liveTask.counts, { pending: 1, inProgress: 1, completed: 1, total: 2 + 1 })
  assert.equal(liveTask.currentTask, '完成接口')
  const coldTask = tasks.find(task => task.id === 'cold-1')
  assert.equal(coldTask.sessionTitle, '上次任务')
  assert.equal(coldTask.running, false)
  assert.equal(coldTask.todos[0].content, '已归档的步骤')
  const emptyTask = tasks.find(task => task.id === 'idle-empty')
  assert.ok(emptyTask, 'idle conversations without todos remain visible as tasks')
  assert.equal(emptyTask.running, false)
  assert.equal(emptyTask.todos.length, 0)
  assert.equal(JSON.stringify(tasks).includes('secret'), false)
  assert.equal(JSON.stringify(tasks).includes('project-a'), false)

  const described = source.describeSession(live)
  assert.equal(described.sessionTitle, '正在进行的任务')
  assert.equal(described.workspaceTitle, '项目甲')
  assert.equal('path' in described, false)
})

test('task source sorts running work first and bounds content', async () => {
  const ctx = {
    workspaceRegistry: { list: () => [] },
    sessions: { get: () => undefined },
    agents: { get: () => undefined },
    sessionProjections: { getProjections: () => ({ values: {} }) },
    sessionController: {
      async list() {
        return {
          items: [
            { sessionId: 'idle', updatedAt: 200, running: false, blank: false },
            { sessionId: 'running', updatedAt: 100, running: true, blank: false },
          ],
        }
      },
      async projections({ sessionId }) {
        return { values: { todos: [{ content: 'x'.repeat(900), status: 'pending' }], title: sessionId === 'idle' ? '空闲任务' : null } }
      },
    },
  }
  const tasks = await createDshTaskSource(ctx).collect()
  assert.equal(tasks[0].id, 'running')
  assert.equal(tasks[0].sessionTitle, '未命名会话')
  assert.equal(tasks[0].todos[0].content.length, 500)
  assert.equal(tasks[1].id, 'idle')
})

const historyEvents = [
  { type: 'turn/start', seq: 1, time: 10, data: { turn: 1 } },
  { type: 'todo/write', seq: 2, time: 11, data: { todos: [{ content: '旧步骤', status: 'pending' }] } },
  { type: 'todo/write', seq: 3, time: 12, data: { todos: [{ content: '旧步骤', status: 'completed' }] } },
  { type: 'turn/end', seq: 4, time: 13, data: { turn: 1 } },
  { type: 'turn/start', seq: 5, time: 14, data: { turn: 2 } },
  { type: 'todo/write', seq: 6, time: 15, data: { todos: [{ content: '新步骤', status: 'in_progress' }] } },
  { type: 'turn/end', seq: 7, time: 16, data: { turn: 2 } },
  { type: 'turn/start', seq: 8, time: 17, data: { turn: 3 } },
  { type: 'todo/write', seq: 9, time: 18, data: { todos: [] } },
]

test('turn history keeps the latest non-empty todo snapshot for each historical turn', () => {
  const history = extractTurnTodoHistory(historyEvents)
  assert.equal(history.length, 2)
  assert.deepEqual(history.map(item => item.turn), [1, 2])
  assert.equal(history[0].todos[0].status, 'completed')
  assert.equal(history[0].counts.completed, 1)
  assert.equal(history[1].capturedAt, 15)
  assert.equal(history[1].todos[0].content, '新步骤')
})

test('conversation extraction hides system context, reasoning, and empty assistant steps', () => {
  const long = '长'.repeat(20_050)
  const messages = conversationMessagesFromEvents([
    { type: 'user/message', seq: 1, time: 1, data: { source: { kind: 'runtime-context' }, content: [{ type: 'text', text: 'SYSTEM' }] } },
    { type: 'user/message', seq: 2, time: 2, data: { source: { kind: 'user' }, content: [{ type: 'text', text: '  请继续任务  ' }] } },
    { type: 'assistant/message', seq: 3, time: 3, data: { message: { content: [{ type: 'reasoning', text: 'HIDDEN' }] } } },
    { type: 'assistant/message', seq: 4, time: 4, data: { message: { content: [{ type: 'reasoning', text: 'HIDDEN' }, { type: 'text', text: '继续处理中。' }] } } },
    { type: 'assistant/message', seq: 5, time: 5, data: { message: { content: [{ type: 'text', text: long }] } } },
  ])
  assert.equal(messages.length, 3)
  assert.equal(messages[0].role, 'user')
  assert.equal(messages[0].text, '请继续任务')
  assert.equal(messages[1].role, 'assistant')
  assert.equal(messages[1].text, '继续处理中。')
  assert.equal(messages[2].truncated, true)
  assert.equal(messages[2].text.length, 20_000)
  assert.equal(JSON.stringify(messages).includes('HIDDEN'), false)
  assert.equal(JSON.stringify(messages).includes('SYSTEM'), false)
})

test('after a new turn clears the projection, history is sent with a legacy fallback', async () => {
  const live = {
    id: 'live-history',
    snapshotEvents: () => historyEvents,
  }
  const context = {
    workspaceRegistry: { list: () => [{ id: 'ws', title: '项目', sessionIds: ['live-history'] }] },
    sessions: { get: id => id === 'live-history' ? live : undefined },
    agents: { get: () => ({ status: 'running' }) },
    sessionProjections: { getProjections: () => ({ values: { title: '继续中的任务', todos: null } }) },
    sessionController: {
      async list() { return { items: [{ sessionId: 'live-history', updatedAt: 500, running: true, blank: false }] } },
    },
  }
  const tasks = await createDshTaskSource(context, { maxHistoryTurns: 8 }).collect()
  assert.equal(tasks.length, 1)
  const task = tasks[0]
  assert.equal(task.history.length, 2)
  assert.deepEqual(task.history.map(item => item.turn), [2, 1])
  assert.equal(task.todosAreHistory, true)
  // Old 1.0.0 clients read todos/counts and now show the latest historical list.
  assert.equal(task.todos[0].content, '新步骤')
  assert.equal(task.counts.total, 1)
  assert.equal(task.currentTask, undefined)
})

test('the projected current list is not duplicated in history', async () => {
  const live = { id: 'current-history', snapshotEvents: () => historyEvents }
  const context = {
    workspaceRegistry: { list: () => [] },
    sessions: { get: () => live },
    agents: { get: () => ({ status: 'running' }) },
    sessionProjections: {
      getProjections: () => ({
        values: { title: '当前任务', todos: [{ content: '新步骤', status: 'in_progress' }] },
      }),
    },
    sessionController: {
      async list() { return { items: [{ sessionId: 'current-history', updatedAt: 100, running: true, blank: false }] } },
    },
  }
  const tasks = await createDshTaskSource(context).collect()
  assert.equal(tasks[0].todosAreHistory, false)
  assert.equal(tasks[0].todos[0].status, 'in_progress')
  assert.equal(tasks[0].history.length, 1)
  assert.equal(tasks[0].history[0].turn, 1)
})

test('persisted history loads for a cold idle session and is cached', async () => {
  let eventPages = 0
  const context = {
    workspaceRegistry: { list: () => [{ id: 'ws', title: '旧项目', sessionIds: ['cold-history'] }] },
    sessions: { get: () => undefined },
    agents: { get: () => undefined },
    sessionController: {
      async list() { return { items: [{ sessionId: 'cold-history', updatedAt: 200, running: false, blank: false }] } },
      async projections() { return { values: { title: '很久以前的任务', todos: null } } },
      async events(options) {
        eventPages++
        assert.equal(options.address.kind, 'session')
        return { records: historyEvents.map(event => ({ type: 'event', event })), hasMore: false }
      },
    },
  }
  const source = createDshTaskSource(context)
  const first = await source.collect()
  assert.equal(first.length, 1)
  assert.equal(first[0].sessionTitle, '很久以前的任务')
  assert.equal(first[0].history.length, 2)
  assert.equal(first[0].todosAreHistory, true)
  await source.collect()
  assert.equal(eventPages, 1)
})

test('conversation pagination uses stable seq cursors and sendMessage uses DSH prompt', async () => {
  const live = { id: 'conversation', snapshotEvents: () => conversationEvents }
  let promptRequest
  const context = {
    sessions: { get: id => id === 'conversation' ? live : undefined },
    agents: { get: () => ({ status: 'running' }) },
    sessionController: {
      async prompt(request, signal) {
        promptRequest = { request, signal }
        return { accepted: true }
      },
    },
  }
  const source = createDshTaskSource(context)
  const latest = await source.readConversation('conversation', { limit: 1 })
  assert.equal(latest.messages.length, 1)
  assert.equal(latest.messages[0].text, '请继续')
  assert.equal(latest.hasMore, true)
  assert.equal(latest.nextBeforeSeq, 2)
  const older = await source.readConversation('conversation', { limit: 1, beforeSeq: latest.nextBeforeSeq })
  assert.equal(older.messages[0].seq, 1)
  assert.equal(older.messages[0].requestId, 'mobile-req-from-ui')
  assert.equal(older.hasMore, false)
  const sent = await source.sendMessage('conversation', '请继续', 'queue', 'request-123')
  assert.equal(sent.accepted, true)
  assert.equal(sent.requestId, 'mobile-request-123')
  assert.equal(promptRequest.request.sessionId, 'conversation')
  assert.equal(promptRequest.request.mode, 'queue')
  assert.deepEqual(promptRequest.request.content, [{ type: 'text', text: '请继续' }])
  assert.equal(promptRequest.signal instanceof AbortSignal, true)
})

const conversationEvents = [
  { type: 'user/message', seq: 1, time: 1, data: { source: { kind: 'user', rpcId: 'mobile-req-from-ui' }, content: [{ type: 'text', text: '开始' }] } },
  { type: 'assistant/message', seq: 2, time: 2, data: { message: { content: [{ type: 'text', text: '请继续' }] } } },
  { type: 'assistant/message', seq: 3, time: 3, data: { message: { content: [{ type: 'reasoning', text: 'hidden' }] } } },
]

test('presented candidates keep the newest presentation per path and sanitized basenames', () => {
  const report = path.resolve('demo', 'report.txt')
  const image = path.resolve('demo', 'shot.jpg')
  const candidates = extractPresentedCandidates([
    { type: 'deliverables/presented', seq: 10, time: 100, data: { turn: 1, files: [
      { path: report, description: 'old description' },
      { path: image, description: 'screenshot' },
    ] } },
    { type: 'deliverables/presented', seq: 20, time: 200, data: { turn: 2, files: [
      { path: report.toUpperCase(), description: 'new description' },
      { path: '', description: 'invalid' },
    ] } },
    { type: 'deliverables/presented', seq: 15, time: 150, data: { turn: 1, files: [{ description: 'missing path' }] } },
  ])
  // Windows paths are case-insensitive; on other hosts these are two paths.
  if (process.platform === 'win32') assert.equal(candidates.length, 2)
  const newest = candidates.find(item => item.seq === 20)
  assert.ok(newest)
  assert.equal(newest.name.toLowerCase(), 'report.txt')
  assert.equal(newest.description, 'new description')
  assert.equal(newest.turn, 2)
  assert.equal(newest.index, 0)
  assert.equal(candidates.some(item => item.description === 'missing path'), false)
})

test('deliverables list hides host paths and download re-verifies the presented event coordinate', async () => {
  const report = path.resolve('demo', '报告.md')
  const missing = path.resolve('demo', 'gone.md')
  const events = [{
    type: 'deliverables/presented', seq: 30, time: 300,
    data: { turn: 3, files: [
      { path: report, description: '中文报告' },
      { path: missing, description: '已删除文件' },
    ] },
  }]
  const bytes = new Uint8Array([35, 32, 111, 107, 10])
  let reads = 0
  const live = { id: 'deliverables', snapshotEvents: () => events }
  const workspaceFiles = {
    async scopeOf(sessionId) {
      assert.equal(sessionId, 'deliverables')
      return { sessionId, workspaceRoot: path.resolve('demo') }
    },
    async stat(_scope, requested) {
      if (requested !== report) {
        const error = new Error('gone')
        error.code = 'workspace-file/not-found'
        throw error
      }
      return { absolutePath: report, version: 'v1', bytes: bytes.length }
    },
    async readBytes(_scope, requested) {
      reads++
      assert.equal(requested, report)
      return { data: bytes, absolutePath: report, version: 'v1', offset: 0, eof: true }
    },
  }
  const source = createDshTaskSource({
    sessions: { get: id => id === 'deliverables' ? live : undefined },
    workspaceFiles,
  })
  const list = await source.listDeliverables('deliverables')
  assert.equal(list.length, 1)
  assert.equal(list[0].name, '报告.md')
  assert.equal(list[0].description, '中文报告')
  assert.equal(list[0].size, 5)
  assert.equal(list[0].seq, 30)
  assert.equal(JSON.stringify(list).includes(path.resolve('demo')), false)
  assert.equal('path' in list[0], false)
  const content = await source.readDeliverable('deliverables', 30, 0)
  assert.equal(content.ok, true)
  assert.equal(content.name, '报告.md')
  assert.deepEqual([...content.data], [35, 32, 111, 107, 10])
  assert.equal(reads, 1)
  assert.deepEqual(await source.readDeliverable('deliverables', 999, 0), { ok: false, code: 'deliverable_not_found' })
  assert.deepEqual(await source.readDeliverable('deliverables', 30, 9), { ok: false, code: 'deliverable_not_found' })
  assert.equal(reads, 1, 'an invalid coordinate never reads a file')
  workspaceFiles.stat = async () => ({ absolutePath: missing, version: 'v1', bytes: 1 })
  assert.deepEqual(await source.readDeliverable('deliverables', 30, 0), { ok: false, code: 'deliverable_not_found' })
  assert.equal(reads, 1, 'a replaced or symlinked path is refused before reading')
})

test('file downloads walk bounded DSH ranges without any total-size cap', async () => {
  const report = path.resolve('demo', '大文件.bin')
  const total = 33 * 1024 * 1024 + 123
  const events = [{ type: 'deliverables/presented', seq: 40, time: 400, data: { turn: 4, files: [{ path: report, description: '大于旧32MB限制' }] } }]
  const seen = []
  const source = createDshTaskSource({
    sessions: { get: () => ({ id: 'large-file', snapshotEvents: () => events }) },
    workspaceFiles: {
      async scopeOf() { return { sessionId: 'large-file', workspaceRoot: path.resolve('demo') } },
      async stat(_scope, requested) { return { absolutePath: requested, version: 'v1', bytes: total } },
      async readBytes(_scope, requested, options) {
        assert.equal(requested, report)
        const { offset, length } = options.range
        seen.push([offset, length])
        if (offset >= total) return { data: new Uint8Array(), bytes: total, offset, eof: true }
        const end = Math.min(total, offset + length)
        const data = new Uint8Array(end - offset)
        data.fill((offset / length) & 0xff)
        return { data, bytes: total, offset, eof: end === total }
      },
    },
  })
  const result = await source.readDeliverable('large-file', 40, 0)
  assert.equal(result.ok, true)
  assert.equal(result.data.byteLength, total)
  assert.equal(result.data[0], 0)
  assert.equal(result.data[33 * 1024 * 1024 + 122], 33)
  assert.equal(seen.length, 34)
  assert.deepEqual(seen[0], [0, 1024 * 1024])
  assert.deepEqual(seen.at(-1), [33 * 1024 * 1024, 1024 * 1024])
})

test('last turn outcome exposes only a bounded status kind and timestamp', () => {
  assert.equal(extractLastTurnOutcome([]), null)
  assert.deepEqual(extractLastTurnOutcome([
    { type: 'turn/end', time: 100, data: { reason: { kind: 'aborted' } } },
    { type: 'turn/start', time: 200, data: {} },
  ]), { kind: 'aborted', endedAt: 100 })
  const failed = extractLastTurnOutcome([
    { type: 'turn/end', time: 300, data: { reason: { kind: 'error', error: { message: 'private detail' } } } },
  ])
  assert.deepEqual(failed, { kind: 'error', endedAt: 300 })
  assert.equal(JSON.stringify(failed).includes('private detail'), false)
  assert.equal(extractLastTurnOutcome([{ type: 'turn/end', time: 400, data: {} }]).kind, 'completed')
})

test('createTask uses DSH create + prompt controllers and cancelTask stops via sessionController', async () => {
  const calls = { create: [], prompt: [], cancel: [] }
  const context = {
    workspaceRegistry: {
      list: () => [{ id: 'ws-product', title: '产品体验', sessionIds: [] }],
    },
    sessionController: {
      async create(request) {
        calls.create.push(request)
        return { sessionId: 'new-session', agentPreset: 'standard' }
      },
      async prompt(request, signal) {
        calls.prompt.push({ request, signal })
        return { accepted: true }
      },
      async cancel(request) {
        calls.cancel.push(request)
        return { accepted: true }
      },
    },
  }
  const source = createDshTaskSource(context)
  const created = await source.createTask({ workspaceId: 'ws-product', text: '分析新品需求', clientRequestId: 'create-1' })
  assert.deepEqual(calls.create, [{ workspaceId: 'ws-product' }])
  assert.equal(calls.prompt.length, 1)
  assert.equal(calls.prompt[0].request.requestId, 'mobile-create-1')
  assert.equal(calls.prompt[0].request.sessionId, 'new-session')
  assert.equal(calls.prompt[0].request.mode, 'queue')
  assert.deepEqual(calls.prompt[0].request.content, [{ type: 'text', text: '分析新品需求' }])
  assert.equal(calls.prompt[0].signal instanceof AbortSignal, true)
  assert.deepEqual(created, {
    accepted: true,
    sessionId: 'new-session',
    requestId: 'mobile-create-1',
    workspaceId: 'ws-product',
    workspaceTitle: '产品体验',
  })
  await assert.rejects(
    () => source.createTask({ workspaceId: 'missing', text: '不会创建' }),
    error => error.code === 'workspace/not-found',
  )
  assert.equal(calls.create.length, 1, 'an unknown workspace never creates a session')
  assert.deepEqual(await source.cancelTask('new-session'), { accepted: true })
  assert.deepEqual(calls.cancel, [{ sessionId: 'new-session' }])
})

test('running progress exposes only tool activity labels/descriptions and elapsed time', () => {
  const events = [
    { type: 'turn/start', seq: 1, time: 1000 },
    { type: 'assistant/message', seq: 2, time: 1100, data: { message: { content: [{ type: 'reasoning', text: 'PRIVATE_REASONING' }] } } },
    { type: 'tool/call', seq: 3, time: 1200, data: { callId: 'call-1', name: 'pwsh', arguments: JSON.stringify({ description: '最终校验 1.8.0 测试、文档、指纹、截图、健康状态和设备数量', command: 'SECRET_COMMAND_TEXT' }) } },
  ]
  const preparing = conversationProgressFromEvents(events, true, 5000)
  assert.equal(preparing.elapsedMs, 4000)
  assert.deepEqual(preparing.activity, { icon: '>_', label: '准备运行命令', detail: '最终校验 1.8.0 测试、文档、指纹、截图、健康状态和设备数量', status: 'preparing', time: 1200 })
  assert.equal(JSON.stringify(preparing).includes('PRIVATE_REASONING'), false)
  assert.equal(JSON.stringify(preparing).includes('SECRET_COMMAND_TEXT'), false)
  events.push({ type: 'job/registered', seq: 4, time: 1300, data: { jobId: 'job-1' } })
  assert.equal(conversationProgressFromEvents(events, true, 5000).activity.label, '正在运行命令')
  events.push({ type: 'tool/result', seq: 5, time: 2400, data: { toolCallId: 'call-1', message: { isError: false, content: [{ type: 'text', text: 'SECRET_RESULT' }] } } })
  const done = conversationProgressFromEvents(events, true, 6000)
  assert.equal(done.activity.label, '已完成命令')
  assert.equal(done.activity.status, 'done')
  assert.equal(JSON.stringify(done).includes('SECRET_RESULT'), false)
  assert.equal(conversationProgressFromEvents(events, false, 6000), null)
  assert.deepEqual(conversationProgressFromEvents([{ type: 'turn/start', seq: 1, time: 1000 }], true, 3000), { elapsedMs: 2000, activity: null })
})

test('session metrics mirror DSH whole-log counts, decode TPS, token total, cache hit and context occupancy', () => {
  const metrics = sessionMetricsFromProjections({
    sessionStats: { turns: 22, steps: 1532, decodeMs: 1_000_000, decodeTokens: 304_000, llmMs: 2_000_000, toolMs: 3_000_000, ttftMs: 1, ttftSteps: 1 },
    tokenUsage: { uncachedInputTokens: 2_776_000, cacheReadTokens: 691_224_000, cacheWriteTokens: 0, outputTokens: 1_000_000 },
    contextPressure: { pressureTokens: 650_000_000, projectedTokens: 660_000_000, contextWindow: 1_047_000_000 },
  })
  assert.equal(metrics.turns, 22)
  assert.equal(metrics.steps, 1532)
  assert.equal(metrics.tps, 304)
  assert.equal(metrics.totalTokens, 695_000_000)
  assert.equal(metrics.cacheHitText, '99.6')
  assert.equal(metrics.contextUsedTokens, 660_000_000)
  assert.equal(metrics.contextWindow, 1_047_000_000)
  assert.equal(metrics.contextPercent, 63)
  assert.equal(sessionMetricsFromProjections({}), null)
  assert.equal(sessionMetricsFromProjections(null), null)
  assert.equal(sessionMetricsFromProjections({
    tokenUsage: { uncachedInputTokens: 5, cacheReadTokens: 995, cacheWriteTokens: 0, outputTokens: 10 },
  }).cacheHitText, '99.5')
})

test('runtime strip projects permission, model revision and reasoning effort from durable/live state', () => {
  const events = [
    { type: 'permission/preset', data: { preset: 'read-only' } },
    { type: 'request/header', data: { header: { config: { provider: 'deepseek-account', model: 'deepseek-flash', reasoningEffort: 'high' } } } },
    { type: 'permission/preset', data: { preset: 'danger-full-access' } },
  ]
  assert.deepEqual(runtimeFromEvents(events, { craft: { available: true, bridgeEnabled: true, mode: 'clean' } }), {
    permission: { id: 'danger-full-access', label: '完全权限' },
    model: { id: 'deepseek-flash', provider: 'deepseek-account', name: 'DeepSeek-V4.1-Flash', effort: 'High', effortId: 'high', badge: '1214' },
    craft: { available: true, bridgeEnabled: true, mode: 'clean' },
  })
  assert.equal(runtimeFromEvents(events, { permission: { id: 'read-only', label: '只读（自定义）' } }).permission.label, '只读（自定义）')
  assert.equal(runtimeFromEvents([], { permission: { id: 'workspace-write' } }).permission.label, '工作区可写')
  assert.equal(runtimeFromEvents([]), null)
  const selected = runtimeFromEvents([
    ...events,
    { type: 'model/selection', data: { provider: 'deepseek-official', model: 'deepseek-v4-pro', reasoningEffort: 'low' } },
  ])
  assert.equal(selected.model.provider, 'deepseek-official')
  assert.equal(selected.model.id, 'deepseek-v4-pro')
  assert.equal(selected.model.name, 'DeepSeek-V4-Pro')
  assert.equal(selected.model.effort, 'Low')
  assert.equal(selected.model.effortId, 'low')
  assert.equal(selected.model.badge, undefined)
  const reselected = runtimeFromEvents([
    ...events,
    { type: 'model/selection', data: { provider: 'deepseek-official', model: 'deepseek-v4-pro', reasoningEffort: 'low' } },
    { type: 'model/selection', data: { provider: 'deepseek-official', model: 'deepseek-flash', reasoningEffort: 'high' } },
  ])
  assert.equal(reselected.model.name, 'DeepSeek-V4.1-Flash')
  assert.equal(reselected.model.effort, 'High')
  assert.equal(reselected.model.badge, '1214')
})

test('Craft status defaults to bridge-on clean mode, respects both switches, and hides when plugin state is absent', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-craft-state-'))
  try {
    assert.equal(readCraftStatus({ dshHome: home }), null)
    const root = path.join(home, 'plugins-data', 'craft-anything')
    fs.mkdirSync(root, { recursive: true })
    assert.deepEqual(readCraftStatus({ dshHome: home }), { available: true, bridgeEnabled: true, mode: 'clean' })
    fs.writeFileSync(path.join(root, 'mode.json'), JSON.stringify({ mode: 'deep' }))
    fs.writeFileSync(path.join(root, 'bridge.json'), JSON.stringify({ enabled: false }))
    assert.deepEqual(readCraftStatus({ dshHome: home }), { available: true, bridgeEnabled: false, mode: 'deep' })
  } finally {
    fs.rmSync(home, { recursive: true, force: true })
  }
})
