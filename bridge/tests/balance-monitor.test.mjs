import assert from 'node:assert/strict'
import test from 'node:test'
import { BalanceMonitor } from '../src/balance-monitor.js'
import { createTestStack } from './fixtures.mjs'

async function pair(base, code, name = '测试手机') {
  const response = await fetch(`${base}/v1/pair`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ code, deviceName: name, platform: 'HarmonyOS' }),
  })
  return { status: response.status, body: await response.json() }
}

test('low-balance monitor alerts on entering low state, throttles reminders, clears on recovery and can be disabled', async () => {
  let now = 1_000_000
  let balance = {
    status: 'ready',
    wallets: [
      { currency: 'CNY', balance: '12.00', kind: 'normal' },
      { currency: 'CNY', balance: '2.00', kind: 'bonus' },
      { currency: 'USD', balance: '1.00', kind: 'normal' },
    ],
  }
  let persists = 0
  let changes = 0
  const store = { state: {}, async persist() { persists += 1 } }
  const monitor = new BalanceMonitor({
    store, readBalance: async () => balance, now: () => now,
    reminderIntervalMs: 6 * 60 * 60 * 1000, onChange: () => { changes += 1 },
  })
  assert.equal(monitor.getState().thresholdCny, 10)
  assert.equal(monitor.getState().enabled, true)
  let state = await monitor.check()
  assert.equal(state.status, 'ready')
  assert.equal(state.balanceCny, 14)
  assert.equal(state.low, false)
  assert.equal(state.eventId, 0)
  assert.equal(changes, 1, 'healthy first status persists but generates no alert event')

  balance = { ...balance, wallets: [
    { currency: 'CNY', balance: '8.00', kind: 'normal' },
    { currency: 'CNY', balance: '1.00', kind: 'bonus' },
    { currency: 'USD', balance: '0.01', kind: 'normal' },
  ] }
  state = await monitor.check()
  assert.equal(state.balanceCny, 9)
  assert.equal(state.low, true)
  assert.equal(state.eventId, 1)
  assert.equal(changes, 2)
  state = await monitor.check()
  assert.equal(state.eventId, 1, 'still-low polling does not spam')
  assert.equal(changes, 2)

  now += 6 * 60 * 60 * 1000
  state = await monitor.check()
  assert.equal(state.eventId, 2, 'still-low reminder is emitted after cooldown')
  assert.equal(changes, 3)

  state = await monitor.updateSettings({ thresholdCny: 5 })
  assert.equal(state.low, false)
  assert.equal(state.eventId, 2)
  balance = { ...balance, wallets: [{ currency: 'CNY', balance: '4.25', kind: 'normal' }] }
  state = await monitor.check()
  assert.equal(state.low, true)
  assert.equal(state.eventId, 3)
  state = await monitor.updateSettings({ enabled: false })
  assert.equal(state.low, false)
  assert.equal(state.eventId, 3, 'disabling clears the alert without manufacturing another event')
  balance = { ...balance, wallets: [{ currency: 'CNY', balance: '1.00', kind: 'normal' }] }
  state = await monitor.check()
  assert.equal(state.low, false, 'disabled monitor never alerts')
  state = await monitor.updateSettings({ enabled: true, thresholdCny: 10 })
  assert.equal(state.low, true)
  assert.equal(state.eventId, 4)

  balance = { status: 'signed_out', wallets: [] }
  state = await monitor.check()
  assert.equal(state.status, 'signed_out')
  assert.equal(state.low, false)
  balance = { status: 'ready', wallets: [{ currency: 'CNY', balance: '50.00', kind: 'normal' }] }
  state = await monitor.check()
  assert.equal(state.low, false)
  assert.equal(state.balanceCny, 50)
  assert.equal(state.eventId, 4)
  assert.ok(persists > 0)
  assert.ok(store.state.balanceAlert.thresholdCny === 10)
})

test('paired phone updates low-balance settings and receives persisted alert event in snapshots', async t => {
  const stack = await createTestStack({ fallbackTimeoutMs: 4000 })
  t.after(async () => { stack.bridge.dispose(); await stack.http.close() })
  const issued = await stack.store.issuePairing(600)
  const paired = await pair(stack.base, issued.code, '低余额提醒测试手机')
  const auth = { authorization: `Bearer ${paired.body.token}` }
  let now = 5_000_000
  const monitor = new BalanceMonitor({
    store: stack.store, now: () => now, reminderIntervalMs: 6 * 60 * 60 * 1000,
    readBalance: async () => ({ status: 'ready', topUpUrl: 'https://platform.deepseek.com/top_up', wallets: [
      { currency: 'CNY', balance: '6.80', kind: 'normal' },
      { currency: 'CNY', balance: '0', kind: 'bonus' },
    ] }),
    onChange: () => stack.bridge.requestRefresh(0),
  })
  stack.bridge.balanceMonitor = monitor

  assert.equal((await fetch(`${stack.base}/v1/balance-alert/settings`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"thresholdCny":10}',
  })).status, 401)
  const updated = await fetch(`${stack.base}/v1/balance-alert/settings`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: JSON.stringify({ enabled: true, thresholdCny: 10 }),
  })
  assert.equal(updated.status, 200)
  assert.equal((await updated.json()).thresholdCny, 10)
  assert.equal((await fetch(`${stack.base}/v1/balance-alert/settings`, {
    method: 'POST', headers: { ...auth, 'content-type': 'application/json' }, body: '{"thresholdCny":0}',
  })).status, 400)

  await monitor.check()
  await new Promise(resolve => setTimeout(resolve, 30))
  const snap = await (await fetch(`${stack.base}/v1/snapshot`, { headers: auth })).json()
  assert.equal(snap.balanceAlert.enabled, true)
  assert.equal(snap.balanceAlert.status, 'ready')
  assert.equal(snap.balanceAlert.balanceCny, 6.8)
  assert.equal(snap.balanceAlert.low, true)
  assert.equal(snap.balanceAlert.eventId, 1)
  assert.equal(snap.balanceAlert.thresholdCny, 10)
  assert.ok(stack.store.state.audit.some(entry => entry.action === 'balance_alert_settings_changed' && entry.thresholdCny === 10))
  assert.equal(JSON.stringify(snap.balanceAlert).includes('token'), false)
})
