// Completion settle (SPEC §10.4 «Completion (quiet, family-aware, fail-silent)»). A family announces completion once,
// only when the root AND every descendant (hidden workflow workers included) have settled:
//   on thread.idle / settled{completed} of any member → if the family looks settled in memory, arm 2.5 s;
//   any member going active, a new child, or a read of the root cancels;
//   on the timer → verify against bb (listDescendants includeHidden + threads.list, 2 s each); any failure or
//   timeout = UNKNOWN → stay silent; a settle key (root + statusChangedAt) fires at most once.
// Timers and the verification are injected. Owned by WP-1.
import type { Timers } from '../shared/schedule.ts'
import type { ListRow } from '../shared/sdk-types.ts'
import { hasActivity, isUnread } from './classify.ts'

export const SETTLE_MS = 2_500

export type Verdict = 'settled' | 'busy' | 'unknown'

export interface SettleDeps {
  timers: Timers
  /** In-memory check: nothing live / queued / waiting in the family, root idle and unread. */
  looksSettled(rootId: string): boolean
  /** Reads bb; never throws ('unknown' on any error or timeout). */
  verify(rootId: string): Promise<{ verdict: Verdict; key: string | null }>
  /** Called once per settle key when bb confirms. */
  settled(rootId: string, key: string): void
}

/** A member row as the settle check reads it (visible or hidden). */
export type SettleRow = Pick<
  ListRow,
  'id' | 'status' | 'runtime' | 'activity' | 'queuedWork' | 'hasPendingInteraction' | 'lastReadAt' | 'latestAttentionAt' | 'statusChangedAt'
>

/**
 * The verdict over freshly read rows: every member idle or errored with no pending request, no queued work and no
 * background activity; the root idle (completed, not errored) and unread. Missing rows (the read returned fewer
 * than asked) mean UNKNOWN.
 */
export function settleVerdict(rootId: string, memberIds: readonly string[], rows: readonly SettleRow[]): Verdict {
  const byId = new Map(rows.map((row) => [row.id, row]))
  const root = byId.get(rootId)
  if (root === undefined) return 'unknown'
  for (const id of [rootId, ...memberIds]) {
    const row = byId.get(id)
    if (row === undefined) continue // archived / deleted meanwhile: it no longer blocks the family
    const display = row.runtime.displayStatus
    if (display !== 'idle' && display !== 'error') return 'busy'
    if (row.hasPendingInteraction || row.queuedWork === 'waiting' || hasActivity(row)) return 'busy'
  }
  if (root.runtime.displayStatus !== 'idle' || root.status === 'error' || !isUnread(root)) return 'busy'
  return 'settled'
}

export class SettleWatcher {
  private readonly deps: SettleDeps
  private readonly timers = new Map<string, unknown>()
  private readonly fired = new Set<string>()
  private disposed = false
  readonly stats = { armed: 0, cancelled: 0, unknown: 0, busy: 0, settled: 0 }

  constructor(deps: SettleDeps) {
    this.deps = deps
  }

  /** A member of `rootId` completed (thread.idle / settled{completed}). Re-arms the 2.5 s timer. */
  completed(rootId: string): void {
    if (this.disposed) return
    if (!this.deps.looksSettled(rootId)) return
    this.cancel(rootId, false)
    this.stats.armed += 1
    this.timers.set(
      rootId,
      this.deps.timers.setTimeout(() => {
        this.timers.delete(rootId)
        void this.check(rootId)
      }, SETTLE_MS),
    )
  }

  /** A member went active, a child appeared or the root was read: no announcement for this settle. */
  cancel(rootId: string, count = true): void {
    const timer = this.timers.get(rootId)
    if (timer === undefined) return
    this.deps.timers.clearTimeout(timer)
    this.timers.delete(rootId)
    if (count) this.stats.cancelled += 1
  }

  isArmed(rootId: string): boolean {
    return this.timers.has(rootId)
  }

  private async check(rootId: string): Promise<void> {
    if (this.disposed || !this.deps.looksSettled(rootId)) return
    const { verdict, key } = await this.deps.verify(rootId)
    if (this.disposed) return
    if (verdict === 'unknown' || key === null) {
      this.stats.unknown += 1
      return
    }
    if (verdict === 'busy') {
      this.stats.busy += 1
      return
    }
    if (this.fired.has(key)) return
    this.fired.add(key)
    if (this.fired.size > 2_000) {
      for (const old of this.fired) {
        this.fired.delete(old)
        if (this.fired.size <= 1_000) break
      }
    }
    this.stats.settled += 1
    this.deps.settled(rootId, key)
  }

  dispose(): void {
    this.disposed = true
    for (const timer of this.timers.values()) this.deps.timers.clearTimeout(timer)
    this.timers.clear()
  }
}
