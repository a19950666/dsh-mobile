/**
 * DSH mobile companion bridge (Host-only plugin).
 *
 * Registers a phone-first `approval/request` waterfall listener, mirrors the
 * current workspace todo lists, and serves a private bearer-authenticated API
 * on a separate localhost listener for a user-owned HTTPS reverse proxy.
 */
import { BRIDGE_VERSION, PROTOCOL_VERSION } from './src/protocol.js'
import { defaultDataDir, JsonStateStore } from './src/store.js'
import { MobileBridge } from './src/bridge.js'
import { createDshTaskSource } from './src/dsh-tasks.js'
import { createBridgeHttpServer, normalizeBasePath } from './src/http-server.js'
import { BalanceMonitor } from './src/balance-monitor.js'

export const name = 'dsh-mobile-bridge'
export const inject = [
  'approval',
  'sessionProjections',
  'sessions',
  'agents',
  'workspaceRegistry',
  'sessionController',
  'workspaceFiles',
]

/**
 * @param {any} ctx
 * @param {Record<string, unknown>} [rawConfig]
 */
export async function apply(ctx, rawConfig = {}) {
  const config = resolveConfig(rawConfig)
  const store = new JsonStateStore({ dataDir: config.dataDir })
  await store.init()

  const taskSource = createDshTaskSource(ctx, {
    maxSessions: config.maxSessions,
    maxHistoryTurns: config.maxHistoryTurns,
  })
  const bridge = new MobileBridge({
    store,
    taskSource,
    fallbackTimeoutMs: config.approvalFallbackMs,
    onError: error => ctx.logger?.error?.('[dsh-mobile-bridge] snapshot refresh failed: ' + (error?.stack || error)),
  })
  const balanceMonitor = new BalanceMonitor({
    store,
    readBalance: () => taskSource.readAccountBalance(),
    onChange: () => bridge.requestRefresh(0),
    intervalMs: config.balanceCheckIntervalMs,
    reminderIntervalMs: config.balanceReminderIntervalMs,
  })
  bridge.balanceMonitor = balanceMonitor
  const http = createBridgeHttpServer({ bridge, store, config, logger: ctx.logger })
  const startedAt = new Date().toISOString()

  let bound
  try {
    bound = await http.listen()
  } catch (error) {
    bridge.dispose()
    throw new Error(
      `dsh-mobile-bridge could not listen on ${config.listenHost}:${config.listenPort}. `
      + 'Change listenPort in the plugin config if another process uses it. '
      + String(error?.message || error),
      { cause: error },
    )
  }

  await store.writeRuntime({
    version: 1,
    bridgeVersion: BRIDGE_VERSION,
    protocol: PROTOCOL_VERSION,
    pid: process.pid,
    startedAt,
    listenHost: bound.host,
    listenPort: bound.port,
    basePath: config.basePath,
    publicBaseUrl: config.publicBaseUrl,
    adminTokenFile: store.adminTokenFile,
  })

  // Phone-first: prepend places the bridge before DSH's forwarded desktop
  // browser UI in the waterfall. A timeout delegates with next().
  const offApproval = ctx.on(
    'approval/request',
    (request, next) => bridge.handleApproval(request, next),
    { prepend: true },
  )

  const refreshForEvent = () => { bridge.requestRefresh(140) }
  for (const eventName of ['api-session/added', 'api-session/removed', 'api-session/status', 'api-session/activity']) {
    ctx.on(eventName, refreshForEvent)
  }
  ctx.on('session/event', (_session, event) => {
    if (
      event?.type === 'todo/write'
      || event?.type === 'turn/start'
      || event?.type === 'turn/end'
      || event?.type === 'session/title'
    ) {
      refreshForEvent()
    }
  })

  ctx.effect(() => {
    const timer = setInterval(() => { bridge.requestRefresh(0) }, config.pollIntervalMs)
    timer.unref?.()
    balanceMonitor.start()
    bridge.requestRefresh(0)
    return async () => {
      clearInterval(timer)
      balanceMonitor.stop()
      bridge.dispose()
      await http.close()
      await store.removeRuntime(startedAt)
      offApproval()
    }
  }, 'dsh-mobile-bridge: lifecycle')

  const localUrl = `http://${config.listenHost === '0.0.0.0' ? '127.0.0.1' : config.listenHost}:${bound.port}${config.basePath}`
  ctx.logger?.info?.(
    `[dsh-mobile-bridge] listening on ${localUrl}; `
    + (config.publicBaseUrl ? `public URL ${config.publicBaseUrl}; ` : '')
    + 'run bin/dsh-mobile-admin.ps1 new-code to pair a phone.',
  )
}

/** @param {Record<string, unknown>} raw */
function resolveConfig(raw) {
  const listenHost = typeof raw.listenHost === 'string' && raw.listenHost.trim() !== ''
    ? raw.listenHost.trim()
    : '127.0.0.1'
  const rawPort = Number(raw.listenPort ?? 39421)
  const listenPort = Number.isInteger(rawPort) && rawPort >= 0 && rawPort <= 65535 ? rawPort : 39421
  const rawFallback = Number(raw.approvalFallbackMs ?? 45000)
  const approvalFallbackMs = Number.isFinite(rawFallback) ? Math.min(600000, Math.max(5000, Math.floor(rawFallback))) : 45000
  const rawPoll = Number(raw.pollIntervalMs ?? 15000)
  const pollIntervalMs = Number.isFinite(rawPoll) ? Math.min(300000, Math.max(3000, Math.floor(rawPoll))) : 15000
  const rawSessions = Number(raw.maxSessions ?? 24)
  const maxSessions = Number.isFinite(rawSessions) ? Math.min(100, Math.max(1, Math.floor(rawSessions))) : 24
  const rawHistory = Number(raw.maxHistoryTurns ?? 8)
  const maxHistoryTurns = Number.isFinite(rawHistory) ? Math.min(30, Math.max(1, Math.floor(rawHistory))) : 8
  const rawBalanceCheck = Number(raw.balanceCheckIntervalMs ?? 60000)
  const balanceCheckIntervalMs = Number.isFinite(rawBalanceCheck) ? Math.min(3600000, Math.max(15000, Math.floor(rawBalanceCheck))) : 60000
  const rawBalanceReminder = Number(raw.balanceReminderIntervalMs ?? 21600000)
  const balanceReminderIntervalMs = Number.isFinite(rawBalanceReminder) ? Math.min(86400000, Math.max(60000, Math.floor(rawBalanceReminder))) : 21600000
  const publicBaseUrl = typeof raw.publicBaseUrl === 'string' ? raw.publicBaseUrl.trim().replace(/\/+$/, '') : ''
  return {
    listenHost,
    listenPort,
    basePath: normalizeBasePath(raw.basePath),
    publicBaseUrl,
    approvalFallbackMs,
    pollIntervalMs,
    maxSessions,
    maxHistoryTurns,
    balanceCheckIntervalMs,
    balanceReminderIntervalMs,
    dataDir: typeof raw.dataDir === 'string' && raw.dataDir.trim() !== '' ? raw.dataDir.trim() : defaultDataDir(),
    allowInsecureLan: raw.allowInsecureLan === true,
    trustProxyHeaders: raw.trustProxyHeaders === true,
    testApprovalEnabled: raw.testApprovalEnabled !== false,
    pairRateLimit: Number.isFinite(Number(raw.pairRateLimit)) ? Number(raw.pairRateLimit) : undefined,
  }
}
