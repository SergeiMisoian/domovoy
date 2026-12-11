// Stall detection (SPEC §6.5, §10.4 «Stall»): needs no detail reads. `lastItemAt` comes from event metadata
// (`item/*` in thread:changed, experimental_thread.events) and a single 30 s server tick re-derives while ≥ 1 thread
// is active; with nothing active there is no timer at all. The rule itself is `isStalled` in classify.ts.
// Owned by WP-1.
import type { Timers } from '../shared/schedule.ts'

export { isStalled } from './classify.ts'

export const STALL_TICK_MS = 30_000

export class StallTicker {
  private readonly timers: Timers
  private readonly onTick: () => void
  private timer: unknown = null
  private disposed = false

  constructor(timers: Timers, onTick: () => void) {
    this.timers = timers
    this.onTick = onTick
  }

  /** Runs the 30 s tick only while something is active. */
  update(anyActive: boolean): void {
    if (this.disposed) return
    if (anyActive && this.timer === null) this.arm()
    else if (!anyActive && this.timer !== null) {
      this.timers.clearTimeout(this.timer)
      this.timer = null
    }
  }

  get running(): boolean {
    return this.timer !== null
  }

  private arm(): void {
    this.timer = this.timers.setTimeout(() => {
      this.timer = null
      if (this.disposed) return
      this.onTick()
      // the next update() re-arms while something is still active
    }, STALL_TICK_MS)
  }

  dispose(): void {
    this.disposed = true
    if (this.timer !== null) this.timers.clearTimeout(this.timer)
    this.timer = null
  }
}
