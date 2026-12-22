import assert from 'node:assert/strict'
import test from 'node:test'
import { ApprovalQueue } from '../src/approval-queue.js'

const view = (signal) => ({ toolName: 'pwsh', reason: 'test', signal })

test('only the first phone decision wins and grants are one-shot', async () => {
  const queue = new ApprovalQueue({ fallbackTimeoutMs: 10_000 })
  let delegated = 0
  const pending = queue.add(view(), async () => { delegated++; return 'unavailable' })
  assert.equal(queue.size, 1)
  assert.equal(queue.list()[0].toolName, 'pwsh')
  assert.deepEqual(queue.decide(pending.id, 'allow'), { ok: true, outcome: 'allowed-once' })
  assert.deepEqual(queue.decide(pending.id, 'reject'), { ok: false, code: 'approval_not_pending' })
  assert.equal(await pending.promise, 'allowed-once')
  assert.equal(queue.size, 0)
  assert.equal(delegated, 0)
})

test('reject resolves rejected and never invokes the desktop fallback', async () => {
  const queue = new ApprovalQueue({ fallbackTimeoutMs: 10_000 })
  let delegated = 0
  const pending = queue.add(view(), async () => { delegated++; return 'unavailable' })
  assert.deepEqual(queue.decide(pending.id, 'reject'), { ok: true, outcome: 'rejected' })
  assert.equal(await pending.promise, 'rejected')
  assert.equal(delegated, 0)
})

test('a fallback timeout delegates to the next desktop answerer exactly once', async () => {
  const queue = new ApprovalQueue({ fallbackTimeoutMs: 25 })
  let delegated = 0
  const pending = queue.add(view(), async () => { delegated++; return 'rejected' })
  assert.equal(await pending.promise, 'rejected')
  assert.equal(delegated, 1)
  assert.equal(queue.size, 0)
  assert.equal(queue.decide(pending.id, 'allow').ok, false)
})

test('aborting a withdrawn request settles cancelled and late decisions fail', async () => {
  const queue = new ApprovalQueue({ fallbackTimeoutMs: 10_000 })
  const controller = new AbortController()
  const pending = queue.add(view(controller.signal), async () => 'unavailable')
  controller.abort()
  assert.equal(await pending.promise, 'cancelled')
  assert.equal(queue.decide(pending.id, 'allow').ok, false)
  assert.equal(queue.size, 0)
})

test('dispose delegates all outstanding requests instead of stranding them', async () => {
  const queue = new ApprovalQueue({ fallbackTimeoutMs: 10_000 })
  const delegated = []
  const first = queue.add(view(), async () => { delegated.push('first'); return 'rejected' })
  const second = queue.add(view(), async () => { delegated.push('second'); return 'unavailable' })
  queue.disposeAll()
  assert.equal(await first.promise, 'rejected')
  assert.equal(await second.promise, 'unavailable')
  assert.deepEqual(delegated.sort(), ['first', 'second'])
  queue.disposeAll()
  assert.equal(queue.size, 0)
})
