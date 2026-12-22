import { mkdtemp } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { MobileBridge } from '../src/bridge.js'
import { createBridgeHttpServer, normalizeBasePath } from '../src/http-server.js'
import { JsonStateStore } from '../src/store.js'

export async function createTestStack(options = {}) {
  const dataDir = options.dataDir ?? await mkdtemp(path.join(tmpdir(), 'dsh-mobile-bridge-test-'))
  const store = new JsonStateStore({ dataDir })
  await store.init()
  const tasks = options.tasks ?? [{
    id: 'session-1',
    sessionId: 'session-1',
    sessionTitle: '修复登录页面',
    workspaceId: 'workspace-1',
    workspaceTitle: '示例项目',
    running: true,
    state: 'running',
    waitingApproval: false,
    todos: [
      { content: '定位问题', status: 'completed' },
      { content: '修改代码', status: 'in_progress' },
      { content: '运行测试', status: 'pending' },
    ],
    counts: { pending: 1, inProgress: 1, completed: 1, total: 3 },
    currentTask: '修改代码',
    todosAreHistory: false,
    history: [{
      id: 'session-1:turn:1',
      turn: 1,
      capturedAt: 900,
      todos: [{ content: '上一轮步骤', status: 'completed' }],
      counts: { pending: 0, inProgress: 0, completed: 1, total: 1 },
    }],
    updatedAt: 1000,
  }]
  const conversationCalls = []
  const messageCalls = []
  const deliverableCalls = []
  const downloadCalls = []
  const createCalls = []
  const cancelCalls = []
  const taskSource = options.taskSource ?? {
    async collect() { return tasks },
    describeSession(session) {
      return { sessionTitle: '修复登录页面', workspaceId: 'workspace-1', workspaceTitle: '示例项目' }
    },
    async readConversation(sessionId, requestOptions) {
      conversationCalls.push({ sessionId, ...requestOptions })
      return {
        messages: [
          { id: 'user:1', seq: 1, time: 10, role: 'user', text: '请继续修复测试', truncated: false },
          { id: 'assistant:2', seq: 2, time: 20, role: 'assistant', text: '正在继续处理。', truncated: false },
        ],
        hasMore: false,
        nextBeforeSeq: undefined,
        running: true,
      }
    },
    async sendMessage(sessionId, text, mode, clientRequestId, images = []) {
      messageCalls.push({ sessionId, text, mode, clientRequestId, images })
      return { accepted: true, requestId: `mobile-${clientRequestId || 'generated'}` }
    },
    async listDeliverables(sessionId) {
      deliverableCalls.push(sessionId)
      return [{
        id: '10:0',
        seq: 10,
        index: 0,
        turn: 1,
        name: '交付文件.txt',
        description: '测试成果文件',
        presentedAt: 100,
        size: 5,
      }]
    },
    async readDeliverable(sessionId, seq, index) {
      downloadCalls.push({ sessionId, seq, index })
      if (seq !== 10 || index !== 0) return { ok: false, code: 'deliverable_not_found' }
      return { ok: true, name: '交付文件.txt', description: '测试成果文件', data: new Uint8Array([104, 101, 108, 108, 111]) }
    },
    async createTask(input) {
      createCalls.push(input)
      return {
        accepted: true,
        sessionId: 'new-task-session',
        requestId: `mobile-${input.clientRequestId || 'generated'}`,
        workspaceId: input.workspaceId || 'workspace-1',
        workspaceTitle: '示例项目',
      }
    },
    async cancelTask(sessionId) {
      cancelCalls.push(sessionId)
      return { accepted: true }
    },
    async listFiles(sessionId) {
      const items = await this.listDeliverables(sessionId)
      return items.map(item => ({ ...item, id: `presented:${item.seq}:${item.index}`, source: 'presented', modifiedAt: item.presentedAt }))
    },
    async readSessionFile(sessionId, source, seq, index) {
      if (source !== 'presented') return { ok: false, code: 'deliverable_not_found' }
      return this.readDeliverable(sessionId, seq, index)
    },
    getImagePolicy() {
      return { maxImageBytes: 4 * 1024 * 1024, maxImagesPerMessage: 4, maxMessageImageBytes: 12 * 1024 * 1024,
        maxImagePixels: 20000000, maxImageDimension: 8000, mediaTypes: ['image/png', 'image/jpeg', 'image/webp', 'image/gif'] }
    },
    async readAttachment(sessionId, attachmentId) {
      if (attachmentId !== 'att-image-1') return { ok: false, code: 'attachment_not_found' }
      return { ok: true, name: '示例.png', mediaType: 'image/png', data: new Uint8Array([137, 80, 78, 71]) }
    },
    async readAccountBalance() {
      return { status: 'ready', topUpUrl: 'https://platform.deepseek.com/top_up', wallets: [
        { currency: 'CNY', balance: '12.34', kind: 'normal' },
        { currency: 'CNY', balance: '1.50', kind: 'bonus' },
      ] }
    },
  }
  const bridge = new MobileBridge({
    store,
    taskSource,
    fallbackTimeoutMs: options.fallbackTimeoutMs ?? 500,
    onError: options.onError,
  })
  const config = {
    listenHost: '127.0.0.1',
    listenPort: 0,
    basePath: normalizeBasePath(options.basePath ?? ''),
    publicBaseUrl: '',
    approvalFallbackMs: bridge.fallbackTimeoutMs,
    pairRateLimit: 100,
    allowInsecureLan: false,
    trustProxyHeaders: false,
    testApprovalEnabled: true,
    ...options.config,
  }
  const http = createBridgeHttpServer({ bridge, store, config })
  const { port } = await http.listen()
  const base = `http://127.0.0.1:${port}${config.basePath}`
  return {
    dataDir, store, bridge, http, config, base, tasks, conversationCalls, messageCalls,
    deliverableCalls, downloadCalls, createCalls, cancelCalls,
  }
}

export function fakeApprovalRequest({ id = 'call-1', text = 'run tests', args = { command: 'npm test', token: 'secret-token' } } = {}) {
  const controller = new AbortController()
  const session = {
    id: 'session-1',
    snapshotEvents() {
      return [{ type: 'tool/call', seq: 1, time: 1, data: { callId: id, name: 'pwsh', arguments: JSON.stringify(args) } }]
    },
  }
  const request = {
    agent: { id: 'session-1', session },
    toolName: 'pwsh',
    callId: id,
    reason: '需要运行受限命令',
    displayReason: { en: 'Run a restricted command', zh: '需要运行受限命令' },
    signal: controller.signal,
  }
  return { request, controller }
}

export async function readSseUntil(reader, predicate, timeoutMs = 3000) {
  const decoder = new TextDecoder()
  let buffer = ''
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    const remaining = deadline - Date.now()
    const result = await Promise.race([
      reader.read(),
      new Promise((_, reject) => setTimeout(() => reject(new Error('SSE timeout; buffer=' + buffer.slice(-500))), remaining)),
    ])
    if (result.done) throw new Error('SSE closed before expected event; buffer=' + buffer.slice(-500))
    buffer += decoder.decode(result.value, { stream: true })
    let boundary
    while ((boundary = buffer.indexOf('\n\n')) >= 0) {
      const block = buffer.slice(0, boundary)
      buffer = buffer.slice(boundary + 2)
      const dataLine = block.split('\n').find(line => line.startsWith('data: '))
      if (dataLine && predicate(block, dataLine)) return { block, data: JSON.parse(dataLine.slice(6)) }
    }
  }
  throw new Error('SSE timeout; buffer=' + buffer.slice(-500))
}
