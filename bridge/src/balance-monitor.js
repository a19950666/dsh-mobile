const DEFAULT_ALERT = () => ({
  enabled: true,
  thresholdCny: 10,
  status: 'pending',
  balanceCny: null,
  low: false,
  eventId: 0,
  updatedAt: 0,
  lastCheckedAt: 0,
  lastAlertAt: 0,
})

/**
 * Desktop-side low-balance monitor. It polls the signed-in DeepSeek wallet
 * independently of the phone, persists the latest classification and emits a
 * monotonically increasing eventId only when a new low-balance alert (or a
 * long-interval reminder) should be delivered. Only public wallet figures are
 * stored; no account credentials or profile data are touched here.
 */
export class BalanceMonitor {
  #timer
  #firstTimer
  #checking
  #disposed = false

  /**
   * @param {{ store: any, readBalance: () => Promise<any>, onChange?: () => void, intervalMs?: number, reminderIntervalMs?: number, now?: () => number }} options
   */
  constructor({ store, readBalance, onChange = () => {}, intervalMs = 60_000, reminderIntervalMs = 6 * 60 * 60 * 1000, now = Date.now }) {
    this.store = store
    this.readBalance = readBalance
    this.onChange = onChange
    this.intervalMs = Math.max(15_000, Number.isFinite(intervalMs) ? Math.floor(intervalMs) : 60_000)
    this.reminderIntervalMs = Math.max(60_000, Number.isFinite(reminderIntervalMs) ? Math.floor(reminderIntervalMs) : 6 * 60 * 60 * 1000)
    this.now = now
    const saved = store?.state?.balanceAlert
    this.state = {
      ...DEFAULT_ALERT(),
      ...(saved && typeof saved === 'object' ? saved : {}),
    }
    this.state.enabled = this.state.enabled !== false
    this.state.thresholdCny = Number.isFinite(Number(this.state.thresholdCny))
      ? Math.min(100000, Math.max(0.01, Number(this.state.thresholdCny)))
      : 10
    this.state.eventId = Number.isSafeInteger(this.state.eventId) && this.state.eventId >= 0 ? this.state.eventId : 0
    this.state.low = this.state.low === true
    if (store && store.state) store.state.balanceAlert = this.state
  }

  /** Public, JSON-safe alert state for snapshots and the phone settings card. */
  getState() {
    return {
      enabled: this.state.enabled,
      thresholdCny: Number(this.state.thresholdCny.toFixed(2)),
      status: this.state.status,
      balanceCny: this.state.balanceCny,
      low: this.state.low,
      eventId: this.state.eventId,
      updatedAt: this.state.updatedAt,
      lastCheckedAt: this.state.lastCheckedAt,
      lastAlertAt: this.state.lastAlertAt,
    }
  }

  start() {
    if (this.#disposed || this.#timer !== undefined) return
    this.#firstTimer = setTimeout(() => { void this.check() }, Math.min(1500, this.intervalMs))
    this.#firstTimer.unref?.()
    this.#timer = setInterval(() => { void this.check() }, this.intervalMs)
    this.#timer.unref?.()
  }

  stop() {
    this.#disposed = true
    if (this.#timer !== undefined) clearInterval(this.#timer)
    if (this.#firstTimer !== undefined) clearTimeout(this.#firstTimer)
    this.#timer = undefined
    this.#firstTimer = undefined
  }

  async #persist() {
    if (this.store?.state) this.store.state.balanceAlert = this.state
    await this.store?.persist?.()
  }

  #evaluate(now, changed) {
    const previousLow = this.state.low
    let low = this.state.enabled && this.state.status === 'ready' && this.state.balanceCny !== null
      && Number(this.state.balanceCny) < this.state.thresholdCny
    if (!this.state.enabled) low = false
    if (low) {
      const due = !previousLow || now - this.state.lastAlertAt >= this.reminderIntervalMs || this.state.lastAlertAt <= 0
      if (due) {
        this.state.eventId += 1
        this.state.lastAlertAt = now
        changed = true
      }
      if (!previousLow) changed = true
      this.state.low = true
    } else {
      if (previousLow) {
        changed = true
        this.state.lastAlertAt = 0
      }
      this.state.low = false
    }
    if (changed) this.state.updatedAt = now
    return changed
  }

  /** Poll the wallet once and update state; safe to call manually in tests. */
  async check() {
    if (this.#disposed || this.#checking) return this.getState()
    this.#checking = true
    try {
      const result = await this.readBalance()
      const now = this.now()
      const before = JSON.stringify({ enabled: this.state.enabled, threshold: this.state.thresholdCny, status: this.state.status, balance: this.state.balanceCny, low: this.state.low, eventId: this.state.eventId })
      const status = typeof result?.status === 'string' ? result.status : 'failed'
      this.state.status = status
      this.state.lastCheckedAt = now
      if (status === 'ready' && Array.isArray(result?.wallets)) {
        let total = 0
        let found = false
        for (const wallet of result.wallets) {
          if (wallet?.currency !== 'CNY') continue
          const value = Number(wallet.balance)
          if (!Number.isFinite(value)) continue
          total += value
          found = true
        }
        this.state.balanceCny = found ? Number(total.toFixed(8)) : null
        this.#evaluate(now, false)
      } else if (status !== 'ready' && status !== 'pending') {
        // Keep the last known low state on a transient query failure. Only a
        // successful non-low read, explicit disable, or signed-out recovery
        // clears it, so a flaky network cannot suppress an active alert.
        if (status === 'signed_out' && this.state.low) {
          this.state.low = false
          this.state.lastAlertAt = 0
        }
      }
      const after = JSON.stringify({ enabled: this.state.enabled, threshold: this.state.thresholdCny, status: this.state.status, balance: this.state.balanceCny, low: this.state.low, eventId: this.state.eventId })
      const changed = before !== after
      if (changed) {
        this.state.updatedAt = now
        await this.#persist()
        this.onChange(this.getState())
      }
      return this.getState()
    } catch {
      const now = this.now()
      const changed = this.state.status !== 'failed'
      this.state.status = 'failed'
      this.state.lastCheckedAt = now
      if (changed) {
        await this.#persist()
        this.onChange(this.getState())
      }
      return this.getState()
    } finally {
      this.#checking = false
    }
  }

  /** Update phone-controlled settings; re-evaluate immediately using the last known wallet. */
  async updateSettings({ enabled, thresholdCny } = {}) {
    const now = this.now()
    let changed = false
    if (typeof enabled === 'boolean' && enabled !== this.state.enabled) {
      this.state.enabled = enabled
      changed = true
    }
    if (thresholdCny !== undefined) {
      const value = Number(thresholdCny)
      if (!Number.isFinite(value) || value < 0.01 || value > 100000) {
        const error = new Error('Threshold must be between 0.01 and 100000 CNY.')
        error.code = 'balance/alert-invalid-threshold'
        throw error
      }
      const rounded = Math.round(value * 100) / 100
      if (rounded !== this.state.thresholdCny) {
        this.state.thresholdCny = rounded
        changed = true
      }
    }
    if (changed) {
      this.#evaluate(now, true)
      await this.#persist()
      this.onChange(this.getState())
    }
    return this.getState()
  }
}
