/**
 * Pure presentation domain: DSH durable events/projections → phone view models.
 * No host services, filesystem, network, UI or mutable state are referenced here.
 */
import { truncateText } from '../text.js'

const CONVERSATION_TEXT_LIMIT = 20_000

/**
 * Human-visible text only: real user prompts and non-empty assistant text.
 * System context, policy notices, reasoning blocks and tool traffic are omitted.
 * @param {readonly any[]} events
 */
export function conversationMessagesFromEvents(events) {
  /** @type {any[]} */
  const messages = []
  if (!Array.isArray(events)) return messages
  for (const event of events) {
    if (!event || typeof event.type !== 'string') continue
    let role
    let content
    if (event.type === 'user/message') {
      if (event.data?.source?.kind !== 'user') continue
      role = 'user'
      content = event.data?.content
    } else if (event.type === 'assistant/message') {
      role = 'assistant'
      content = event.data?.message?.content
    } else {
      continue
    }
    const raw = textFromContent(content).trim()
    const images = []
    if (Array.isArray(content)) {
      for (const block of content) {
        if (block?.type !== 'image' || !block.attachment || typeof block.attachment.attachmentId !== 'string') continue
        images.push({
          attachmentId: block.attachment.attachmentId,
          mediaType: typeof block.attachment.mediaType === 'string' ? block.attachment.mediaType : 'image/jpeg',
          width: Number.isSafeInteger(block.attachment.width) ? block.attachment.width : 0,
          height: Number.isSafeInteger(block.attachment.height) ? block.attachment.height : 0,
          name: typeof block.attachment.name === 'string' ? block.attachment.name : '',
        })
      }
    }
    if (raw === '' && images.length === 0) continue
    const truncated = raw.length > CONVERSATION_TEXT_LIMIT
    const message = {
      id: `${role}:${String(event.seq)}`,
      seq: Number(event.seq),
      time: Number(event.time) || 0,
      role,
      text: truncated ? truncateText(raw, CONVERSATION_TEXT_LIMIT) : raw,
      truncated,
    }
    if (images.length > 0) message.images = images
    if (role === 'user' && typeof event.data?.source?.rpcId === 'string' && event.data.source.rpcId.length > 0) {
      message.requestId = event.data.source.rpcId
    }
    messages.push(message)
  }
  return messages
}

/**
 * Current activity for the running turn. This is intentionally limited to
 * tool names/statuses and their short user-facing description; reasoning
 * text, commands, tool arguments and tool results never enter this object.
 * @param {readonly any[]} events
 * @param {boolean} running
 * @param {number} [now]
 */
export function conversationProgressFromEvents(events, running, now = Date.now()) {
  if (!Array.isArray(events) || !running) return null
  let turnStart = 0
  let startIndex = 0
  for (let index = 0; index < events.length; index++) {
    if (events[index]?.type === 'turn/start') {
      startIndex = index
      turnStart = Number(events[index].time) || 0
    }
  }
  const tools = []
  const byId = new Map()
  for (const event of events.slice(startIndex)) {
    if (!event || typeof event.type !== 'string') continue
    if (event.type === 'tool/call') {
      const id = String(event.data?.callId ?? '')
      if (id.length === 0) continue
      const name = String(event.data?.name ?? 'tool').slice(0, 80)
      let args = {}
      if (typeof event.data?.arguments === 'string' && event.data.arguments.length <= 24_000) {
        try {
          const parsed = JSON.parse(event.data.arguments)
          if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) args = parsed
        } catch {
          args = {}
        }
      } else if (event.data?.arguments && typeof event.data.arguments === 'object') {
        args = event.data.arguments
      }
      let detail = ''
      for (const key of ['description', 'query', 'title', 'url', 'file_path', 'path']) {
        if (typeof args[key] === 'string' && args[key].trim().length > 0) {
          detail = args[key].trim()
          break
        }
      }
      if (detail.length > 120) detail = truncateText(detail, 120)
      const tool = { id, name, detail, status: 'preparing', time: Number(event.time) || 0 }
      tools.push(tool)
      byId.set(id, tool)
    } else if (event.type === 'job/registered') {
      for (let index = tools.length - 1; index >= 0; index--) {
        if (tools[index].status === 'preparing') {
          tools[index].status = 'running'
          tools[index].time = Number(event.time) || tools[index].time
          break
        }
      }
    } else if (event.type === 'tool/result') {
      const id = String(event.data?.toolCallId ?? event.data?.message?.toolCallId ?? '')
      const tool = byId.get(id)
      if (tool !== undefined) {
        tool.status = event.data?.message?.isError === true ? 'failed' : 'done'
        tool.time = Number(event.time) || tool.time
      }
    }
  }
  let selected = null
  for (let index = tools.length - 1; index >= 0; index--) {
    if (tools[index].status === 'preparing' || tools[index].status === 'running') {
      selected = tools[index]
      break
    }
  }
  if (selected === null && tools.length > 0) selected = tools[tools.length - 1]
  let activity = null
  if (selected !== null) {
    const name = selected.name.toLowerCase()
    const isCommand = ['pwsh', 'powershell', 'shell', 'bash', 'command', 'exec'].includes(name)
    const verbs = {
      read: ['▤', '读取文件'], write: ['▤', '写入文件'], edit: ['▤', '编辑文件'], multiedit: ['▤', '编辑文件'],
      web_search: ['⌕', '联网搜索'], web_fetch: ['⌕', '读取网页'], present: ['◇', '交付成果'],
      todo_write: ['☑', '更新任务清单'], subagent: ['◇', '委派子任务'], job_output: ['>_', '读取命令输出'],
    }
    const base = isCommand ? ['>_', '命令'] : (verbs[name] ?? ['⚙', selected.name])
    let text = ''
    if (selected.status === 'preparing') text = isCommand ? '准备运行命令' : ('准备' + base[1])
    else if (selected.status === 'running') text = isCommand ? '正在运行命令' : ('正在' + base[1])
    else if (selected.status === 'failed') text = isCommand ? '命令执行失败' : (base[1] + '未成功')
    else text = isCommand ? '已完成命令' : ('已完成' + base[1])
    activity = {
      icon: base[0],
      label: text,
      detail: selected.detail,
      status: selected.status,
      time: selected.time,
    }
  }
  return {
    elapsedMs: turnStart > 0 ? Math.max(0, now - turnStart) : 0,
    activity,
  }
}

/** Rounded cache-hit reading matching DSH's own status pill; extra decimals only prevent a partial hit showing 100. */
function formatCacheHitPercent(cacheReadTokens, promptTokens) {
  if (!Number.isFinite(promptTokens) || promptTokens <= 0) return null
  if (!Number.isFinite(cacheReadTokens) || cacheReadTokens <= 0) return '0'
  if (cacheReadTokens >= promptTokens) return '100'
  const missed = promptTokens - cacheReadTokens
  const whole = Math.floor(cacheReadTokens * 100 / promptTokens)
  // Integer rounding stays below 100 unless the ratio reaches 99.5%.
  if (whole < 99) return String(Math.round(cacheReadTokens * 100 / promptTokens))
  const tenths = Math.floor(cacheReadTokens * 1000 / promptTokens)
  if (tenths < 1000 && Math.round(cacheReadTokens * 100 / promptTokens) < 100) return String(whole)
  if (tenths < 1000) {
    const value = Math.floor(cacheReadTokens * 1000 / promptTokens) / 10
    return value.toFixed(1)
  }
  // Near-perfect hit: expose enough 9s to distinguish it from a full hit.
  let places = 1
  let scaledGap = missed * 200
  while (scaledGap <= promptTokens / 10) {
    scaledGap *= 10
    places += 1
  }
  let loss = 5
  for (let candidate = 1; candidate < 5; candidate += 1) {
    const factor = candidate * 2 + 1
    if (scaledGap <= factor * promptTokens / 10) {
      loss = candidate
      break
    }
  }
  return '99.' + '9'.repeat(places - 1) + String(10 - loss)
}

/**
 * Whole-session composer statistics derived from DSH's own durable projections.
 * Only aggregate numbers/format strings cross the bridge; no prompts or usage
 * payloads are duplicated.
 * @param {any} values projection values from getProjections/projections
 */
export function sessionMetricsFromProjections(values) {
  if (!values || typeof values !== 'object') return null
  const stats = values.sessionStats
  const usage = values.tokenUsage
  const pressure = values.contextPressure
  const metrics = {}
  if (stats && typeof stats.turns === 'number' && typeof stats.steps === 'number') {
    metrics.turns = Math.max(0, Math.floor(stats.turns))
    metrics.steps = Math.max(0, Math.floor(stats.steps))
    if (Number.isFinite(stats.decodeMs) && stats.decodeMs > 0 && Number.isFinite(stats.decodeTokens) && stats.decodeTokens >= 0) {
      metrics.tps = stats.decodeTokens / (stats.decodeMs / 1000)
    }
  }
  if (usage && ['uncachedInputTokens', 'outputTokens', 'cacheReadTokens', 'cacheWriteTokens'].every(key => Number.isFinite(usage[key]))) {
    const prompt = usage.uncachedInputTokens + usage.cacheReadTokens + usage.cacheWriteTokens
    metrics.totalTokens = prompt + usage.outputTokens
    const cache = formatCacheHitPercent(usage.cacheReadTokens, prompt)
    if (cache !== null) metrics.cacheHitText = cache
  }
  if (pressure && Number.isFinite(pressure.contextWindow) && pressure.contextWindow > 0) {
    const used = pressure.projectedTokens ?? pressure.pressureTokens
    if (Number.isFinite(used) && used >= 0) {
      metrics.contextUsedTokens = used
      metrics.contextWindow = pressure.contextWindow
      metrics.contextPercent = Math.min(100, Math.round(used / pressure.contextWindow * 100))
    }
  }
  return Object.keys(metrics).length > 0 ? metrics : null
}

/** @param {unknown} content */
function textFromContent(content) {
  if (!Array.isArray(content)) return ''
  return content
    .map(block => block && block.type === 'text' && typeof block.text === 'string' ? block.text : '')
    .filter(Boolean)
    .join('\n')
}
