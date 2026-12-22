import assert from 'node:assert/strict'
import test from 'node:test'
import {
  createPairingCode,
  normalizePairingCode,
  pickReason,
  sanitizeArguments,
  summarizeToolArguments,
  toolLabel,
} from '../src/protocol.js'

test('pairing codes are grouped, unambiguous, and normalized before comparison', () => {
  for (let i = 0; i < 30; i++) {
    const code = createPairingCode()
    assert.match(code, /^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/)
    assert.equal(normalizePairingCode(code.toLowerCase().replaceAll('-', ' ')), normalizePairingCode(code))
  }
  assert.equal(normalizePairingCode(null), '')
})

test('tool arguments are bounded and obvious secrets are redacted', () => {
  const args = {
    command: 'curl -H "Authorization: Bearer abc.def.ghi" https://example.invalid',
    apiKey: 'sk-should-not-leak',
    nested: { password: 'hunter2', note: 'keep this' },
    big: 'x'.repeat(5000),
    list: Array.from({ length: 60 }, (_, i) => i),
  }
  const safe = sanitizeArguments(args)
  assert.equal(safe.apiKey, '[已隐藏]')
  assert.equal(safe.nested.password, '[已隐藏]')
  assert.equal(safe.nested.note, 'keep this')
  assert.equal(safe.command.includes('abc.def.ghi'), false)
  assert.equal(safe.big.length, 1200)
  assert.equal(safe.list.length, 40)
  const summary = summarizeToolArguments(JSON.stringify(args))
  assert.equal(summary.text.includes('sk-should-not-leak'), false)
  assert.equal(summary.text.includes('hunter2'), false)
  assert.ok(summary.text.length <= 4000)
})

test('invalid JSON arguments still produce bounded display text', () => {
  const result = summarizeToolArguments('not json Bearer abcdefghijklmnop')
  assert.equal(result.parsed, null)
  assert.equal(result.text.includes('abcdefghijklmnop'), false)
  assert.equal(summarizeToolArguments(undefined).text, undefined)
})

test('display helpers prioritize localized reason and map common tools', () => {
  assert.equal(pickReason({ reason: 'raw', displayReason: { en: 'English', zh: '中文原因' } }), '中文原因')
  assert.equal(pickReason({ reason: 'raw only' }), 'raw only')
  assert.equal(toolLabel('pwsh'), 'PowerShell 命令')
  assert.equal(toolLabel('custom_tool'), 'custom_tool')
})
