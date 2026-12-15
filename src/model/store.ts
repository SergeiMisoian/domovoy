// The plugin's memory of bb (SPEC §10.4 «Store»): `Map<threadId, Row>` from sweeps, patched by realtime
// `thread:changed` status deltas and lifecycle events, plus the plugin-only facts the rules need (lastItemAt, the last
// settle, failure info, the last assistant text, pending interactions) and the viewport detail caches («Сейчас»,
// context, model, background task names). Adapted from the foundation's NotchModel row merging: a monotonic touch
// sequence keeps a stale sweep page from overwriting a newer event, and archived / deleted rows leave a tombstone.
// No timers, no I/O. Owned by WP-1.
import type { FileChange, NowLine, NowLineCore } from '../contract/v1.ts'
import type { ListRow, PendingInteraction, ThreadChangedMessage, ThreadResponse } from '../shared/sdk-types.ts'
import { hasRunningWork } from './classify.ts'

export type StatusChange = NonNullable<NonNullable<ThreadChangedMessage['metadata']>['statusChange']>

export interface InteractionEntry {
  raw: PendingInteraction
  /** file list of a file_change approval; null until its timeline item was read */
  files: FileChange[] | null
}

export interface FailureInfo {
  text: string
  rateLimit: { provider: string; resetsAt: string | null } | null
  at: number
}

export interface NowState {
  /** the line shown (smoothed) */
  line: NowLine | null
  shownAt: number
  /** the last non-thinking line, for «Молчит · последнее: …» */
  last: NowLineCore | null
}

export class ThreadStore {
  readonly rows = new Map<string, ListRow>()
  /** monotonic sequence of row-state touches (events newer than a sweep page win) */
  private seq = 0
  private readonly touchedAt = new Map<string, number>()
  /** ids a read did not return (hidden workers, archived / deleted): their event chatter is ignored */
  private readonly absent = new Set<string>()
  /** archived / deleted tombstones (cleared by thread.unarchived) */
  private readonly tombstones = new Set<string>()

  readonly interactions = new Map<string, InteractionEntry>()
  readonly lastItemAt = new Map<string, number>()
  /** Members still working since the last published snapshot. An idle edge can be shorter than a flush. */
  readonly continuingWork = new Set<string>()
  readonly lastSettle = new Map<string, { outcome: 'completed' | 'failed'; at: number }>()
  readonly retryQueued = new Map<string, boolean>()
  readonly failures = new Map<string, FailureInfo>()
  /** last assistant text, keyed by the latestAttentionAt it belongs to */
  readonly assistant = new Map<string, { key: number; text: string | null }>()
  /** when experimental_thread.read last fired (plugin clock) */
  readonly readAt = new Map<string, number>()
  readonly queuedMessages = new Map<string, number>()

  readonly projects = new Map<string, string>()
  readonly providers = new Map<string, string>()
  readonly models = new Map<string, string | null>()
  readonly context = new Map<string, number | null>()
  readonly now = new Map<string, NowState>()
  readonly workflowName = new Map<string, string | null>()
  readonly backgroundText = new Map<string, string | null>()

  /** Marks a row as changed by an event now (a sweep that started earlier must not overwrite it). */
  touch(id: string): number {
    this.seq += 1
    this.touchedAt.set(id, this.seq)
    if (this.touchedAt.size > 5_000) {
      for (const key of this.touchedAt.keys()) if (!this.rows.has(key)) this.touchedAt.delete(key)
    }
    return this.seq
  }

  get sequence(): number {
    return this.seq
  }

  touchedSince(id: string, seq: number): boolean {
    return (this.touchedAt.get(id) ?? 0) > seq
  }

  isAbsent(id: string): boolean {
    return this.absent.has(id) || this.tombstones.has(id)
  }

  /** A full row from a sweep page or a targeted read. Returns whether anything the rules read changed. */
  applyRow(row: ListRow): boolean {
    if (row.visibility === 'hidden' || row.archivedAt !== null || row.deletedAt !== null) {
      const had = this.rows.has(row.id)
      this.remove(row.id, row.archivedAt !== null || row.deletedAt !== null)
      return had
    }
    this.absent.delete(row.id)
    this.tombstones.delete(row.id)
    const current = this.rows.get(row.id)
    let next = row
    if (current !== undefined && current.statusChangedAt > row.statusChangedAt) {
      // a realtime status patch is newer than this read: keep its status fields
      next = {
        ...row,
        status: current.status,
        runtime: current.runtime,
        activity: current.activity,
        statusChangedAt: current.statusChangedAt,
        latestAttentionAt: Math.max(current.latestAttentionAt, row.latestAttentionAt),
      }
    }
    this.rows.set(row.id, next)
    if (current === undefined || current.runtime.displayStatus !== next.runtime.displayStatus) this.noteDisplay(next, current)
    return current === undefined || !sameRow(current, next)
  }

  /** `thread:changed.metadata.statusChange`. Returns false when the row is unknown (caller re-reads it). */
  patchStatus(id: string, status: StatusChange): boolean {
    const row = this.rows.get(id)
    if (row === undefined) return false
    if (row.statusChangedAt > status.statusChangedAt) return true
    const next: ListRow = {
      ...row,
      status: status.status,
      runtime: status.runtime,
      activity: status.activity,
      latestAttentionAt: status.latestAttentionAt,
      statusChangedAt: status.statusChangedAt,
      updatedAt: Math.max(row.updatedAt, status.updatedAt),
    }
    this.rows.set(id, next)
    if (row.runtime.displayStatus !== next.runtime.displayStatus) this.noteDisplay(next, row)
    return true
  }

  /** Copies what a lifecycle ThreadResponse shares with a list row. Returns false when the row is unknown. */
  patchFromResponse(thread: ThreadResponse): boolean {
    if (thread.archivedAt !== null || thread.deletedAt !== null || thread.visibility === 'hidden') {
      this.remove(thread.id, thread.visibility !== 'hidden')
      return true
    }
    if (typeof thread.queuedMessageCount === 'number') this.queuedMessages.set(thread.id, thread.queuedMessageCount)
    const row = this.rows.get(thread.id)
    if (row === undefined) return false
    const next: ListRow = {
      ...row,
      title: thread.title,
      titleFallback: thread.titleFallback,
      lastReadAt: thread.lastReadAt,
      latestAttentionAt: Math.max(row.latestAttentionAt, thread.latestAttentionAt),
      pinnedAt: thread.pinnedAt,
      parentThreadId: thread.parentThreadId,
      updatedAt: Math.max(row.updatedAt, thread.updatedAt),
    }
    if (thread.updatedAt >= row.statusChangedAt) {
      next.status = thread.status
      next.runtime = thread.runtime
    }
    this.rows.set(thread.id, next)
    if (row.runtime.displayStatus !== next.runtime.displayStatus) this.noteDisplay(next, row)
    return true
  }

  /** Drops a row and everything the plugin remembers about it. `tombstone` keeps stale reads from resurrecting it. */
  remove(id: string, tombstone: boolean): void {
    this.rows.delete(id)
    this.continuingWork.delete(id)
    if (tombstone) this.tombstones.add(id)
    else this.absent.add(id)
    this.trim(this.absent)
    this.trim(this.tombstones)
    for (const [interactionId, entry] of this.interactions) if (entry.raw.threadId === id) this.interactions.delete(interactionId)
    for (const cache of [
      this.lastItemAt, this.lastSettle, this.retryQueued, this.failures, this.assistant, this.readAt, this.queuedMessages,
      this.models, this.context, this.now, this.workflowName, this.backgroundText,
    ] as Array<Map<string, unknown>>) {
      cache.delete(id)
    }
  }

  /** thread.unarchived: the tombstone goes, the next read brings the row back. */
  restore(id: string): void {
    this.tombstones.delete(id)
    this.absent.delete(id)
  }

  /** A read did not return this id (hidden / archived / deleted / unknown). */
  markAbsent(id: string): void {
    this.remove(id, false)
  }

  // -------------------------------------------------------------------------------------------------------------
  // Interactions

  setInteraction(raw: PendingInteraction): boolean {
    if (raw.status !== 'pending') return this.dropInteraction(raw.id)
    const previous = this.interactions.get(raw.id)
    this.interactions.set(raw.id, { raw, files: previous?.files ?? null })
    return previous === undefined || previous.raw.status !== raw.status
  }

  dropInteraction(id: string): boolean {
    return this.interactions.delete(id)
  }

  interactionsOf(threadId: string): InteractionEntry[] {
    return [...this.interactions.values()].filter((entry) => entry.raw.threadId === threadId)
  }

  /** Replaces the pending set of one thread with what `interactions.list` returned. Returns the dropped ids. */
  replaceInteractions(threadId: string, list: readonly PendingInteraction[]): string[] {
    const keep = new Set<string>()
    for (const raw of list) {
      if (raw.status !== 'pending' || raw.threadId !== threadId) continue
      keep.add(raw.id)
      this.setInteraction(raw)
    }
    const dropped: string[] = []
    for (const [id, entry] of this.interactions) {
      if (entry.raw.threadId === threadId && !keep.has(id)) {
        this.interactions.delete(id)
        dropped.push(id)
      }
    }
    return dropped
  }

  // -------------------------------------------------------------------------------------------------------------

  /** Records the plugin-side facts of a display-status transition (turn start for durations). */
  private noteDisplay(next: ListRow, previous: ListRow | undefined): void {
    if (!previous || !hasRunningWork(previous) || !hasRunningWork(next)) this.continuingWork.delete(next.id)
    if (next.runtime.displayStatus === 'active' && previous?.runtime.displayStatus !== 'active') {
      // a new turn: forget the last settle; the stall clock starts at the turn start at the latest
      this.lastSettle.delete(next.id)
      const last = this.lastItemAt.get(next.id) ?? 0
      if (next.statusChangedAt > last) this.lastItemAt.set(next.id, next.statusChangedAt)
    }
  }

  private trim(set: Set<string>): void {
    if (set.size <= 5_000) return
    for (const id of set) {
      set.delete(id)
      if (set.size <= 4_000) break
    }
  }
}

function sameRow(a: ListRow, b: ListRow): boolean {
  return (
    a.status === b.status &&
    a.runtime.displayStatus === b.runtime.displayStatus &&
    a.activity.activeBackgroundAgentCount === b.activity.activeBackgroundAgentCount &&
    a.activity.activeBackgroundCommandCount === b.activity.activeBackgroundCommandCount &&
    a.activity.activePlanModeCount === b.activity.activePlanModeCount &&
    a.activity.activeWorkflowCount === b.activity.activeWorkflowCount &&
    a.queuedWork === b.queuedWork &&
    a.hasPendingInteraction === b.hasPendingInteraction &&
    a.lastReadAt === b.lastReadAt &&
    a.latestAttentionAt === b.latestAttentionAt &&
    a.statusChangedAt === b.statusChangedAt &&
    a.updatedAt === b.updatedAt &&
    a.title === b.title &&
    a.titleFallback === b.titleFallback &&
    a.parentThreadId === b.parentThreadId &&
    a.pinnedAt === b.pinnedAt &&
    a.projectId === b.projectId &&
    a.providerId === b.providerId &&
    a.environmentName === b.environmentName
  )
}
