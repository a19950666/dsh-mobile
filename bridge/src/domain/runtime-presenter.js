/** Pure session runtime badges: permission preset, selected model and reasoning effort. */

const PERMISSION_LABELS = {
  'danger-full-access': '完全权限',
  'workspace-write': '工作区可写',
  'read-only': '只读模式',
  auto: '自动模式',
}

const MODEL_LABELS = {
  'deepseek-flash': { name: 'DeepSeek-V4.1-Flash', badge: '1214' },
  'deepseek-v4-pro': { name: 'DeepSeek-V4-Pro' },
}

const EFFORT_LABELS = { off: 'Off', low: 'Low', medium: 'Medium', high: 'High', max: 'Max' }

export function permissionLabel(id) {
  return PERMISSION_LABELS[id] ?? id
}

function permissionFromEvents(events) {
  if (!Array.isArray(events)) return null
  for (let index = events.length - 1; index >= 0; index--) {
    const event = events[index]
    if (event?.type !== 'permission/preset') continue
    const id = event.data?.preset
    if (typeof id === 'string' && id.length > 0) {
      return { id, label: permissionLabel(id) }
    }
  }
  return null
}

function modelFromEvents(events) {
  if (!Array.isArray(events)) return null
  let provider = ''
  let id = ''
  let effort = ''
  for (let index = events.length - 1; index >= 0; index--) {
    const event = events[index]
    // A selection takes effect immediately for the next step; the last actual
    // request header still names the previous model and must not override it.
    if (event?.type === 'model/selection' && id.length === 0) {
      if (typeof event.data?.model === 'string' && event.data.model.length > 0) {
        id = event.data.model
        provider = typeof event.data.provider === 'string' ? event.data.provider : ''
        effort = typeof event.data.reasoningEffort === 'string' ? event.data.reasoningEffort : ''
        break
      }
    } else if (event?.type === 'request/header' && id.length === 0) {
      const config = event.data?.header?.config
      if (typeof config?.model === 'string' && config.model.length > 0) {
        id = config.model
        provider = typeof config.provider === 'string' ? config.provider : ''
        effort = typeof config.reasoningEffort === 'string' ? config.reasoningEffort : ''
      }
    } else if (event?.type === 'request/context' && id.length === 0) {
      if (typeof event.data?.model === 'string' && event.data.model.length > 0) {
        id = event.data.model
        provider = typeof event.data.provider === 'string' ? event.data.provider : ''
      }
    }
    if (id.length > 0 && effort.length > 0) break
  }
  if (id.length === 0) return null
  const known = MODEL_LABELS[id]
  const model = {
    id,
    provider,
    name: known?.name ?? id,
    effort: effort.length > 0 ? EFFORT_LABELS[effort] ?? effort : null,
    effortId: effort.length > 0 ? effort : null,
  }
  if (known?.badge !== undefined) model.badge = known.badge
  return model
}

/**
 * @param {readonly any[]} events durable/live session events
 * @param {{permission?: {id: string, label?: string} | null, craft?: any} | null} [live]
 */
export function runtimeFromEvents(events, live = {}) {
  let permission = permissionFromEvents(events)
  if (typeof live?.permission?.id === 'string' && live.permission.id.length > 0) {
    const id = live.permission.id
    const label = typeof live.permission.label === 'string' && live.permission.label.length > 0
      ? live.permission.label
      : permissionLabel(id)
    permission = { id, label }
  }
  const model = modelFromEvents(events)
  const craft = live?.craft && typeof live.craft === 'object' ? live.craft : null
  if (permission === null && model === null && craft === null) return null
  return { permission, model, craft }
}
