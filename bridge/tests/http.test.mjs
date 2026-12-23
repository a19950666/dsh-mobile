import assert from 'node:assert/strict'
import test from 'node:test'
import { isSecureRequest } from '../src/http-server.js'
import { createTestStack, fakeApprovalRequest, readSseUntil } from './fixtures.mjs'

async function json(response) {
  return { status: response.status, body: await response.json(), headers: response.headers }
}

async function pair(base, code, name = '测试手机') {
  return json(await fetch(`${base}/v1/pair`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ code, deviceName: name, platform: 'HarmonyOS' }),
  }))
}

test('health, pairing, auth, snapshot, and one-shot decision end to end', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const base = stack.base

  const health = await json(await fetch(`${base}/health`))
  assert.equal(health.status, 200)
  assert.equal(health.body.service, 'dsh-mobile-bridge')

  assert.equal((await json(await fetch(`${base}/v1/snapshot`))).status, 401)
  assert.equal((await pair(base, 'AAAA-BBBB-CCCC')).status, 401)

  const issued = await stack.store.issuePairing(600)
  const paired = await pair(base, issued.code.toLowerCase().replaceAll('-', ' '))
  assert.equal(paired.status, 201)
  assert.equal(paired.body.deviceName, '测试手机')
  assert.ok(paired.body.token.length >= 40)
  assert.equal((await pair(base, issued.code)).status, 401, 'pairing code is one-time')
  assert.equal(JSON.stringify(stack.store.state).includes(paired.body.token), false, 'only token hash is stored')

  const headers = { authorization: `Bearer ${paired.body.token}` }
  const snapshot = await json(await fetch(`${base}/v1/snapshot`, { headers }))
  assert.equal(snapshot.status, 200)
  assert.equal(snapshot.body.protocol, 1)
  assert.equal(snapshot.body.tasks.length, 1)
  assert.equal(snapshot.body.tasks[0].sessionTitle, '修复登录页面')
  assert.equal(snapshot.body.tasks[0].counts.inProgress, 1)
  assert.equal(snapshot.body.approvals.length, 0)

  const sseResponse = await fetch(`${base}/v1/events`, { headers })
  assert.equal(sseResponse.status, 200)
  assert.match(sseResponse.headers.get('content-type'), /text\/event-stream/)
  const reader = sseResponse.body.getReader()
  t.after(async () => { await reader.cancel().catch(() => {}) })
  const initial = await readSseUntil(reader, block => block.includes('event: snapshot'))
  assert.equal(initial.data.tasks[0].sessionId, 'session-1')

  const { request, controller } = fakeApprovalRequest()
  let delegated = 0
  const outcomePromise = stack.bridge.handleApproval(request, async () => { delegated++; return 'rejected' })
  const arrival = await readSseUntil(reader, (block, line) => block.includes('event: snapshot')
    && JSON.parse(line.slice(6)).approvals.length === 1)
  const approval = arrival.data.approvals[0]
  assert.equal(approval.kind, 'permission')
  assert.equal(approval.toolLabel, 'PowerShell 命令')
  assert.equal(approval.sessionTitle, '修复登录页面')
  assert.equal(approval.reason, '需要运行受限命令')
  assert.match(approval.argsText, /npm test/)
  assert.equal(approval.argsText.includes('secret-token'), false)
  assert.equal('signal' in approval, false)
  assert.equal(arrival.data.tasks[0].waitingApproval, true)
  assert.equal(arrival.data.tasks[0].state, 'waiting_approval')

  const decision = await json(await fetch(`${base}/v1/approvals/${approval.id}/decision`, {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json' },
    body: JSON.stringify({ decision: 'allow' }),
  }))
  assert.equal(decision.status, 200)
  assert.equal(decision.body.outcome, 'allowed-once')
  assert.equal(decision.body.oneShot, true)
  assert.equal(await outcomePromise, 'allowed-once')
  assert.equal(delegated, 0)

  const after = await readSseUntil(reader, (block, line) => block.includes('event: snapshot')
    && JSON.parse(line.slice(6)).approvals.length === 0)
  assert.equal(after.data.tasks[0].waitingApproval, false)
  const duplicate = await fetch(`${base}/v1/approvals/${approval.id}/decision`, {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json' },
    body: JSON.stringify({ decision: 'allow' }),
  })
  assert.equal(duplicate.status, 409)

  const rejectedCall = fakeApprovalRequest({ id: 'call-2', args: { command: 'remove-item x' } })
  const rejectedOutcome = stack.bridge.handleApproval(rejectedCall.request, async () => 'unavailable')
  const pendingReject = stack.bridge.queue.list().find(item => item.callId === 'call-2')
  const rejected = await json(await fetch(`${base}/v1/approvals/${pendingReject.id}/decision`, {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json' },
    body: JSON.stringify({ decision: 'reject' }),
  }))
  assert.equal(rejected.status, 200)
  assert.equal(rejected.body.outcome, 'rejected')
  assert.equal(await rejectedOutcome, 'rejected')
  controller.abort()
  assert.equal(stack.store.listDevices().filter(item => item.revokedAt === null).length, 1)

  const unpair = await fetch(`${base}/v1/unpair`, { method: 'POST', headers })
  assert.equal(unpair.status, 200)
  assert.equal((await fetch(`${base}/v1/snapshot`, { headers })).status, 401)
})

test('unanswered requests fall back to the desktop answerer and cannot be decided late', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 120 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const code = await stack.store.issuePairing(600)
  const token = (await pair(stack.base, code.code)).body.token
  const headers = { authorization: `Bearer ${token}` }
  const { request } = fakeApprovalRequest({ id: 'fallback-call' })
  let delegated = 0
  const outcome = stack.bridge.handleApproval(request, async () => { delegated++; return 'rejected' })
  await new Promise(resolve => setTimeout(resolve, 20))
  const pending = stack.bridge.queue.list()[0]
  assert.ok(pending)
  assert.equal(await outcome, 'rejected')
  assert.equal(delegated, 1)
  const late = await fetch(`${stack.base}/v1/approvals/${pending.id}/decision`, {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json' },
    body: JSON.stringify({ decision: 'allow' }),
  })
  assert.equal(late.status, 409)
})

test('browser Origins are rejected and TLS is required for non-loopback peers', async t => {
  const stack = await createTestStack()
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const code = await stack.store.issuePairing(600)
  const origin = await fetch(`${stack.base}/v1/pair`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', origin: 'https://evil.example' },
    body: JSON.stringify({ code: code.code }),
  })
  assert.equal(origin.status, 403)

  assert.equal(isSecureRequest({ socket: { remoteAddress: '203.0.113.10' }, headers: {} }, {}), false)
  assert.equal(isSecureRequest({ socket: { remoteAddress: '203.0.113.10' }, headers: { 'x-forwarded-proto': 'https' } }, {}), false)
  assert.equal(isSecureRequest({ socket: { remoteAddress: '203.0.113.10' }, headers: { 'x-forwarded-proto': 'https' } }, { trustProxyHeaders: true }), true)
  assert.equal(isSecureRequest({ socket: { remoteAddress: '127.0.0.1' }, headers: {} }, {}), true)
  assert.equal(isSecureRequest({ socket: { remoteAddress: '203.0.113.10' }, headers: {} }, { allowInsecureLan: true }), true)
})

test('admin API requires the local token, issues codes, lists/revokes devices, and supports safe test approvals', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 5000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const admin = { 'x-dsh-admin-token': stack.store.adminToken, 'content-type': 'application/json' }

  assert.equal((await fetch(`${stack.base}/_admin/status`)).status, 403)
  const status = await json(await fetch(`${stack.base}/_admin/status`, { headers: admin }))
  assert.equal(status.status, 200)
  assert.equal(status.body.pendingApprovals, 0)
  assert.equal(status.body.port > 0, true)

  const issued = await json(await fetch(`${stack.base}/_admin/pairing/new`, {
    method: 'POST', headers: admin, body: JSON.stringify({ ttlSeconds: 120 }),
  }))
  assert.equal(issued.status, 201)
  assert.match(issued.body.code, /^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/)
  const paired = await pair(stack.base, issued.body.code)
  assert.equal(paired.status, 201)
  const auth = { authorization: `Bearer ${paired.body.token}` }

  const testApproval = await json(await fetch(`${stack.base}/_admin/test-approval`, {
    method: 'POST', headers: admin, body: JSON.stringify({ reason: '仅用于测试' }),
  }))
  assert.equal(testApproval.status, 201)
  assert.ok(testApproval.body.id)
  const snapshot = await json(await fetch(`${stack.base}/v1/snapshot`, { headers: auth }))
  assert.equal(snapshot.body.approvals.length, 1)
  assert.equal(snapshot.body.approvals[0].kind, 'test')
  assert.equal(snapshot.body.approvals[0].reason, '仅用于测试')
  const reject = await json(await fetch(`${stack.base}/v1/approvals/${testApproval.body.id}/decision`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ decision: 'reject' }),
  }))
  assert.equal(reject.body.outcome, 'rejected')

  const devicesBefore = await json(await fetch(`${stack.base}/_admin/devices`, { headers: admin }))
  assert.equal(devicesBefore.body.devices.length, 1)
  assert.equal('tokenHash' in devicesBefore.body.devices[0], false)
  const revoke = await fetch(`${stack.base}/_admin/devices/${paired.body.deviceId}/revoke`, { method: 'POST', headers: admin })
  assert.equal(revoke.status, 200)
  assert.equal((await fetch(`${stack.base}/v1/snapshot`, { headers: auth })).status, 401)

  const audit = await json(await fetch(`${stack.base}/_admin/audit?limit=20`, { headers: admin }))
  assert.ok(audit.body.audit.some(entry => entry.action === 'approval_rejected'))
  assert.ok(audit.body.audit.some(entry => entry.action === 'device_revoked'))
})

test('a reverse-proxy path prefix is supported for every mobile route', async t => {
  const stack = await createTestStack({ basePath: '/dsh-mobile/' })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  assert.equal(stack.config.basePath, '/dsh-mobile')
  const health = await json(await fetch(`${stack.base}/health`))
  assert.equal(health.status, 200)
  assert.equal((await fetch('http://127.0.0.1:' + stack.http.status.port + '/health')).status, 404)
})

test('paired phone can sync a conversation and send a follow-up through the DSH controller', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '对话测试手机')
  assert.equal(paired.status, 201)
  const auth = { authorization: `Bearer ${paired.body.token}` }

  const denied = await fetch(`${stack.base}/v1/sessions/session-1/conversation`)
  assert.equal(denied.status, 401)
  const conversation = await json(await fetch(`${stack.base}/v1/sessions/session-1/conversation?limit=20`, { headers: auth }))
  assert.equal(conversation.status, 200)
  assert.equal(conversation.body.protocol, 1)
  assert.equal(conversation.body.sessionId, 'session-1')
  assert.equal(conversation.body.messages.length, 2)
  assert.equal(conversation.body.messages[0].role, 'user')
  assert.equal(conversation.body.messages[1].text, '正在继续处理。')
  assert.deepEqual(stack.conversationCalls.at(-1), { sessionId: 'session-1', limit: 20, beforeSeq: undefined })

  const sent = await json(await fetch(`${stack.base}/v1/sessions/session-1/messages`, {
    method: 'POST',
    headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ text: '  请继续完成剩余步骤  ', mode: 'steer', clientRequestId: 'req-123' }),
  }))
  assert.equal(sent.status, 202)
  assert.equal(sent.body.accepted, true)
  assert.equal(sent.body.mode, 'steer')
  assert.equal(sent.body.requestId, 'mobile-req-123')
  assert.deepEqual(stack.messageCalls.at(-1), {
    sessionId: 'session-1', text: '请继续完成剩余步骤', mode: 'steer', clientRequestId: 'req-123', images: [],
  })
  assert.ok(stack.store.state.audit.some(entry => entry.action === 'message_sent' && entry.sessionId === 'session-1'))
  assert.equal(JSON.stringify(stack.store.state.audit).includes('请继续完成剩余步骤'), false, 'message body is not audited')

  for (const payload of [{ text: '   ' }, { text: 'x'.repeat(4001) }, { text: 'ok', mode: 'invalid' }, { text: 'ok', clientRequestId: '../bad' }]) {
    const invalid = await fetch(`${stack.base}/v1/sessions/session-1/messages`, {
      method: 'POST',
      headers: { ...auth, 'content-type': 'application/json' },
      body: JSON.stringify(payload),
    })
    assert.equal(invalid.status, 400)
  }
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/conversation?limit=0`, { headers: auth })).status, 400)
  assert.equal((await fetch(`${stack.base}/v1/sessions/bad..id/conversation`, { headers: auth })).status, 400)

  stack.bridge.taskSource.sendMessage = async () => {
    const error = new Error('session disappeared')
    error.code = 'session/not-found'
    throw error
  }
  const missing = await json(await fetch(`${stack.base}/v1/sessions/missing-session/messages`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ text: '继续' }),
  }))
  assert.equal(missing.status, 404)
  assert.equal(missing.body.error, 'session_not_found')
})

test('paired phone lists presented deliverables and downloads bytes as an attachment', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '下载测试手机')
  assert.equal(paired.status, 201)
  const auth = { authorization: `Bearer ${paired.body.token}` }

  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/deliverables`)).status, 401)
  const listed = await json(await fetch(`${stack.base}/v1/sessions/session-1/deliverables`, { headers: auth }))
  assert.equal(listed.status, 200)
  assert.equal(listed.body.protocol, 1)
  assert.equal(listed.body.sessionId, 'session-1')
  assert.equal(listed.body.deliverables.length, 1)
  assert.equal(listed.body.deliverables[0].name, '交付文件.txt')
  assert.equal(listed.body.deliverables[0].description, '测试成果文件')
  assert.equal('path' in listed.body.deliverables[0], false)
  assert.equal(JSON.stringify(listed.body).includes('C:\\\\'), false)
  assert.deepEqual(stack.deliverableCalls.at(-1), 'session-1')

  const downloaded = await fetch(`${stack.base}/v1/sessions/session-1/deliverables/10/0`, { headers: auth })
  assert.equal(downloaded.status, 200)
  assert.equal(downloaded.headers.get('content-type'), 'text/plain; charset=utf-8')
  assert.equal(downloaded.headers.get('cache-control'), 'private, no-store')
  assert.equal(downloaded.headers.get('x-content-type-options'), 'nosniff')
  assert.match(downloaded.headers.get('content-disposition'), /^attachment; filename=".{4}\.txt"; filename\*=UTF-8''/)
  assert.deepEqual([...new Uint8Array(await downloaded.arrayBuffer())], [104, 101, 108, 108, 111])
  assert.deepEqual(stack.downloadCalls.at(-1), { sessionId: 'session-1', seq: 10, index: 0 })

  const missing = await json(await fetch(`${stack.base}/v1/sessions/session-1/deliverables/999/0`, { headers: auth }))
  assert.equal(missing.status, 404)
  assert.equal(missing.body.error, 'deliverable_not_found')
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/deliverables/10/1001`, { headers: auth })).status, 400)
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/deliverables/10/0`, { headers: auth, method: 'POST' })).status, 405)

  stack.bridge.taskSource.readDeliverable = async () => {
    const error = new Error('too large')
    error.code = 'workspace-file/too-large'
    throw error
  }
  const tooLarge = await json(await fetch(`${stack.base}/v1/sessions/session-1/deliverables/10/0`, { headers: auth }))
  assert.equal(tooLarge.status, 502)
  assert.equal(tooLarge.body.error, 'deliverable_read_failed')
})

test('paired phone can create a new task with a first prompt and stop a running task', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '产品体验测试手机')
  assert.equal(paired.status, 201)
  const auth = { authorization: `Bearer ${paired.body.token}` }

  assert.equal((await fetch(`${stack.base}/v1/tasks`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: '未登录不能创建' }),
  })).status, 401)
  const created = await json(await fetch(`${stack.base}/v1/tasks`, {
    method: 'POST',
    headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ workspaceId: 'workspace-1', text: '  帮我分析新品需求  ', clientRequestId: 'new-1' }),
  }))
  assert.equal(created.status, 201)
  assert.equal(created.body.accepted, true)
  assert.equal(created.body.sessionId, 'new-task-session')
  assert.equal(created.body.workspaceTitle, '示例项目')
  assert.equal(created.body.requestId, 'mobile-new-1')
  assert.deepEqual(stack.createCalls.at(-1), { workspaceId: 'workspace-1', text: '帮我分析新品需求', clientRequestId: 'new-1', images: [] })
  assert.ok(stack.store.state.audit.some(entry => entry.action === 'task_created' && entry.sessionId === 'new-task-session'))
  for (const payload of [{}, { text: '   ' }, { text: 'x'.repeat(4001) }, { text: 'ok', workspaceId: '' }, { text: 'ok', clientRequestId: '../bad' }]) {
    assert.equal((await fetch(`${stack.base}/v1/tasks`, {
      method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify(payload),
    })).status, 400)
  }

  const canceled = await json(await fetch(`${stack.base}/v1/sessions/session-1/cancel`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: '{}',
  }))
  assert.equal(canceled.status, 202)
  assert.deepEqual(canceled.body, { ok: true, accepted: true, sessionId: 'session-1' })
  assert.equal(stack.cancelCalls.at(-1), 'session-1')
  assert.ok(stack.store.state.audit.some(entry => entry.action === 'task_stop_requested' && entry.sessionId === 'session-1'))
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/cancel`, { headers: auth })).status, 405)

  stack.bridge.taskSource.createTask = async () => {
    const error = new Error('workspace gone')
    error.code = 'workspace/not-found'
    throw error
  }
  const missingWorkspace = await json(await fetch(`${stack.base}/v1/tasks`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ workspaceId: 'gone', text: '测试' }),
  }))
  assert.equal(missingWorkspace.status, 404)
  assert.equal(missingWorkspace.body.error, 'workspace_not_found')
  stack.bridge.taskSource.cancelTask = async () => {
    const error = new Error('session gone')
    error.code = 'session/not-found'
    throw error
  }
  assert.equal((await fetch(`${stack.base}/v1/sessions/missing/cancel`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: '{}',
  })).status, 404)
})

test('paired phone reads account balance and unified presented/changed files without credentials', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '文件与余额测试手机')
  const auth = { authorization: `Bearer ${paired.body.token}` }
  assert.equal((await fetch(`${stack.base}/v1/account/balance`)).status, 401)
  const balance = await json(await fetch(`${stack.base}/v1/account/balance`, { headers: auth }))
  assert.equal(balance.status, 200)
  assert.equal(balance.body.status, 'ready')
  assert.deepEqual(balance.body.wallets, [
    { currency: 'CNY', balance: '12.34', kind: 'normal' },
    { currency: 'CNY', balance: '1.50', kind: 'bonus' },
  ])
  assert.equal(JSON.stringify(balance.body).includes('token'), false)
  const files = await json(await fetch(`${stack.base}/v1/sessions/session-1/files`, { headers: auth }))
  assert.equal(files.status, 200)
  assert.equal(files.body.files.length, 1)
  assert.equal(files.body.files[0].source, 'presented')
  assert.equal(files.body.files[0].id, 'presented:10:0')
  const downloaded = await fetch(`${stack.base}/v1/sessions/session-1/files/presented/10/0`, { headers: auth })
  assert.equal(downloaded.status, 200)
  assert.deepEqual([...new Uint8Array(await downloaded.arrayBuffer())], [104, 101, 108, 108, 111])
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/files/changed/10/0`, { headers: auth })).status, 404)
})

test('paired phone uploads validated image parts, reads session images and sees only the official top-up link', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '图片上传测试手机')
  const auth = { authorization: `Bearer ${paired.body.token}` }
  const image = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
  const policy = await json(await fetch(`${stack.base}/v1/image-policy`, { headers: auth }))
  assert.equal(policy.status, 200)
  assert.equal(policy.body.maxImagesPerMessage, 4)
  assert.deepEqual(policy.body.mediaTypes, ['image/png', 'image/jpeg', 'image/webp', 'image/gif'])
  const balance = await json(await fetch(`${stack.base}/v1/account/balance`, { headers: auth }))
  assert.equal(balance.body.topUpUrl, 'https://platform.deepseek.com/top_up')

  const body = { sessionId: 'session-1', clientRequestId: 'img-1', images: [{ mediaType: 'image/png', data: image, name: '  截图\u0000一.png  ' }] }
  const sent = await json(await fetch(`${stack.base}/v1/sessions/session-1/messages`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify(body),
  }))
  assert.equal(sent.status, 202)
  assert.equal(sent.body.imageCount, 1)
  assert.equal(sent.body.requestId, 'mobile-img-1')
  assert.equal(stack.messageCalls.at(-1).sessionId, 'session-1')
  assert.deepEqual(stack.messageCalls.at(-1).images, [{ mediaType: 'image/png', data: image, name: '截图一.png' }])
  assert.equal(JSON.stringify(stack.store.state.audit).includes('iVBORw0KGgo'), false, 'image bytes are never audited')
  assert.ok(stack.store.state.audit.some(entry => entry.action === 'message_sent' && entry.imageCount === 1))

  for (const images of [
    [{ mediaType: 'image/svg+xml', data: image, name: 'x.svg' }],
    [{ mediaType: 'image/png', data: 'not-base64', name: 'x.png' }],
    Array.from({ length: 11 }, () => ({ mediaType: 'image/png', data: image, name: 'x.png' })),
  ]) {
    const rejected = await fetch(`${stack.base}/v1/sessions/session-1/messages`, {
      method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ text: '', images }),
    })
    assert.ok(rejected.status === 400 || rejected.status === 415)
  }
  const created = await json(await fetch(`${stack.base}/v1/tasks`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' },
    body: JSON.stringify({ workspaceId: 'workspace-1', text: '看图', clientRequestId: 'img-task', images: body.images }),
  }))
  assert.equal(created.status, 201)
  assert.equal(created.body.imageCount, 1)
  assert.equal(stack.createCalls.at(-1).images.length, 1)

  const attachment = await fetch(`${stack.base}/v1/sessions/session-1/attachments/att-image-1`, { headers: auth })
  assert.equal(attachment.status, 200)
  assert.equal(attachment.headers.get('content-type'), 'image/png')
  assert.deepEqual([...new Uint8Array(await attachment.arrayBuffer())], [137, 80, 78, 71])
  assert.equal((await fetch(`${stack.base}/v1/sessions/session-1/attachments/missing`, { headers: auth })).status, 404)
  assert.equal((await fetch(`${stack.base}/v1/attachments/att-image-1`, { headers: auth })).status, 404)
})
