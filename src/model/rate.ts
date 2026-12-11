// Sliding-window rate meter for the `status --json` counters (SPEC §10.5, P0-24): events/s and patches/s over the
// last 10 s, not an average since start, so a burst or a quiet period shows up. Owned by WP-1.
import type { Timers } from '../shared/schedule.ts'

export const RATE_WINDOW_MS = 10_000
const MAX_STAMPS = 20_000

export class RateWindow {
  private readonly timers: Timers
  private readonly windowMs: number
  private readonly stamps: number[] = []
  private total_ = 0

  constructor(timers: Timers, windowMs = RATE_WINDOW_MS) {
    this.timers = timers
    this.windowMs = windowMs
  }

  mark(): void {
    const now = this.timers.now()
    this.total_ += 1
    this.stamps.push(now)
    if (this.stamps.length > MAX_STAMPS) this.stamps.splice(0, this.stamps.length - MAX_STAMPS)
    this.prune(now)
  }

  /** Events per second over the window. */
  perSec(): number {
    this.prune(this.timers.now())
    return Math.round((this.stamps.length / (this.windowMs / 1_000)) * 100) / 100
  }

  get total(): number {
    return this.total_
  }

  private prune(now: number): void {
    const cutoff = now - this.windowMs
    let drop = 0
    while (drop < this.stamps.length && (this.stamps[drop] ?? 0) <= cutoff) drop += 1
    if (drop > 0) this.stamps.splice(0, drop)
  }
}
