// Viewport-driven detail reads (SPEC §10.5). The helper reports what is on screen (`viewport` messages); only those
// threads — plus the top 3 ranked running families, so the peek is warm — get detail reads. Threads outside the
// viewport cost zero reads: their metadata (status, activity, lastItemAt) comes from events and sweeps.
//
// `viewportThreads` is the pure set computation; `DetailScheduler` turns triggers into budgeted reads with the
// per-kind spacing of §10.5 («Сейчас» 1 s, context 10 s, background tasks 5 s). The reads themselves (SDK calls and
// applying the results) are the model's; this module only decides when. Owned by WP-1.
import type { Viewport } from '../contract/v1.ts'
import { KeyedThrottle, realTimers, type Timers } from '../shared/schedule.ts'
import type { ReadBudget, ReadPriority } from './budget.ts'

export const VIEWPORT_MAX_THREADS = 16
export const EXPANDED_MAX_MEMBERS = 5
export const WARM_RUNNING_FAMILIES = 3

export interface ViewportFamily {
  id: string
  /** has a live member (running, stalled or queued) */
  live: boolean
  /** notable members, most notable first */
  memberIds: readonly string[]
}

export interface ViewportInput {
  viewport: Viewport | null
  /** ranked families (rank order) */
  families: readonly ViewportFamily[]
  /** thread of a pending request */
  requestThread(requestId: string): string | undefined
}

/**
 * The threads that deserve detail reads, most important first, ≤ 16: the open card's thread, the result card's
 * root, the expanded family and ≤ 5 of its members, the roots of the visible rows, then the top 3 running families.
 */
export function viewportThreads(input: ViewportInput): string[] {
  const out: string[] = []
  const add = (id: string | null | undefined) => {
    if (id === null || id === undefined || out.includes(id) || out.length >= VIEWPORT_MAX_THREADS) return
    out.push(id)
  }
  const v = input.viewport
  if (v !== null && v.surface !== 'none') {
    if (v.cardRequestId !== null) add(input.requestThread(v.cardRequestId))
    add(v.resultFamilyId)
    if (v.expanded !== null) {
      add(v.expanded)
      const family = input.families.find((f) => f.id === v.expanded)
      for (const member of family?.memberIds.slice(0, EXPANDED_MAX_MEMBERS) ?? []) add(member)
    }
    for (const id of v.familyIds) add(id)
  }
  for (const family of input.families.filter((f) => f.live).slice(0, WARM_RUNNING_FAMILIES)) add(family.id)
  return out
}

export type DetailKind = 'now' | 'context' | 'background' | 'model' | 'result' | 'error' | 'files'

/** Minimum spacing per thread and kind (SPEC §10.5). `files`, `result` and `error` are one-shot (cached by the model). */
export const DETAIL_SPACING_MS: Readonly<Record<DetailKind, number>> = {
  now: 1_000,
  context: 10_000,
  background: 5_000,
  model: 10 * 60_000,
  result: 10_000,
  error: 10_000,
  files: 10_000,
}

export const DETAIL_PRIORITY: Readonly<Record<DetailKind, ReadPriority>> = {
  files: 1,
  result: 1,
  error: 1,
  now: 2,
  model: 3,
  context: 3,
  background: 3,
}

const ALL_KINDS: readonly DetailKind[] = ['files', 'now', 'result', 'error', 'model', 'context', 'background']

export interface DetailSchedulerOptions {
  budget: ReadBudget
  timers?: Timers
  /** Whether a read of this kind is useful for the thread now (e.g. «Сейчас» only while it runs). */
  wants(kind: DetailKind, threadId: string): boolean
  /** Performs the read (through `budget`) and applies the result. Must not throw. */
  read(kind: DetailKind, threadId: string, signal: AbortSignal): Promise<void>
  onError?(key: string, error: unknown): void
}

export class DetailScheduler {
  private readonly options: DetailSchedulerOptions
  private readonly throttle: KeyedThrottle
  private current = new Set<string>()
  private disposed = false

  constructor(options: DetailSchedulerOptions) {
    this.options = options
    this.throttle = new KeyedThrottle(options.timers ?? realTimers, (key, error) => options.onError?.(key, error))
  }

  /** The threads on screen now; threads that just entered get every wanted read. */
  setViewport(threads: Iterable<string>): void {
    const next = new Set(threads)
    const entered = [...next].filter((id) => !this.current.has(id))
    for (const id of this.current) {
      if (next.has(id)) continue
      for (const kind of ALL_KINDS) this.throttle.forget(`${kind}:${id}`)
    }
    this.current = next
    for (const id of entered) for (const kind of ALL_KINDS) this.trigger(kind, id)
  }

  inViewport(threadId: string): boolean {
    return this.current.has(threadId)
  }

  get threads(): ReadonlySet<string> {
    return this.current
  }

  /** Event-driven trigger: only for viewport threads (files: for any request being shown). Throttled per kind. */
  trigger(kind: DetailKind, threadId: string, force = false): void {
    if (this.disposed) return
    if (!force && kind !== 'files' && !this.current.has(threadId)) return
    if (!this.options.wants(kind, threadId)) return
    const key = `${kind}:${threadId}`
    this.throttle.request(key, DETAIL_SPACING_MS[kind], async () => {
      if (this.disposed) return
      if (!force && kind !== 'files' && !this.current.has(threadId)) return
      if (!this.options.wants(kind, threadId)) return
      await this.options.budget.run(key, DETAIL_PRIORITY[kind], (signal) => this.options.read(kind, threadId, signal))
    })
  }

  /** Re-checks every wanted read for the viewport (e.g. after a state change made a new kind useful). */
  refresh(): void {
    for (const id of this.current) for (const kind of ALL_KINDS) if (this.options.wants(kind, id)) this.trigger(kind, id)
  }

  dispose(): void {
    this.disposed = true
    this.throttle.dispose()
  }
}
