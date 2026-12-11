// The undo ledger (SPEC §5.4, §5.5, §9.1): mark-read and archive hand the helper a token; `undo {token}` within
// 8 s runs the inverse (markUnread / unarchive on every affected id). In memory only — a reload forgets it, which
// is what the spec asks for. Tokens are single-use and unguessable. Owned by WP-2 (plugin-server).
import { randomBytes } from 'node:crypto'
import { realTimers, type Timers } from '../shared/schedule.ts'

/** ⌘Z window (SPEC §5.5: mark read 8 s, archive 8 s). */
export const UNDO_TTL_MS = 8_000
const MAX_ENTRIES = 64

export type UndoEntry =
  | { kind: 'markRead'; threadIds: string[] }
  | { kind: 'archive'; rootId: string; threadIds: string[] }

export type Taken = { ok: true; entry: UndoEntry } | { ok: false; reason: 'expired' | 'not_found' }

export class UndoLedger {
  private readonly entries = new Map<string, { entry: UndoEntry; expiresAt: number }>()
  private readonly timers: Timers
  private readonly ttlMs: number

  constructor(timers: Timers = realTimers, ttlMs = UNDO_TTL_MS) {
    this.timers = timers
    this.ttlMs = ttlMs
  }

  /** Stores an inverse and returns its token. */
  put(entry: UndoEntry): string {
    this.prune()
    const token = `undo_${randomBytes(12).toString('hex')}`
    this.entries.set(token, { entry, expiresAt: this.timers.now() + this.ttlMs })
    while (this.entries.size > MAX_ENTRIES) {
      const oldest = this.entries.keys().next().value
      if (oldest === undefined) break
      this.entries.delete(oldest)
    }
    return token
  }

  /** Removes and returns the inverse for a token. Expired tokens report `expired` once, then `not_found`. */
  take(token: string): Taken {
    const found = this.entries.get(token)
    if (found === undefined) return { ok: false, reason: 'not_found' }
    this.entries.delete(token)
    if (found.expiresAt <= this.timers.now()) return { ok: false, reason: 'expired' }
    return { ok: true, entry: found.entry }
  }

  size(): number {
    this.prune()
    return this.entries.size
  }

  clear(): void {
    this.entries.clear()
  }

  private prune(): void {
    const now = this.timers.now()
    // Keep expired entries for one more TTL so a late ⌘Z still says «expired» rather than «unknown».
    for (const [token, { expiresAt }] of this.entries) if (expiresAt + this.ttlMs <= now) this.entries.delete(token)
  }
}
