#!/usr/bin/env node
/**
 * Architecture fitness check for the DSH Companion project.
 * Dependency direction is enforced statically; no app or DSH process is needed.
 */
import fs from 'node:fs'
import path from 'node:path'
import process from 'node:process'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const bridge = path.join(root, 'bridge', 'src')
const ets = path.join(root, 'harmony', 'entry', 'src', 'main', 'ets')
const violations = []

function sources(dir, extensions) {
  const out = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) out.push(...sources(full, extensions))
    else if (extensions.includes(path.extname(entry.name))) out.push(full)
  }
  return out
}

function importsOf(file) {
  const text = fs.readFileSync(file, 'utf8')
  const result = []
  const re = /(?:import|export)\s+(?:type\s+)?(?:[^'"]*?\s+from\s+)?['"]([^'"]+)['"]/gs
  for (const match of text.matchAll(re)) result.push(match[1])
  return result
}

function rel(file) {
  return path.relative(root, file).replaceAll('\\', '/')
}

function layerOf(file) {
  const p = rel(file)
  if (p.startsWith('bridge/src/domain/')) return 'bridge:domain'
  if (p === 'bridge/src/text.js') return 'bridge:shared-text'
  if (p === 'bridge/src/protocol.js') return 'bridge:protocol'
  if (p.startsWith('bridge/src/')) return 'bridge:infrastructure'
  if (p.startsWith('harmony/') && p.includes('/utils/')) return 'mobile:utils'
  if (p.startsWith('harmony/') && p.includes('/domain/')) return 'mobile:domain'
  if (p.includes('/model/')) return 'mobile:model'
  if (p.includes('/services/')) return 'mobile:services'
  if (p.includes('/pages/')) return 'mobile:pages'
  if (p.includes('/entryability/')) return 'mobile:platform'
  return 'other'
}

function checkImport(file, spec) {
  const from = layerOf(file)
  const p = rel(file)
  if (from === 'bridge:domain') {
    if (spec.startsWith('node:')) violations.push(`${p}: domain must stay runtime-agnostic (${spec})`)
    if (!spec.startsWith('./') && !spec.startsWith('../text.js')) violations.push(`${p}: domain may only depend on sibling domain or shared text (${spec})`)
  }
  if (from === 'mobile:utils' && spec.startsWith('.')) violations.push(`${p}: pure format utilities must not import app modules (${spec})`)
  if (from === 'mobile:utils' && spec.startsWith('@kit')) violations.push(`${p}: pure format utilities must not import ArkUI/platform kits (${spec})`)
  if (from === 'mobile:domain') {
    if (spec.startsWith('@kit')) violations.push(`${p}: domain must not import platform kits (${spec})`)
    if (spec.includes('/services/') || spec.includes('/pages/') || spec.includes('/entryability/')) violations.push(`${p}: domain must not depend on services/UI (${spec})`)
  }
  if (from === 'mobile:services' && (spec.includes('/pages/') || spec.includes('/entryability/') || spec.includes('/domain/'))) {
    violations.push(`${p}: services may depend on model/utils/platform kits, not UI or domain (${spec})`)
  }
  if (from === 'mobile:model' && (spec.startsWith('@kit') || spec.includes('/services/') || spec.includes('/pages/') || spec.includes('/domain/'))) {
    violations.push(`${p}: model is the shared contract layer and must stay dependency-light (${spec})`)
  }
}

const files = [
  ...sources(bridge, ['.js']),
  ...sources(ets, ['.ets']),
]
const graph = new Map()
for (const file of files) {
  graph.set(file, [])
  for (const spec of importsOf(file)) {
    checkImport(file, spec)
    if (!spec.startsWith('.')) continue
    const base = path.resolve(path.dirname(file), spec)
    const candidates = [base, `${base}.js`, `${base}.ets`, path.join(base, 'index.js'), path.join(base, 'index.ets')]
    const target = candidates.find(candidate => fs.existsSync(candidate) && fs.statSync(candidate).isFile())
    if (!target) {
      if (spec.startsWith('.')) violations.push(`${rel(file)}: unresolved local dependency ${spec}`)
      continue
    }
    graph.get(file).push(target)
  }
}

// Detect cycles with a three-color DFS.
const visiting = new Set()
const visited = new Set()
const stack = []
function visit(file) {
  if (visited.has(file)) return
  if (visiting.has(file)) {
    const start = stack.indexOf(file)
    violations.push(`dependency cycle: ${[...stack.slice(start), file].map(rel).join(' → ')}`)
    return
  }
  visiting.add(file)
  stack.push(file)
  for (const next of graph.get(file) ?? []) visit(next)
  stack.pop()
  visiting.delete(file)
  visited.add(file)
}
for (const file of files) visit(file)

if (process.argv.includes('--json')) {
  console.log(JSON.stringify({ files: files.length, edges: [...graph.values()].reduce((n, list) => n + list.length, 0), violations }, null, 2))
} else {
  console.log(`Architecture check: ${files.length} source modules, ${[...graph.values()].reduce((n, list) => n + list.length, 0)} local dependencies`)
  const layerCounts = new Map()
  for (const file of files) layerCounts.set(layerOf(file), (layerCounts.get(layerOf(file)) ?? 0) + 1)
  for (const [layer, count] of layerCounts) console.log(`  ${layer}: ${count} module(s)`)
  if (violations.length === 0) console.log('PASS — dependency direction, layer boundaries and acyclicity are clean.')
  else {
    console.log(`FAIL — ${violations.length} violation(s):`)
    for (const violation of violations) console.log(`  - ${violation}`)
  }
}
process.exitCode = violations.length === 0 ? 0 : 1
