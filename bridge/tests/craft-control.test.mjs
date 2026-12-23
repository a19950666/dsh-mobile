import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import { readCraftStatus } from '../src/craft-status.js'
import { updateCraftState } from '../src/craft-control.js'

test('Craft controls call only the loopback plugin API with its in-memory bearer and validated JSON', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-craft-control-'))
  try {
    const root = path.join(home, 'plugins-data', 'craft-anything')
    fs.mkdirSync(root, { recursive: true })
    fs.writeFileSync(path.join(root, 'http.token'), 'a'.repeat(64))
    fs.writeFileSync(path.join(root, 'bridge.json'), JSON.stringify({ enabled: true }))
    const calls = []
    const fakeFetch = async (url, options) => {
      calls.push({ url: String(url), options })
      if (String(url).endsWith('/bridge')) fs.writeFileSync(path.join(root, 'bridge.json'), JSON.stringify({ enabled: false }))
      if (String(url).endsWith('/mode')) fs.writeFileSync(path.join(root, 'mode.json'), JSON.stringify({ mode: 'deep' }))
      return { ok: true, status: 200, json: async () => ({ ok: true }) }
    }
    const bridge = await updateCraftState({ kind: 'bridge', value: false, origin: 'http://127.0.0.1:12345/', dshHome: home, fetchImpl: fakeFetch })
    assert.equal(bridge.ok, true)
    assert.deepEqual(readCraftStatus({ dshHome: home }), { available: true, bridgeEnabled: false, mode: 'clean' })
    const mode = await updateCraftState({ kind: 'mode', value: 'deep', origin: 'http://127.0.0.1:12345', dshHome: home, fetchImpl: fakeFetch })
    assert.equal(mode.ok, true)
    assert.deepEqual(readCraftStatus({ dshHome: home }), { available: true, bridgeEnabled: false, mode: 'deep' })
    assert.equal(calls[0].url, 'http://127.0.0.1:12345/craft-anything/api/bridge')
    assert.equal(calls[1].url, 'http://127.0.0.1:12345/craft-anything/api/mode')
    assert.equal(calls[0].options.method, 'POST')
    assert.equal(calls[0].options.headers.Authorization, `Bearer ${'a'.repeat(64)}`)
    assert.deepEqual(JSON.parse(calls[0].options.body), { enabled: false })
    assert.deepEqual(JSON.parse(calls[1].options.body), { mode: 'deep' })
    await assert.rejects(updateCraftState({ kind: 'mode', value: 'clean', origin: 'https://not-local.invalid', dshHome: home, fetchImpl: fakeFetch }), error => error.code === 'craft_unavailable')
    await assert.rejects(updateCraftState({ kind: 'mode', value: 'invalid', origin: 'http://127.0.0.1:12345', dshHome: home, fetchImpl: fakeFetch }), error => error.code === 'craft_invalid_change')
    assert.equal(calls.length, 2)
  } finally {
    fs.rmSync(home, { recursive: true, force: true })
  }
})
