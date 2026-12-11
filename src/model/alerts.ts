// One-shot alert moments (the helper animates / chimes on them).
//   needs — a new pending request appears (fired by the model per interaction id);
//   done  — a ROOT thread settles into done (unread, idle, nothing below it running) and
//           is still done after a 2.5 s settle + re-check;
//   error — a thread enters error and is still failed after 1.5 s with no retry started.
// The first observation after start is a quiet baseline: nothing fires for it.
import type { AlertEvent, RowState } from './v0-types.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'

export const DONE_SETTLE_MS = 2_500
export const ERROR_SETTLE_MS = 1_500

export interface ObservedThread {
  state: RowState
  /** Root of its family (no known parent). */
  root: boolean
  /** Changes whenever the thread gets new attention; part of the de-duplication key. */
  attentionKey: number
}

export interface AlertTrackerDeps {
  timers?: Timers
  /** Re-reads bb and returns the alert to send, or null when the thread is no longer done. */
  verifyDone(threadId: string): Promise<AlertEvent | null>
  /** Re-reads bb and returns the alert to send, or null when the error cleared or a retry started. */
  verifyError(threadId: string): Promise<AlertEvent | null>
  emit(alert: AlertEvent): void
  onError?(error: unknown): void
}

const MAX_FIRED_KEYS = 1_000

export class AlertTracker {
  private readonly deps: AlertTrackerDeps
  private readonly timers: Timers
  private prev = new Map<string, ObservedThread>()
  private baselined = false
  private readonly doneTimers = new Map<string, unknown>()
  private readonly errorTimers = new Map<string, unknown>()
  private readonly fired = new Set<string>()
  private disposed = false

  constructor(deps: AlertTrackerDeps) {
    this.deps = deps
    this.timers = deps.timers ?? realTimers
  }

  get isBaselined(): boolean {
    return this.baselined
  }

  /** Feed the full current state after every recompute. */
  observe(current: ReadonlyMap<string, ObservedThread>): void {
    if (this.disposed) return
    if (!this.baselined) {
      this.prev = new Map(current)
      this.baselined = true
      return
    }
    for (const [id, next] of current) {
      const before = this.prev.get(id)
      if (next.state === 'done') {
        if (before?.state !== 'done' && next.root) this.arm(this.doneTimers, id, DONE_SETTLE_MS, 'done', next)
      } else {
        this.cancel(this.doneTimers, id)
      }
      if (next.state === 'error') {
        if (before?.state !== 'error') this.arm(this.errorTimers, id, ERROR_SETTLE_MS, 'error', next)
      } else {
        this.cancel(this.errorTimers, id)
      }
    }
    for (const id of this.prev.keys()) {
      if (!current.has(id)) {
        this.cancel(this.doneTimers, id)
        this.cancel(this.errorTimers, id)
      }
    }
    this.prev = new Map(current)
  }

  private arm(
    table: Map<string, unknown>,
    id: string,
    delay: number,
    kind: 'done' | 'error',
    observed: ObservedThread,
  ): void {
    const key = `${kind}:${id}:${observed.attentionKey}`
    if (this.fired.has(key) || table.has(id)) return
    table.set(
      id,
      this.timers.setTimeout(() => {
        table.delete(id)
        void this.fire(kind, id, key)
      }, delay),
    )
  }

  private cancel(table: Map<string, unknown>, id: string): void {
    const handle = table.get(id)
    if (handle === undefined) return
    this.timers.clearTimeout(handle)
    table.delete(id)
  }

  private async fire(kind: 'done' | 'error', id: string, key: string): Promise<void> {
    if (this.disposed || this.fired.has(key)) return
    try {
      const alert = kind === 'done' ? await this.deps.verifyDone(id) : await this.deps.verifyError(id)
      if (alert === null || this.disposed || this.fired.has(key)) return
      this.remember(key)
      this.deps.emit(alert)
    } catch (error) {
      // Fail closed: an unverifiable completion does not chime.
      this.deps.onError?.(error)
    }
  }

  /** Marks a key as already announced (used for `needs` and by tests). */
  remember(key: string): boolean {
    if (this.fired.has(key)) return false
    this.fired.add(key)
    if (this.fired.size > MAX_FIRED_KEYS) {
      const oldest = this.fired.values().next().value
      if (oldest !== undefined) this.fired.delete(oldest)
    }
    return true
  }

  get armedCount(): number {
    return this.doneTimers.size + this.errorTimers.size
  }

  dispose(): void {
    this.disposed = true
    for (const handle of [...this.doneTimers.values(), ...this.errorTimers.values()]) this.timers.clearTimeout(handle)
    this.doneTimers.clear()
    this.errorTimers.clear()
  }
}
