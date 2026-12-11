// Small timing primitives: a concurrency limiter, a per-key throttle, and the
// per-key message coalescer used by the WebSocket hub. Timers are injectable so
// tests can drive them.

export interface Timers {
  now(): number
  setTimeout(fn: () => void, ms: number): unknown
  clearTimeout(handle: unknown): void
}

export const realTimers: Timers = {
  now: () => Date.now(),
  setTimeout: (fn, ms) => {
    const handle = setTimeout(fn, ms)
    handle.unref?.()
    return handle
  },
  clearTimeout: (handle) => clearTimeout(handle as ReturnType<typeof setTimeout>),
}

/** Runs at most `max` tasks at once; the rest wait in FIFO order. */
export class Limiter {
  private active = 0
  private readonly queue: Array<() => void> = []
  private readonly max: number
  constructor(max: number) {
    this.max = max
  }

  async run<T>(task: () => Promise<T>): Promise<T> {
    if (this.active >= this.max) await new Promise<void>((resolve) => this.queue.push(resolve))
    this.active += 1
    try {
      return await task()
    } finally {
      this.active -= 1
      this.queue.shift()?.()
    }
  }
}

/**
 * Per-key trailing throttle: `request(key, interval, fn)` runs `fn` now when the key has
 * not run within `interval`, otherwise once at the end of the interval. Requests that
 * arrive while a run is pending or in flight collapse into one follow-up run.
 */
export class KeyedThrottle {
  private readonly lastRun = new Map<string, number>()
  private readonly scheduled = new Map<string, unknown>()
  private readonly running = new Set<string>()
  private readonly again = new Set<string>()
  private disposed = false
  private readonly timers: Timers
  private readonly onError: (key: string, error: unknown) => void

  constructor(timers: Timers = realTimers, onError: (key: string, error: unknown) => void = () => {}) {
    this.timers = timers
    this.onError = onError
  }

  request(key: string, intervalMs: number, fn: () => Promise<void> | void): void {
    if (this.disposed) return
    if (this.running.has(key)) {
      this.again.add(key)
      return
    }
    if (this.scheduled.has(key)) return
    const last = this.lastRun.get(key)
    const wait = last === undefined ? 0 : Math.max(0, last + intervalMs - this.timers.now())
    const fire = () => {
      this.scheduled.delete(key)
      void this.execute(key, intervalMs, fn)
    }
    if (wait === 0) {
      this.scheduled.set(key, null)
      queueMicrotask(fire)
    } else {
      this.scheduled.set(key, this.timers.setTimeout(fire, wait))
    }
  }

  private async execute(key: string, intervalMs: number, fn: () => Promise<void> | void): Promise<void> {
    if (this.disposed) return
    this.running.add(key)
    this.lastRun.set(key, this.timers.now())
    try {
      await fn()
    } catch (error) {
      this.onError(key, error)
    } finally {
      this.running.delete(key)
      if (this.again.delete(key)) this.request(key, intervalMs, fn)
    }
  }

  forget(key: string): void {
    const handle = this.scheduled.get(key)
    if (handle !== undefined && handle !== null) this.timers.clearTimeout(handle)
    this.scheduled.delete(key)
    this.again.delete(key)
    this.lastRun.delete(key)
  }

  dispose(): void {
    this.disposed = true
    for (const handle of this.scheduled.values()) if (handle !== null) this.timers.clearTimeout(handle)
    this.scheduled.clear()
    this.again.clear()
  }
}

/**
 * Coalesces outgoing messages per key: the first message for a key goes out at once,
 * later ones within `intervalMs` replace each other and only the newest is sent when
 * the interval ends. Messages without a key are sent immediately, in order.
 * With intervalMs = 100 a key never emits more than 10 messages per second.
 */
export class Coalescer<M> {
  private readonly lastSent = new Map<string, number>()
  private readonly pending = new Map<string, M>()
  private readonly timers_ = new Map<string, unknown>()
  private readonly send: (message: M) => void
  private readonly intervalMs: number
  private readonly timers: Timers

  constructor(send: (message: M) => void, intervalMs: number, timers: Timers = realTimers) {
    this.send = send
    this.intervalMs = intervalMs
    this.timers = timers
  }

  push(key: string | null, message: M): void {
    if (key === null) {
      this.send(message)
      return
    }
    if (this.timers_.has(key)) {
      this.pending.set(key, message)
      return
    }
    const last = this.lastSent.get(key)
    const now = this.timers.now()
    if (last === undefined || now - last >= this.intervalMs) {
      this.lastSent.set(key, now)
      this.send(message)
      return
    }
    this.pending.set(key, message)
    this.timers_.set(
      key,
      this.timers.setTimeout(() => this.flushKey(key), last + this.intervalMs - now),
    )
  }

  private flushKey(key: string): void {
    this.timers_.delete(key)
    const message = this.pending.get(key)
    if (message === undefined) return
    this.pending.delete(key)
    this.lastSent.set(key, this.timers.now())
    this.send(message)
  }

  /** Sends everything pending now (used before close). */
  flush(): void {
    for (const key of [...this.timers_.keys()]) {
      this.timers.clearTimeout(this.timers_.get(key))
      this.flushKey(key)
    }
  }

  dispose(): void {
    for (const handle of this.timers_.values()) this.timers.clearTimeout(handle)
    this.timers_.clear()
    this.pending.clear()
  }

  get pendingCount(): number {
    return this.pending.size
  }
}

/** Resolves after `ms`, or immediately when `signal` aborts. */
export function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    if (signal?.aborted) return resolve()
    const timer = setTimeout(done, ms)
    function done() {
      clearTimeout(timer)
      signal?.removeEventListener('abort', done)
      resolve()
    }
    signal?.addEventListener('abort', done, { once: true })
  })
}

/** Rejects with a timeout error when `promise` takes longer than `ms`. */
export async function withTimeout<T>(promise: Promise<T>, ms: number, what: string): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    return await Promise.race([
      promise,
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error(`${what} timed out after ${ms} ms`)), ms)
      }),
    ])
  } finally {
    if (timer !== undefined) clearTimeout(timer)
  }
}
