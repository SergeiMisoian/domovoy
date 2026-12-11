// Transient decisions (SPEC §4.17, §10.4): the plugin owns every one-shot moment; the helper never infers them from
// diffs. This engine gates, batches and mutes:
//   alert   — every request passes a 1.2 s read gate (dropped if its thread or family root is read, or the request
//             resolves, meanwhile); requests within 2 s of the first share one alert (pager) and one nod, so a lone
//             request shows 2 s after it arrived and a batch at most 3.2 s after its first request; nod and knock
//             at most once per family per 120 s; any cue at most every 4 s; `signals` / `children` narrow it to
//             "ears only" (signal: false);
//   failure — a root failure (or every child failed) re-checked by the model, then gated like an alert;
//   toast   — settled families batched for up to 20 s into one toast and one cue; muted while bb is frontmost;
//   digest  — quiet, presenting and away mute alerts, failures, toasts and cues; what they hid accumulates and one
//             «Пока вас не было» digest summarises it when the absence ends (≥ 60 s), never a replay.
// Timers are injected (fake clock in tests). Owned by WP-1.
import type { ModelConfig } from '../contract/seams.ts'
import type { RequestKind, ToastItem, Transient } from '../contract/v1.ts'
import type { Timers } from '../shared/schedule.ts'
import { hash32, iso } from './text.ts'

export const READ_GATE_MS = 1_200
export const ALERT_BATCH_MS = 2_000
export const ALERT_MAX_WAIT_MS = 3_200
export const NOD_FAMILY_GAP_MS = 120_000
export const CUE_GAP_MS = 4_000
export const TOAST_BATCH_MS = 20_000
/** A batch with nothing else live that could still complete flushes early (after this grace). */
export const TOAST_IDLE_FLUSH_MS = 1_500
export const TOAST_MAX_ITEMS = 10
export const DIGEST_MIN_AWAY_MS = 60_000

export interface AlertCandidate {
  id: string
  threadId: string
  familyId: string
  kind: RequestKind
  /** the asking thread is not the family root (hoisted request) */
  child: boolean
  /** request time, epoch ms (orders the pager) */
  createdAt: number
}

export interface FailureCandidate {
  familyId: string
  /** the thread whose failure is announced (the root, or the last failed child) */
  threadId: string
  /** de-duplication key (thread + its failure time) */
  key: string
  /** rate-limit failures never get the «Сбой» cue */
  rateLimited: boolean
  /** a child failure surfaced only by `children: blockersFailures`: a quiet alert without cue */
  quiet: boolean
}

export interface Mutes {
  quiet: boolean
  presenting: boolean
  away: boolean
}

export interface TransientEnv {
  timers: Timers
  config(): Pick<ModelConfig, 'signals' | 'children' | 'helper'>
  mutes(): Mutes
  bbFrontmost(): boolean
  requestPending(requestId: string): boolean
  /** The asking thread (or the family root) was marked read at or after `since`. */
  readSince(threadId: string, familyId: string, since: number): boolean
  familyDoneUnread(familyId: string): boolean
  familyFailed(familyId: string): boolean
  /** The failure a candidate announces still stands (the family, or for a quiet child alert the child, failed). */
  failureStands(candidate: FailureCandidate): boolean
  /** Any family still live (a completion may follow soon). */
  anyLive(): boolean
  emit(transient: Transient): void
}

interface PendingAlert {
  candidate: AlertCandidate
  arrivedAt: number
}

interface AlertBatch {
  firstAt: number
  flushAt: number
  items: PendingAlert[]
  timer: unknown
}

interface DigestAccumulator {
  startedAt: number
  needs: Set<string>
  done: Set<string>
  failed: Set<string>
}

export interface TransientCounters {
  alerts: number
  failures: number
  toasts: number
  digests: number
  gated: number
  muted: number
}

const muted = (m: Mutes) => m.quiet || m.presenting || m.away

export class TransientEngine {
  private readonly env: TransientEnv
  private readonly timers: Timers
  /** open alert batches, oldest first; a batch takes joiners for 2 s and flushes when the last joiner's gate ends */
  private alertBatches: AlertBatch[] = []
  private readonly failureGates = new Map<string, { candidate: FailureCandidate; arrivedAt: number; timer: unknown }>()
  private toastBatch: { firstAt: number; items: Map<string, ToastItem>; timer: unknown; idleTimer: unknown } | null = null
  private readonly announced = new Set<string>()
  private readonly lastNod = new Map<string, number>()
  private lastCueAt = Number.NEGATIVE_INFINITY
  private digest: DigestAccumulator | null = null
  private lastMutes: Mutes = { quiet: false, presenting: false, away: false }
  private awaySince: number | null = null
  private disposed = false
  readonly stats: TransientCounters = { alerts: 0, failures: 0, toasts: 0, digests: 0, gated: 0, muted: 0 }

  constructor(env: TransientEnv) {
    this.env = env
    this.timers = env.timers
  }

  // -------------------------------------------------------------------------------------------------------------
  // Alerts (requests)

  /**
   * A request that appeared live (not part of a startup / reconnect baseline). Each id is announced once.
   * It joins the open batch if that batch started < 2 s ago (requests within 2 s share one alert and one nod), else
   * it opens a new batch. A batch flushes when the read gate (1.2 s) of its last joiner ends, at most 3.2 s after
   * its first request; an older batch that is still gating keeps its own timer.
   */
  requestArrived(candidate: AlertCandidate): void {
    if (this.disposed || this.announced.has(`req:${candidate.id}`)) return
    this.remember(`req:${candidate.id}`)
    const now = this.timers.now()
    if (muted(this.env.mutes())) {
      this.accumulate('needs', candidate.id)
      return
    }
    const open = this.alertBatches.at(-1)
    if (open !== undefined && now < open.firstAt + ALERT_BATCH_MS) {
      open.items.push({ candidate, arrivedAt: now })
      const flushAt = Math.min(Math.max(open.flushAt, now + READ_GATE_MS), open.firstAt + ALERT_MAX_WAIT_MS)
      if (flushAt !== open.flushAt) {
        this.timers.clearTimeout(open.timer)
        open.flushAt = flushAt
        open.timer = this.timers.setTimeout(() => this.flushAlerts(open), flushAt - now)
      }
      return
    }
    const batch: AlertBatch = { firstAt: now, flushAt: now + ALERT_BATCH_MS, items: [{ candidate, arrivedAt: now }], timer: null }
    batch.timer = this.timers.setTimeout(() => this.flushAlerts(batch), ALERT_BATCH_MS)
    this.alertBatches.push(batch)
  }

  /** Marks a request as already known (baseline): it never alerts later. */
  requestKnown(requestId: string): void {
    this.remember(`req:${requestId}`)
  }

  private flushAlerts(batch: AlertBatch): void {
    const index = this.alertBatches.indexOf(batch)
    if (index < 0 || this.disposed) return
    this.alertBatches.splice(index, 1)
    this.timers.clearTimeout(batch.timer)
    const survivors = batch.items.filter(({ candidate, arrivedAt }) => {
      const keep =
        this.env.requestPending(candidate.id) && !this.env.readSince(candidate.threadId, candidate.familyId, arrivedAt)
      if (!keep) this.stats.gated += 1
      return keep
    })
    if (survivors.length === 0) return
    if (muted(this.env.mutes())) {
      for (const { candidate } of survivors) this.accumulate('needs', candidate.id)
      return
    }
    const config = this.env.config()
    const signalOf = (c: AlertCandidate): boolean => {
      if (config.signals === 'off') return false
      if (config.signals === 'questions' && c.kind !== 'question' && c.kind !== 'plan') return false
      if (c.child && config.children === 'none') return false
      return true
    }
    const ordered = survivors.map((s) => s.candidate).sort((a, b) => a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1))
    const loud = ordered.filter(signalOf)
    const quiet = ordered.filter((c) => !signalOf(c))
    const now = this.timers.now()
    if (loud.length > 0) {
      const families = [...new Set(loud.map((c) => c.familyId))]
      const nod = families.some((f) => now - (this.lastNod.get(f) ?? Number.NEGATIVE_INFINITY) >= NOD_FAMILY_GAP_MS)
      if (nod) for (const f of families) this.lastNod.set(f, now)
      if (this.lastNod.size > 1_000) {
        for (const [f, at] of this.lastNod) if (now - at >= NOD_FAMILY_GAP_MS) this.lastNod.delete(f)
      }
      const cue = nod && this.cueAllowed(now) ? ('knock' as const) : null
      if (cue !== null) this.lastCueAt = now
      this.emitTransient({
        type: 'transient',
        id: `al_${hash32(loud.map((c) => c.id).join(','))}`,
        at: iso(now),
        kind: 'alert',
        requestIds: loud.slice(0, 20).map((c) => c.id),
        nod,
        signal: true,
        cue,
      })
    }
    if (quiet.length > 0) {
      this.emitTransient({
        type: 'transient',
        id: `al_${hash32(quiet.map((c) => c.id).join(','))}_q`,
        at: iso(now),
        kind: 'alert',
        requestIds: quiet.slice(0, 20).map((c) => c.id),
        nod: false,
        signal: false,
        cue: null,
      })
    }
  }

  // -------------------------------------------------------------------------------------------------------------
  // Failures

  /** A verified failure (the model re-checked it). Gated by the read window like an alert. */
  failure(candidate: FailureCandidate): void {
    if (this.disposed || this.announced.has(`fail:${candidate.key}`)) return
    this.remember(`fail:${candidate.key}`)
    if (muted(this.env.mutes())) {
      this.accumulate('failed', candidate.familyId)
      return
    }
    const arrivedAt = this.timers.now()
    const previous = this.failureGates.get(candidate.familyId)
    if (previous !== undefined) this.timers.clearTimeout(previous.timer)
    const timer = this.timers.setTimeout(() => this.flushFailure(candidate.familyId), READ_GATE_MS)
    this.failureGates.set(candidate.familyId, { candidate, arrivedAt, timer })
  }

  private flushFailure(familyId: string): void {
    const gate = this.failureGates.get(familyId)
    this.failureGates.delete(familyId)
    if (gate === undefined || this.disposed) return
    const { candidate, arrivedAt } = gate
    if (!this.env.failureStands(candidate) || this.env.readSince(candidate.threadId, familyId, arrivedAt)) {
      this.stats.gated += 1
      return
    }
    if (muted(this.env.mutes())) {
      this.accumulate('failed', familyId)
      return
    }
    const now = this.timers.now()
    const cue = !candidate.quiet && !candidate.rateLimited && this.cueAllowed(now) ? ('fail' as const) : null
    if (cue !== null) this.lastCueAt = now
    this.emitTransient({
      type: 'transient',
      id: `fa_${hash32(candidate.key)}`,
      at: iso(now),
      kind: 'failure',
      familyId,
      signal: true,
      cue,
    })
  }

  // -------------------------------------------------------------------------------------------------------------
  // Completions (toasts)

  /** A family settled (verified by the settle check). `key` de-duplicates repeats of the same settle. */
  completion(item: ToastItem, key: string): void {
    if (this.disposed || this.announced.has(`done:${key}`)) return
    this.remember(`done:${key}`)
    if (muted(this.env.mutes())) {
      this.accumulate('done', item.familyId)
      return
    }
    if (this.env.bbFrontmost()) return
    const now = this.timers.now()
    let batch = this.toastBatch
    if (batch === null) {
      batch = { firstAt: now, items: new Map(), timer: null, idleTimer: null }
      batch.timer = this.timers.setTimeout(() => this.flushToasts(), TOAST_BATCH_MS)
      this.toastBatch = batch
    }
    batch.items.delete(item.familyId)
    batch.items.set(item.familyId, item)
    if (batch.items.size >= TOAST_MAX_ITEMS) {
      this.flushToasts()
      return
    }
    this.scheduleIdleFlush()
  }

  /** Re-evaluates the early flush (call when families stop being live). */
  liveChanged(): void {
    if (this.toastBatch !== null) this.scheduleIdleFlush()
  }

  private scheduleIdleFlush(): void {
    const batch = this.toastBatch
    if (batch === null) return
    if (batch.idleTimer !== null) this.timers.clearTimeout(batch.idleTimer)
    batch.idleTimer = null
    if (this.env.anyLive()) return
    batch.idleTimer = this.timers.setTimeout(() => {
      if (this.toastBatch === batch) batch.idleTimer = null
      if (!this.env.anyLive()) this.flushToasts()
    }, TOAST_IDLE_FLUSH_MS)
  }

  private flushToasts(): void {
    const batch = this.toastBatch
    this.toastBatch = null
    if (batch === null || this.disposed) return
    this.timers.clearTimeout(batch.timer)
    if (batch.idleTimer !== null) this.timers.clearTimeout(batch.idleTimer)
    const items = [...batch.items.values()].filter((item) => this.env.familyDoneUnread(item.familyId))
    if (items.length === 0) return
    if (muted(this.env.mutes())) {
      for (const item of items) this.accumulate('done', item.familyId)
      return
    }
    if (this.env.bbFrontmost()) return
    const now = this.timers.now()
    const cue = this.cueAllowed(now) ? ('done' as const) : null
    if (cue !== null) this.lastCueAt = now
    this.emitTransient({
      type: 'transient',
      id: `to_${hash32(items.map((i) => i.familyId).join(',') + String(batch.firstAt))}`,
      at: iso(now),
      kind: 'toast',
      items: items.slice(-TOAST_MAX_ITEMS),
      cue,
    })
  }

  // -------------------------------------------------------------------------------------------------------------
  // Quiet / presenting / away → digest

  /**
   * Feeds the current mutes. While any is on, transients accumulate. A digest is sent when away ends after ≥ 60 s,
   * or when quiet or presenting ends, if anything accumulated during an absence of ≥ 60 s.
   */
  setMutes(next: Mutes): void {
    if (this.disposed) return
    const prev = this.lastMutes
    this.lastMutes = { ...next }
    const now = this.timers.now()
    if (!prev.away && next.away) this.awaySince = now
    if (!muted(prev) && muted(next)) {
      this.digest ??= { startedAt: now, needs: new Set(), done: new Set(), failed: new Set() }
      // pending alert batches / the toast batch are now hidden: fold them into the digest
      for (const batch of this.alertBatches) {
        this.timers.clearTimeout(batch.timer)
        for (const item of batch.items) this.accumulate('needs', item.candidate.id)
      }
      this.alertBatches = []
      for (const familyId of this.toastBatch?.items.keys() ?? []) this.accumulate('done', familyId)
      if (this.toastBatch !== null) {
        this.timers.clearTimeout(this.toastBatch.timer)
        if (this.toastBatch.idleTimer !== null) this.timers.clearTimeout(this.toastBatch.idleTimer)
      }
      this.toastBatch = null
    }
    const awayEnded = prev.away && !next.away
    const quietEnded = prev.quiet && !next.quiet
    const presentingEnded = prev.presenting && !next.presenting
    if (!awayEnded && !quietEnded && !presentingEnded) return
    const awayLongEnough = awayEnded && this.awaySince !== null && now - this.awaySince >= DIGEST_MIN_AWAY_MS
    if (awayEnded) this.awaySince = null
    const acc = this.digest
    // never while the screen is locked: the away end will bring it
    const trigger = !next.away && (awayLongEnough || quietEnded || presentingEnded)
    if (acc !== null && trigger && now - acc.startedAt >= DIGEST_MIN_AWAY_MS) {
      this.sendDigest(acc, now, next)
      this.digest = muted(next) ? { startedAt: now, needs: new Set(), done: new Set(), failed: new Set() } : null
    } else if (!muted(next)) {
      // a short absence: the ears already hold every fact; nothing to replay
      this.digest = null
    }
  }

  private sendDigest(acc: DigestAccumulator, now: number, mutes: Mutes): void {
    const needs = [...acc.needs].filter((id) => this.env.requestPending(id)).length
    const done = [...acc.done].filter((id) => this.env.familyDoneUnread(id)).length
    const failed = [...acc.failed].filter((id) => this.env.familyFailed(id)).length
    if (needs + done + failed === 0) return
    const loud = needs > 0 && !mutes.quiet && !mutes.presenting && this.cueAllowed(now)
    if (loud) this.lastCueAt = now
    this.emitTransient({
      type: 'transient',
      id: `dg_${hash32(`${acc.startedAt}:${now}`)}`,
      at: iso(now),
      kind: 'digest',
      awayMs: Math.max(0, now - acc.startedAt),
      counts: { needs, done, failed },
      cue: loud ? 'knock' : null,
    })
  }

  private accumulate(kind: 'needs' | 'done' | 'failed', id: string): void {
    this.stats.muted += 1
    if (this.digest === null) {
      this.digest = { startedAt: this.timers.now(), needs: new Set(), done: new Set(), failed: new Set() }
    }
    this.digest[kind].add(id)
  }

  // -------------------------------------------------------------------------------------------------------------

  private cueAllowed(now: number): boolean {
    return this.env.config().helper.sound && now - this.lastCueAt >= CUE_GAP_MS
  }

  private remember(key: string): void {
    this.announced.add(key)
    if (this.announced.size > 4_000) {
      for (const old of this.announced) {
        this.announced.delete(old)
        if (this.announced.size <= 2_000) break
      }
    }
  }

  private emitTransient(transient: Transient): void {
    if (transient.kind === 'alert') this.stats.alerts += 1
    else if (transient.kind === 'failure') this.stats.failures += 1
    else if (transient.kind === 'toast') this.stats.toasts += 1
    else this.stats.digests += 1
    this.env.emit(transient)
  }

  dispose(): void {
    this.disposed = true
    for (const batch of this.alertBatches) this.timers.clearTimeout(batch.timer)
    for (const gate of this.failureGates.values()) this.timers.clearTimeout(gate.timer)
    if (this.toastBatch !== null) {
      this.timers.clearTimeout(this.toastBatch.timer)
      if (this.toastBatch.idleTimer !== null) this.timers.clearTimeout(this.toastBatch.idleTimer)
    }
    this.alertBatches = []
    this.toastBatch = null
    this.failureGates.clear()
  }
}
