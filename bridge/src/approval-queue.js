import { randomUUID } from 'node:crypto'

/**
 * In-memory queue of permission requests waiting for a mobile decision.
 *
 * Each entry resolves its own Promise. A grant is only ever `allowed-once`;
 * nothing in this class persists a standing permission.
 */
export class ApprovalQueue {
  /** @type {Map<string, any>} */
  #pending = new Map()

  /**
   * @param {object} options
   * @param {number} options.fallbackTimeoutMs
   * @param {(event: { type: 'added' | 'removed', id: string }) => void} [options.onChange]
   * @param {() => number} [options.now]
   * @param {() => string} [options.idFactory]
   */
  constructor({ fallbackTimeoutMs, onChange, now = Date.now, idFactory = randomUUID }) {
    this.fallbackTimeoutMs = fallbackTimeoutMs
    this.onChange = onChange
    this.now = now
    this.idFactory = idFactory
  }

  get size() {
    return this.#pending.size
  }

  /**
   * @param {Record<string, any>} view
   * @param {() => Promise<any>} next
   */
  add(view, next) {
    const id = this.idFactory()
    const createdAt = this.now()
    const fallbackAt = this.fallbackTimeoutMs > 0 ? createdAt + this.fallbackTimeoutMs : null
    const promise = new Promise((resolve, reject) => {
      const signal = view.signal
      const entry = {
        id,
        view: { ...view, id, createdAt, fallbackAt, signal: undefined },
        settled: false,
        resolve,
        reject,
        next,
      }
      const cleanup = () => {
        if (entry.timer !== undefined) clearTimeout(entry.timer)
        if (signal !== undefined) signal.removeEventListener('abort', onAbort)
      }
      const settle = (kind, value) => {
        if (entry.settled) return false
        entry.settled = true
        cleanup()
        this.#pending.delete(id)
        this.onChange?.({ type: 'removed', id })
        if (kind === 'delegate') {
          Promise.resolve().then(next).then(resolve, reject)
        } else {
          resolve(value)
        }
        return true
      }
      const onAbort = () => { settle('outcome', 'cancelled') }
      entry.settle = settle
      this.#pending.set(id, entry)
      if (this.fallbackTimeoutMs > 0) {
        entry.timer = setTimeout(() => {
          settle('delegate', undefined)
        }, this.fallbackTimeoutMs)
        entry.timer.unref?.()
      }
      if (signal?.aborted) {
        queueMicrotask(() => onAbort())
      } else if (signal !== undefined) {
        signal.addEventListener('abort', onAbort, { once: true })
      }
    })
    this.onChange?.({ type: 'added', id })
    return { id, promise }
  }

  /**
   * Apply a mobile decision. Only the first live decision wins.
   * @param {string} id
   * @param {'allow' | 'reject'} decision
   */
  decide(id, decision) {
    const entry = this.#pending.get(id)
    if (entry === undefined) return { ok: false, code: 'approval_not_pending' }
    const outcome = decision === 'allow' ? 'allowed-once' : 'rejected'
    entry.settle('outcome', outcome)
    return { ok: true, outcome }
  }

  /** Pending views, oldest first. The cancellation signal is never serialized. */
  list() {
    return [...this.#pending.values()]
      .map(entry => entry.view)
      .sort((a, b) => a.createdAt - b.createdAt)
  }

  /**
   * Delegate every unanswered request to the desktop waterfall when the bridge
   * stops. This avoids stranding a waiting tool call after a plugin reload.
   */
  disposeAll() {
    for (const entry of [...this.#pending.values()]) entry.settle('delegate', undefined)
  }
}
