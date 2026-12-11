// Detail-read budget (SPEC §10.5): the plugin protects the bb server. Every per-thread read the model makes goes
// through one `ReadBudget`: ≤ 8 reads started per second, ≤ 2 in flight, each read times out after 2 s and fails
// silent (the caller keeps its old value). Queued reads are de-duplicated by key and ordered by priority; when the
// queue is full the least important read is dropped. Counters feed `bb domovoy status --json` (P0-24).
// Owned by WP-1.
import { realTimers, type Timers } from '../shared/schedule.ts'

/** 0 = must happen (requests, transient checks) … 3 = nice to have (context %, model, background names). */
export type ReadPriority = 0 | 1 | 2 | 3

export const READ_RATE_PER_SEC = 8
export const READ_CONCURRENCY = 2
export const READ_TIMEOUT_MS = 2_000
export const READ_QUEUE_MAX = 64

export interface BudgetOptions {
  timers?: Timers
  ratePerSec?: number
  concurrency?: number
  timeoutMs?: number
  maxQueue?: number
  onError?(key: string, error: unknown): void
}

export interface BudgetCounters {
  /** reads started since creation */
  reads: number
  /** reads started within the last second */
  readsLastSecond: number
  /** average reads per second over the last 10 s */
  readsPerSec: number
  queued: number
  inFlight: number
  dropped: number
  timeouts: number
  failures: number
}

interface Job {
  key: string
  priority: ReadPriority
  seq: number
  run: (signal: AbortSignal) => Promise<unknown>
  resolve: (value: unknown) => void
}

export class ReadBudget {
  private readonly timers: Timers
  private readonly rate: number
  private readonly concurrency: number
  private readonly timeoutMs: number
  private readonly maxQueue: number
  private readonly onError: (key: string, error: unknown) => void
  private readonly queue: Job[] = []
  private readonly byKey = new Map<string, { job: Job; promise: Promise<unknown> }>()
  private readonly starts: number[] = []
  private inFlight = 0
  private seq = 0
  private pumpTimer: unknown = null
  private disposed = false
  private readonly stats = { reads: 0, dropped: 0, timeouts: 0, failures: 0 }

  constructor(options: BudgetOptions = {}) {
    this.timers = options.timers ?? realTimers
    this.rate = options.ratePerSec ?? READ_RATE_PER_SEC
    this.concurrency = options.concurrency ?? READ_CONCURRENCY
    this.timeoutMs = options.timeoutMs ?? READ_TIMEOUT_MS
    this.maxQueue = options.maxQueue ?? READ_QUEUE_MAX
    this.onError = options.onError ?? (() => undefined)
  }

  /**
   * Queues a read. Resolves with its value, or `undefined` when it was dropped, timed out or failed (fail silent).
   * A key that is already queued joins that read (its priority rises to the higher of the two).
   */
  run<T>(key: string, priority: ReadPriority, read: (signal: AbortSignal) => Promise<T>): Promise<T | undefined> {
    if (this.disposed) return Promise.resolve(undefined)
    const existing = this.byKey.get(key)
    if (existing !== undefined) {
      if (priority < existing.job.priority) existing.job.priority = priority
      return existing.promise as Promise<T | undefined>
    }
    let resolve!: (value: unknown) => void
    const promise = new Promise<unknown>((r) => {
      resolve = r
    })
    const job: Job = { key, priority, seq: (this.seq += 1), run: read, resolve }
    this.byKey.set(key, { job, promise })
    this.queue.push(job)
    this.queue.sort((a, b) => a.priority - b.priority || a.seq - b.seq)
    while (this.queue.length > this.maxQueue) {
      const dropped = this.queue.pop()
      if (dropped === undefined) break
      this.byKey.delete(dropped.key)
      this.stats.dropped += 1
      dropped.resolve(undefined)
    }
    this.pump()
    return promise as Promise<T | undefined>
  }

  /** Whether a read with this key is waiting (not yet started). */
  isQueued(key: string): boolean {
    return this.byKey.has(key)
  }

  counters(): BudgetCounters {
    const now = this.timers.now()
    this.prune(now - 10_000)
    const lastSecond = this.starts.filter((t) => t > now - 1_000).length
    return {
      reads: this.stats.reads,
      readsLastSecond: lastSecond,
      readsPerSec: this.starts.length / 10,
      queued: this.queue.length,
      inFlight: this.inFlight,
      dropped: this.stats.dropped,
      timeouts: this.stats.timeouts,
      failures: this.stats.failures,
    }
  }

  dispose(): void {
    this.disposed = true
    if (this.pumpTimer !== null) this.timers.clearTimeout(this.pumpTimer)
    this.pumpTimer = null
    for (const job of this.queue.splice(0)) job.resolve(undefined)
    this.byKey.clear()
  }

  private prune(before: number): void {
    while (this.starts.length > 0 && (this.starts[0] ?? 0) <= before) this.starts.shift()
  }

  private pump(): void {
    if (this.disposed) return
    while (this.queue.length > 0 && this.inFlight < this.concurrency) {
      const now = this.timers.now()
      this.prune(now - 10_000)
      const inWindow = this.starts.filter((t) => t > now - 1_000)
      if (inWindow.length >= this.rate) {
        const wait = (inWindow[0] ?? now) + 1_000 - now
        if (this.pumpTimer === null) {
          this.pumpTimer = this.timers.setTimeout(() => {
            this.pumpTimer = null
            this.pump()
          }, Math.max(1, wait))
        }
        return
      }
      const job = this.queue.shift()
      if (job === undefined) return
      this.byKey.delete(job.key)
      this.start(job, now)
    }
  }

  private start(job: Job, now: number): void {
    this.inFlight += 1
    this.starts.push(now)
    this.stats.reads += 1
    const controller = new AbortController()
    let settled = false
    const finish = (value: unknown) => {
      if (settled) return
      settled = true
      this.timers.clearTimeout(timer)
      this.inFlight -= 1
      job.resolve(value)
      this.pump()
    }
    const timer = this.timers.setTimeout(() => {
      if (settled) return
      this.stats.timeouts += 1
      controller.abort()
      this.onError(job.key, new Error(`read ${job.key} timed out after ${this.timeoutMs} ms`))
      finish(undefined)
    }, this.timeoutMs)
    let pending: Promise<unknown>
    try {
      pending = Promise.resolve(job.run(controller.signal))
    } catch (error) {
      pending = Promise.reject(error)
    }
    pending.then(
      (value) => finish(value),
      (error: unknown) => {
        if (settled) return
        this.stats.failures += 1
        this.onError(job.key, error)
        finish(undefined)
      },
    )
  }
}
