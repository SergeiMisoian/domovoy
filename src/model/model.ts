// The plugin-side model (SPEC §10.1 model/ + detail/): implements the `DomovoyModel` seam (src/contract/seams.ts).
//
//   sweep (start · reconnect · 5 min) + bb.sdk.subscribe("thread:changed") + bb.events lifecycle
//     → ThreadStore → derive (classify → families → rank → requests → ears/counts/hygiene)
//     → patches (dirty flag, ≤ 4 Hz, per-object structural hash, rev + 1)
//     → transients (TransientEngine: 1.2 s read gate, 2 s alert batching, 20 s toast batching, settle, digest)
//   viewport (helper) → DetailScheduler + ReadBudget (≤ 8 reads/s, ≤ 2 concurrent, 2 s timeout)
//
// Owned by WP-1. WP-2 uses only the seam (plus the documented extras at the bottom of the class).
import type { DomovoyModel, Logger, ModelConfig, ModelCounters, ModelDeps, PluginEvents, SessionInputs, Sdk } from '../contract/seams.ts'
import type { Meter, Patch, PatchOp, Presence, Request, SessionState, Snapshot, Transient, Viewport } from '../contract/v1.ts'
import { DetailScheduler, viewportThreads, type DetailKind } from '../detail/viewport.ts'
import { ReadBudget } from '../detail/budget.ts'
import { KeyedThrottle, realTimers, sleep, type Timers } from '../shared/schedule.ts'
import type { PendingInteraction, RealtimeConnectionMessage, ThreadChangedMessage, ThreadResponse } from '../shared/sdk-types.ts'
import { hasActivity, isUnread, type ThreadState } from './classify.ts'
import { currentItem, coreOf, sameLine, smooth, type CurrentItem, type ItemEventLike } from './now.ts'
import { fileChangeItemId, fileChangesFromItem } from './requests.ts'
import { extractResult } from './result.ts'
import { SettleWatcher, settleVerdict, type SettleRow, type Verdict } from './settle.ts'
import { StallTicker } from './stall.ts'
import { ThreadStore } from './store.ts'
import { RateWindow } from './rate.ts'
import { connectLifecycle, safeOff, subscribeRealtime, type TurnFailedInfo } from './subscribe.ts'
import { PAGE, SWEEP_INTERVAL_MS, applySweep, listAllRows, readNames } from './sweep.ts'
import { errorText, hash32, iso, oneLine, providerLabel } from './text.ts'
import { TransientEngine, type FailureCandidate, type Mutes } from './transients.ts'
import { derive, type Derived } from './view.ts'

/** ≤ 4 Hz patch flush (SPEC §10.4 «Patches»). */
export const PATCH_FLUSH_MS = 250
/** Contract limit of ops per patch (Patch.ops.max). */
const MAX_PATCH_OPS = 200
/** A burst of changes is gathered for at least this long before a flush. */
const FLUSH_GATHER_MS = 30
/** Row re-reads are batched (they are metadata reads, not detail reads). */
const ROW_REFETCH_MS = 250
/** Interaction lists per thread at most every 250 ms. */
const INTERACTIONS_SPACING_MS = 250
/** Root failure re-check delay (SPEC §10.4 «Failure»). */
export const FAILURE_CHECK_MS = 1_500
const ROW_TYPES = new Set([
  'thread-created', 'archived-changed', 'read-state-changed', 'pin-state-changed', 'parent-changed', 'title-changed',
  'queue-changed', 'environment-changed', 'status-changed',
])
const ITEM_EVENTS = new Set(['item/started', 'item/completed'])
const CONTEXT_EVENTS = new Set(['thread/contextWindowUsage/updated', 'thread/tokenUsage/updated'])

interface Published {
  families: Map<string, string>
  order: string
  requests: string
  ears: string
  counts: string
  usage: string
  hygiene: string
  state: string
}

const EMPTY_PRESENCE: Presence = { type: 'presence', away: false, bbFrontmost: false, fullscreen: null, reduceMotion: false }

export class Model implements DomovoyModel {
  readonly ready: Promise<void>
  readonly store = new ThreadStore()
  private resolveReady!: () => void
  private readonly sdk: Sdk
  private readonly log: Logger
  private readonly timers: Timers
  private config: ModelConfig
  private session: SessionInputs
  private presence: Presence = EMPTY_PRESENCE
  private viewport: Viewport | null = null
  private usage: Meter[] | null = null
  private readonly startedAt: number

  private readonly budget: ReadBudget
  private readonly detail: DetailScheduler
  private readonly engine: TransientEngine
  private readonly settle: SettleWatcher
  private readonly stall: StallTicker
  private readonly interactionsThrottle: KeyedThrottle

  private derived: Derived | null = null
  private published: Published | null = null
  private rev_ = 0
  private dirty = false
  private flushTimer: unknown = null
  private lastFlushAt = Number.NEGATIVE_INFINITY
  private readonly runStart = new Map<string, number>()
  private readonly wasLive = new Set<string>()

  /** startup / reconnect quiet baseline: nothing found by a sweep alerts */
  private baseline = true
  private initialSweepDone = false
  private readonly freshRequests = new Map<string, number>()
  private readonly staleNow = new Set<string>()
  private readonly staleContext = new Set<string>()
  private readonly staleBackground = new Set<string>()
  private readonly staleModel = new Set<string>()
  private readonly attempted = new Set<string>()
  private readonly nowCandidates = new Map<string, CurrentItem | null>()
  private readonly nowRetry = new Map<string, unknown>()
  private readonly failureChecks = new Map<string, { timer: unknown; info: TurnFailedInfo | null }>()
  private readonly pendingRows = new Set<string>()
  private refetchTimer: unknown = null
  private quietTimer: unknown = null
  /** re-derives when the next done family leaves the left ear (doneDecayMin) */
  private decayTimer: unknown = null
  private decayAt = Number.POSITIVE_INFINITY
  private sweepPromise: Promise<void> | null = null
  private sweepAgain = false
  private sweepSoonTimer: unknown = null
  private realtimeLive = false
  private readonly threadChanges = { total: 0, statusChange: 0, eventTypes: 0 }
  private disposed = false
  private readonly patchListeners = new Set<(patch: Patch) => void>()
  private readonly transientListeners = new Set<(transient: Transient) => void>()
  private readonly eventRate: RateWindow
  private readonly patchRate: RateWindow
  private readonly stats = {
    sweeps: 0,
    lastSweepAt: null as number | null,
    lastSweepError: null as string | null,
    rowReads: 0,
    flushes: 0,
  }

  constructor(deps: ModelDeps) {
    this.sdk = deps.sdk
    this.log = deps.log
    this.timers = deps.timers ?? realTimers
    this.config = deps.config
    this.session = deps.session
    this.startedAt = this.timers.now()
    this.eventRate = new RateWindow(this.timers)
    this.patchRate = new RateWindow(this.timers)
    this.ready = new Promise((resolve) => {
      this.resolveReady = resolve
    })
    this.budget = new ReadBudget({
      timers: this.timers,
      onError: (key, error) => this.debug(`detail: read ${key} failed: ${errorText(error)}`),
    })
    this.detail = new DetailScheduler({
      budget: this.budget,
      timers: this.timers,
      wants: (kind, threadId) => this.wants(kind, threadId),
      read: (kind, threadId, signal) => this.readDetail(kind, threadId, signal),
      onError: (key, error) => this.debug(`detail: ${key} failed: ${errorText(error)}`),
    })
    this.interactionsThrottle = new KeyedThrottle(this.timers, (key, error) => this.debug(`model: ${key} failed: ${errorText(error)}`))
    this.engine = new TransientEngine({
      timers: this.timers,
      config: () => this.config,
      mutes: () => this.mutes(),
      bbFrontmost: () => this.presence.bbFrontmost,
      requestPending: (id) => this.requestPending(id),
      readSince: (threadId, familyId, since) =>
        (this.store.readAt.get(threadId) ?? Number.NEGATIVE_INFINITY) >= since ||
        (this.store.readAt.get(familyId) ?? Number.NEGATIVE_INFINITY) >= since,
      familyDoneUnread: (familyId) => this.current().info.get(familyId)?.state === 'done',
      familyFailed: (familyId) => this.current().info.get(familyId)?.state === 'failed',
      failureStands: (candidate) => this.failureStands(candidate),
      emit: (transient) => this.emitTransient(transient),
    })
    this.settle = new SettleWatcher({
      timers: this.timers,
      looksSettled: (rootId) => this.looksSettled(rootId),
      verify: (rootId) => this.verifySettled(rootId),
      settled: (rootId, key) => void this.announceCompletion(rootId, key),
    })
    this.stall = new StallTicker(this.timers, () => this.markDirty())
    this.engine.setMutes(this.mutes())
    this.armQuietTimer()
  }

  // =============================================================================================================
  // DomovoyModel seam

  get rev(): number {
    return this.rev_
  }

  snapshot(): Snapshot {
    const d = this.current()
    return {
      type: 'snapshot',
      rev: this.rev_,
      now: iso(this.timers.now()),
      ears: d.ears,
      requests: d.requests,
      families: d.families,
      counts: d.counts,
      usage: this.config.meters ? this.usage : null,
      hygiene: d.hygiene,
      state: this.sessionState(),
    }
  }

  onPatch(listener: (patch: Patch) => void): () => void {
    this.patchListeners.add(listener)
    return () => this.patchListeners.delete(listener)
  }

  onTransient(listener: (transient: Transient) => void): () => void {
    this.transientListeners.add(listener)
    return () => this.transientListeners.delete(listener)
  }

  setViewport(viewport: Viewport): void {
    this.viewport = viewport
    if (viewport.cardRequestId !== null) {
      const request = this.current().requestsById.get(viewport.cardRequestId)
      if (request !== undefined) {
        this.staleModel.add(request.threadId)
        this.detail.trigger('files', request.threadId, true)
      }
    }
    this.applyViewport()
  }

  setPresence(presence: Presence): void {
    const before = this.mutes()
    this.presence = presence
    const after = this.mutes()
    if (before.away !== after.away) this.engine.setMutes(after)
  }

  configure(config: ModelConfig): void {
    this.config = config
    this.markDirty()
  }

  setSession(session: SessionInputs): void {
    this.session = session
    this.engine.setMutes(this.mutes())
    this.armQuietTimer()
    this.markDirty()
  }

  request(requestId: string): Request | undefined {
    const known = this.current().requestsById.get(requestId)
    if (known !== undefined) return known
    // a request that arrived since the last flush
    if (!this.store.interactions.has(requestId)) return undefined
    this.derived = this.compute()
    return this.derived.requestsById.get(requestId)
  }

  touched(threadId: string): void {
    this.requestRows([threadId])
    this.requestInteractions(threadId, false)
  }

  connectEvents(events: PluginEvents): void {
    connectLifecycle(events, {
      interactionPending: (thread, interaction) => this.onInteractionPending(thread, interaction),
      created: (thread) => this.onCreated(thread),
      active: (thread) => this.onActive(thread),
      idle: (thread, text) => this.onIdle(thread, text),
      failed: (thread, error) => this.onFailed(thread, error),
      turnFailed: (info) => this.onTurnFailed(info),
      removed: (thread) => this.onRemoved(thread),
      unarchived: (thread) => this.onUnarchived(thread),
      read: (thread) => this.onRead(thread),
      events: (thread) => this.onEvents(thread),
      parentChanged: (thread) => this.onTouchedThread(thread),
      cancelled: (thread) => this.onTouchedThread(thread),
      queue: (threadId, delta) => this.onQueue(threadId, delta),
    })
  }

  async run(signal: AbortSignal): Promise<void> {
    const { offs, live } = subscribeRealtime(
      this.sdk,
      { threadChanged: (m) => this.handleThreadChanged(m), connection: (m) => this.handleConnection(m) },
      this.log,
    )
    this.realtimeLive = live
    try {
      let backoff = 1_000
      while (!signal.aborted && !this.disposed) {
        try {
          await this.sweep('start')
          break
        } catch (error) {
          this.log.warn(`model: initial sweep failed: ${errorText(error)}; retrying in ${backoff} ms`)
          await sleep(backoff, signal)
          backoff = Math.min(backoff * 2, 30_000)
        }
      }
      while (!signal.aborted && !this.disposed) {
        await sleep(SWEEP_INTERVAL_MS, signal)
        if (signal.aborted || this.disposed) break
        await this.sweep('interval').catch((error: unknown) => this.log.warn(`model: periodic sweep failed: ${errorText(error)}`))
      }
    } finally {
      for (const off of offs) safeOff(off)
    }
  }

  counters(): ModelCounters {
    const budget = this.budget.counters()
    const d = this.derived
    return {
      ready: this.initialSweepDone,
      rev: this.rev_,
      families: d?.families.length ?? 0,
      requests: d?.requests.length ?? 0,
      threads: this.store.rows.size,
      sweeps: this.stats.sweeps,
      lastSweepAt: this.stats.lastSweepAt,
      lastSweepError: this.stats.lastSweepError,
      eventsPerSec: this.eventRate.perSec(),
      detailReadsPerSec: round2(budget.readsPerSec),
      detailReadsQueued: budget.queued,
      detailReadsDropped: budget.dropped,
      patchesPerSec: this.patchRate.perSec(),
      realtimeLive: this.realtimeLive,
      threadChanges: { ...this.threadChanges },
    }
  }

  dispose(): void {
    this.disposed = true
    for (const handle of [this.flushTimer, this.refetchTimer, this.quietTimer, this.sweepSoonTimer, this.decayTimer]) {
      if (handle !== null) this.timers.clearTimeout(handle)
    }
    for (const handle of this.nowRetry.values()) this.timers.clearTimeout(handle)
    for (const check of this.failureChecks.values()) this.timers.clearTimeout(check.timer)
    this.nowRetry.clear()
    this.failureChecks.clear()
    this.budget.dispose()
    this.detail.dispose()
    this.engine.dispose()
    this.settle.dispose()
    this.stall.dispose()
    this.interactionsThrottle.dispose()
    this.patchListeners.clear()
    this.transientListeners.clear()
  }

  // =============================================================================================================
  // Extras beyond the seam (for WP-2's intents / CLI; see the report's seam change requests)

  /** Meters from src/usage (provider-usage-local); null = plugin missing or meters off. */
  setUsage(usage: Meter[] | null): void {
    this.usage = usage
    this.markDirty()
  }

  /** The stored bb interaction behind a request (grants are rebuilt from it, never from helper input). */
  interaction(requestId: string): PendingInteraction | undefined {
    return this.store.interactions.get(requestId)?.raw
  }

  /** What the rules know about one thread. */
  thread(threadId: string): { state: ThreadState; displayStatus: string; rootId: string; depth: number; unread: boolean } | undefined {
    const row = this.store.rows.get(threadId)
    if (row === undefined) return undefined
    const d = this.current()
    return {
      state: d.states.get(threadId) ?? 'idle',
      displayStatus: row.runtime.displayStatus,
      rootId: d.tree.rootOf.get(threadId) ?? threadId,
      depth: d.tree.depthOf.get(threadId) ?? 0,
      unread: isUnread(row),
    }
  }

  /** Every visible thread of a family (root first), with depth and state — e.g. stop deepest first. */
  familyThreads(rootId: string): Array<{ id: string; depth: number; state: ThreadState; displayStatus: string }> {
    const d = this.current()
    const ids = [rootId, ...(d.tree.membersOf.get(rootId) ?? [])]
    return ids.flatMap((id) => {
      const row = this.store.rows.get(id)
      return row === undefined
        ? []
        : [{ id, depth: d.tree.depthOf.get(id) ?? 0, state: d.states.get(id) ?? 'idle', displayStatus: row.runtime.displayStatus }]
    })
  }

  /** Engine / settle / budget statistics for `status --json` and tests. */
  diagnostics() {
    return {
      budget: this.budget.counters(),
      transients: { ...this.engine.stats },
      settle: { ...this.settle.stats },
      rowReads: this.stats.rowReads,
      flushes: this.stats.flushes,
      events: this.eventRate.total,
      patches: this.patchRate.total,
      viewport: [...this.detail.threads],
      baseline: this.baseline,
    }
  }

  // =============================================================================================================
  // Derivation and patches

  private current(): Derived {
    if (this.derived === null) {
      this.derived = this.compute()
      if (this.published === null) this.published = this.fingerprint(this.derived)
    }
    return this.derived
  }

  private compute(): Derived {
    const now = this.timers.now()
    return derive({
      store: this.store,
      config: this.config,
      now,
      startedAt: this.startedAt,
      runStart: this.runStart,
      usage: this.usage,
      quiet: this.quietActive(now),
      pinned: this.session.pinned,
      presenting: this.session.presenting,
      quietUntil: this.session.quietUntil,
    })
  }

  private markDirty(): void {
    if (this.disposed) return
    this.dirty = true
    if (this.flushTimer !== null) return
    const now = this.timers.now()
    const wait = Math.max(FLUSH_GATHER_MS, this.lastFlushAt + PATCH_FLUSH_MS - now)
    this.flushTimer = this.timers.setTimeout(() => {
      this.flushTimer = null
      this.flush()
    }, wait)
  }

  /** Re-derives, emits one patch with what changed, announces fresh requests and steers detail reads. */
  flush(): void {
    if (this.disposed) return
    if (this.flushTimer !== null) {
      this.timers.clearTimeout(this.flushTimer)
      this.flushTimer = null
    }
    this.dirty = false
    this.lastFlushAt = this.timers.now()
    this.stats.flushes += 1
    const next = this.compute()
    this.derived = next
    this.trackRuns(next)
    const previous = this.published
    const fingerprint = this.fingerprint(next)
    this.published = fingerprint
    if (previous !== null) {
      const ops = this.diff(previous, fingerprint, next)
      // the contract caps a patch at 200 ops; a larger change goes out as consecutive patches (never truncated)
      for (let i = 0; i < ops.length; i += MAX_PATCH_OPS) {
        this.rev_ += 1
        this.patchRate.mark()
        const patch: Patch = { type: 'patch', rev: this.rev_, ops: ops.slice(i, i + MAX_PATCH_OPS) }
        for (const listener of this.patchListeners) this.safely(() => listener(patch))
      }
    }
    this.announceFresh(next)
    this.applyViewport()
    this.stall.update([...this.store.rows.values()].some((row) => row.runtime.displayStatus === 'active'))
    this.armDecayTimer(next)
  }

  /** The left ear shows unread done families only for `doneDecayMin`: re-derive when the next one ages out. */
  private armDecayTimer(d: Derived): void {
    const now = this.timers.now()
    const decayMs = this.config.doneDecayMin * 60_000
    let next = Number.POSITIVE_INFINITY
    for (const family of d.info.values()) {
      if (family.lane !== 'done') continue
      const at = Date.parse(family.family.since) + decayMs
      if (at > now && at < next) next = at
    }
    if (next === this.decayAt && (this.decayTimer !== null || next === Number.POSITIVE_INFINITY)) return
    if (this.decayTimer !== null) this.timers.clearTimeout(this.decayTimer)
    this.decayTimer = null
    this.decayAt = next
    if (next === Number.POSITIVE_INFINITY) return
    this.decayTimer = this.timers.setTimeout(() => {
      this.decayTimer = null
      this.decayAt = Number.POSITIVE_INFINITY
      this.markDirty()
    }, next - now + 5)
  }

  private trackRuns(d: Derived): void {
    for (const [id, family] of d.info) {
      if (family.live) {
        if (!this.wasLive.has(id)) {
          this.wasLive.add(id)
          this.runStart.set(id, family.liveSince)
        }
      } else this.wasLive.delete(id)
    }
    for (const id of this.runStart.keys()) if (!d.info.has(id)) this.runStart.delete(id)
  }

  private fingerprint(d: Derived): Published {
    return {
      families: new Map(d.families.map((f) => [f.id, hash32(JSON.stringify(f))])),
      order: d.families.map((f) => f.id).join('\n'),
      requests: hash32(JSON.stringify(d.requests)),
      ears: hash32(JSON.stringify(d.ears)),
      counts: hash32(JSON.stringify(d.counts)),
      usage: hash32(JSON.stringify(this.config.meters ? this.usage : null)),
      hygiene: hash32(JSON.stringify(d.hygiene)),
      state: hash32(JSON.stringify(this.sessionState())),
    }
  }

  private diff(prev: Published, next: Published, d: Derived): PatchOp[] {
    const ops: PatchOp[] = []
    for (const family of d.families) {
      if (prev.families.get(family.id) !== next.families.get(family.id)) ops.push({ op: 'family', family })
    }
    for (const id of prev.families.keys()) if (!next.families.has(id)) ops.push({ op: 'familyRemove', id })
    if (prev.order !== next.order) ops.push({ op: 'order', ids: d.families.map((f) => f.id) })
    if (prev.requests !== next.requests) ops.push({ op: 'requests', requests: d.requests })
    if (prev.ears !== next.ears) ops.push({ op: 'ears', ears: d.ears })
    if (prev.counts !== next.counts) ops.push({ op: 'counts', counts: d.counts })
    if (prev.usage !== next.usage) ops.push({ op: 'usage', usage: this.config.meters ? this.usage : null })
    if (prev.hygiene !== next.hygiene) ops.push({ op: 'hygiene', hygiene: d.hygiene })
    if (prev.state !== next.state) ops.push({ op: 'state', state: this.sessionState() })
    return ops
  }

  private sessionState(): SessionState {
    const now = this.timers.now()
    return {
      quietUntil: this.quietActive(now) ? this.session.quietUntil : null,
      presenting: this.session.presenting,
      pinned: this.session.pinned,
      lang: this.config.lang,
      settings: this.config.helper,
    }
  }

  private safely(run: () => void): void {
    try {
      run()
    } catch (error) {
      this.log.warn(`model: listener failed: ${errorText(error)}`)
    }
  }

  private emitTransient(transient: Transient): void {
    for (const listener of this.transientListeners) this.safely(() => listener(transient))
  }

  // =============================================================================================================
  // Quiet / presenting / away

  private quietActive(now: number): boolean {
    const until = this.session.quietUntil === null ? Number.NaN : Date.parse(this.session.quietUntil)
    return Number.isFinite(until) && until > now
  }

  private mutes(): Mutes {
    return { quiet: this.quietActive(this.timers.now()), presenting: this.session.presenting, away: this.presence.away }
  }

  private armQuietTimer(): void {
    if (this.quietTimer !== null) this.timers.clearTimeout(this.quietTimer)
    this.quietTimer = null
    const until = this.session.quietUntil === null ? Number.NaN : Date.parse(this.session.quietUntil)
    const wait = until - this.timers.now()
    if (!Number.isFinite(wait) || wait <= 0) return
    // long waits are re-armed in steps (timers drift; a 9 h quiet survives sleep)
    this.quietTimer = this.timers.setTimeout(() => {
      this.quietTimer = null
      if (this.quietActive(this.timers.now())) this.armQuietTimer()
      else {
        this.engine.setMutes(this.mutes())
        this.markDirty()
      }
    }, Math.min(wait + 5, 15 * 60_000))
  }

  // =============================================================================================================
  // Transients: fresh requests, failures, completions

  private requestPending(requestId: string): boolean {
    return this.store.interactions.get(requestId)?.raw.status === 'pending'
  }

  /** A request discovered live (not by a sweep): it goes through the alert gate once normalised. */
  private noteRequest(id: string, live: boolean): void {
    if (live && !this.baseline) this.freshRequests.set(id, this.timers.now())
    else this.engine.requestKnown(id)
  }

  private announceFresh(d: Derived): void {
    const now = this.timers.now()
    for (const [id, at] of this.freshRequests) {
      const request = d.requestsById.get(id)
      if (request === undefined) {
        // not normalised yet (its row is still being read) — give it 10 s, then forget it
        if (!this.store.interactions.has(id) || now - at > 10_000) this.freshRequests.delete(id)
        continue
      }
      this.freshRequests.delete(id)
      this.engine.requestArrived({
        id,
        threadId: request.threadId,
        familyId: request.familyId,
        kind: request.kind,
        child: request.threadId !== request.familyId,
        createdAt: Date.parse(request.createdAt),
      })
    }
  }

  private failureStands(candidate: FailureCandidate): boolean {
    const d = this.current()
    if (candidate.quiet) return d.states.get(candidate.threadId) === 'failed'
    return d.info.get(candidate.familyId)?.state === 'failed'
  }

  /** thread.failed / settled{failed} / turn.failed: re-check after 1.5 s, then decide (SPEC §10.4 «Failure»). */
  private scheduleFailureCheck(threadId: string, info: TurnFailedInfo | null): void {
    if (this.baseline) return
    const existing = this.failureChecks.get(threadId)
    if (existing !== undefined) {
      if (info !== null) existing.info = info
      return
    }
    const timer = this.timers.setTimeout(() => void this.checkFailure(threadId), FAILURE_CHECK_MS)
    this.failureChecks.set(threadId, { timer, info })
  }

  private async checkFailure(threadId: string): Promise<void> {
    const check = this.failureChecks.get(threadId)
    this.failureChecks.delete(threadId)
    if (this.disposed || check === undefined) return
    const detail = await this.budget.run(`get:${threadId}`, 0, (signal) => this.sdk.threads.get({ threadId, signal }))
    if (this.disposed) return
    if (detail !== undefined) {
      this.store.retryQueued.set(threadId, detail.failedTurn?.retryQueued === true)
      this.store.patchFromResponse(detail)
      const failed = detail.status === 'error' || detail.runtime.displayStatus === 'error'
      if (!failed || detail.failedTurn?.retryQueued === true || !isUnread(detail)) {
        this.markDirty()
        return
      }
    }
    this.derived = this.compute()
    const d = this.derived
    const rootId = d.tree.rootOf.get(threadId)
    const row = this.store.rows.get(threadId)
    if (rootId === undefined || row === undefined) return
    const family = d.info.get(rootId)
    const rateLimited = this.store.failures.get(threadId)?.rateLimit != null
    const key = `${threadId}:${row.statusChangedAt}`
    if (rootId === threadId) {
      if (family?.state === 'failed') {
        this.engine.failure({ familyId: rootId, threadId, key, rateLimited, quiet: false })
      }
      return
    }
    // a child: silent (coral segment), unless every child failed while the root is idle, or the setting asks
    if (this.config.children === 'none') return
    if (family?.state === 'failed') {
      this.engine.failure({ familyId: rootId, threadId, key: `${rootId}:children:${key}`, rateLimited, quiet: false })
    } else if (this.config.children === 'blockersFailures' && d.states.get(threadId) === 'failed') {
      this.engine.failure({ familyId: rootId, threadId, key, rateLimited, quiet: true })
    }
  }

  /** In memory: the root idle and unread, nothing in the family live, queued, waiting or busy in the background. */
  private looksSettled(rootId: string): boolean {
    const root = this.store.rows.get(rootId)
    if (root === undefined || root.runtime.displayStatus !== 'idle' || root.status === 'error' || !isUnread(root)) return false
    const d = this.compute()
    this.derived = d
    if (d.tree.rootOf.get(rootId) !== rootId) return false
    for (const id of [rootId, ...(d.tree.membersOf.get(rootId) ?? [])]) {
      const row = this.store.rows.get(id)
      if (row === undefined) continue
      const display = row.runtime.displayStatus
      if (display !== 'idle' && display !== 'error') return false
      if (row.queuedWork === 'waiting' || hasActivity(row)) return false
      if (this.store.interactionsOf(id).length > 0) return false
    }
    return true
  }

  /** bb confirms the settle: descendants incl. hidden, fresh rows; any failure / timeout → unknown (silent). */
  private async verifySettled(rootId: string): Promise<{ verdict: Verdict; key: string | null }> {
    const descendants = await this.budget.run(`desc:${rootId}`, 0, (signal) =>
      this.sdk.threads.experimental_listDescendants({ threadIds: [rootId], includeHidden: true, signal }),
    )
    if (descendants === undefined) return { verdict: 'unknown', key: null }
    const memberIds = descendants.threads.find((t) => t.threadId === rootId)?.descendantIds ?? []
    const ids = [rootId, ...memberIds].slice(0, PAGE)
    const rows = await this.budget.run(`settle-rows:${rootId}`, 0, (signal) =>
      this.sdk.threads.list({ threadIds: ids, limit: ids.length, includeHidden: true, signal }),
    )
    if (rows === undefined) return { verdict: 'unknown', key: null }
    this.stats.rowReads += 1
    for (const row of rows) if (row.visibility === 'visible') this.store.applyRow(row)
    const root = rows.find((row) => row.id === rootId)
    const verdict = settleVerdict(rootId, memberIds, rows as SettleRow[])
    this.markDirty()
    return { verdict, key: root === undefined ? null : `${rootId}:${root.statusChangedAt}` }
  }

  private async announceCompletion(rootId: string, key: string): Promise<void> {
    const root = this.store.rows.get(rootId)
    if (root === undefined || this.disposed) return
    let text = this.store.assistant.get(rootId)
    if (text === undefined || text.key !== root.latestAttentionAt) {
      const output = await this.budget.run(`result:${rootId}`, 1, (signal) => this.sdk.threads.output({ threadId: rootId, signal }))
      if (output !== undefined) {
        text = { key: root.latestAttentionAt, text: output.output }
        this.store.assistant.set(rootId, text)
      }
    }
    if (this.disposed) return
    this.derived = this.compute()
    const family = this.derived.info.get(rootId)
    if (family === undefined || family.state !== 'done') return
    const result = family.family.result ?? extractResult(text?.text ?? null, { durationMs: null, children: null })
    this.engine.completion({ familyId: rootId, title: family.family.title, result }, key)
    this.markDirty()
  }

  // =============================================================================================================
  // Realtime feed

  handleThreadChanged(message: ThreadChangedMessage): void {
    if (this.disposed) return
    this.threadChanges.total++
    if (message.metadata?.statusChange) this.threadChanges.statusChange++
    if (message.metadata?.eventTypes?.length) this.threadChanges.eventTypes++
    this.eventRate.mark()
    const id = message.id
    if (id === undefined) {
      this.sweepSoon()
      return
    }
    const changes = new Set(message.changes)
    if (changes.has('thread-deleted')) {
      this.store.touch(id)
      this.store.remove(id, true)
      this.markDirty()
      return
    }
    const status = message.metadata?.statusChange
    let needRow = false
    for (const change of changes) if (ROW_TYPES.has(change) && change !== 'status-changed') needRow = true
    // a status change without the inline delta needs the row
    if (changes.has('status-changed') && status === undefined) needRow = true
    if (this.store.isAbsent(id) && !needRow) return // hidden-worker / archived chatter
    if (status !== undefined) {
      this.store.touch(id)
      const before = this.store.rows.get(id)?.runtime.displayStatus
      if (!this.store.patchStatus(id, status)) needRow = true
      const after = this.store.rows.get(id)
      if (before !== undefined && after !== undefined && after.runtime.displayStatus !== before) {
        this.displayMoved(id, before, after.runtime.displayStatus, after.status)
      }
    }
    const pending = message.metadata?.hasPendingInteraction
    if (pending !== undefined) {
      const row = this.store.rows.get(id)
      if (row !== undefined && row.hasPendingInteraction !== pending) {
        this.store.touch(id)
        this.store.rows.set(id, { ...row, hasPendingInteraction: pending })
        this.requestInteractions(id, true)
      }
    }
    if (needRow) this.store.touch(id)
    if (changes.has('interactions-changed')) this.requestInteractions(id, true)
    let items = false
    for (const type of message.metadata?.eventTypes ?? []) {
      if (ITEM_EVENTS.has(type)) items = true
      else if (CONTEXT_EVENTS.has(type)) {
        this.staleContext.add(id)
        this.detail.trigger('context', id)
      } else if (type === 'turn/started') {
        this.staleModel.add(id)
        this.detail.trigger('model', id)
      }
    }
    if (items) this.itemsMoved(id)
    if (message.metadata?.backgroundActivityChanged === true) {
      this.staleBackground.add(id)
      this.detail.trigger('background', id)
      needRow = true
    }
    if (needRow || !this.store.rows.has(id)) this.requestRows([id])
    this.markDirty()
  }

  handleConnection(message: RealtimeConnectionMessage): void {
    if (this.disposed) return
    this.realtimeLive = message.state === 'connected' || (this.realtimeLive && message.state === 'connecting')
    if (message.state === 'connected' && message.reconnected) this.sweepSoon()
  }

  /**
   * A realtime status delta moved a thread. Going active cancels a pending settle of its family; going idle is the
   * same fact as `thread.idle` (the settle check is idempotent per settle key, so both arriving is harmless); going
   * to error is the same as `thread.failed` (the failure check de-duplicates per thread).
   */
  private displayMoved(threadId: string, before: string, after: string, status: string): void {
    if (after === 'active' || after === 'starting') {
      this.cancelSettleFor(threadId)
      return
    }
    if (this.baseline) return
    if (after === 'idle' && status !== 'error' && before !== 'error') {
      this.settle.completed(this.current().tree.rootOf.get(threadId) ?? threadId)
    } else if (after === 'error') {
      this.scheduleFailureCheck(threadId, null)
    }
  }

  private itemsMoved(threadId: string): void {
    const now = this.timers.now()
    if ((this.store.lastItemAt.get(threadId) ?? 0) < now) this.store.lastItemAt.set(threadId, now)
    this.staleNow.add(threadId)
    this.detail.trigger('now', threadId)
  }

  private cancelSettleFor(threadId: string): void {
    const rootId = this.current().tree.rootOf.get(threadId) ?? threadId
    this.settle.cancel(rootId)
  }

  // =============================================================================================================
  // Lifecycle events

  private visible(thread: ThreadResponse): boolean {
    return thread.visibility !== 'hidden'
  }

  private lifecycle(thread: ThreadResponse): void {
    this.eventRate.mark()
    this.store.touch(thread.id)
    this.store.patchFromResponse(thread)
    // the ThreadResponse carries no activity / queuedWork / hasPendingInteraction: re-read the row (batched)
    this.requestRows([thread.id])
  }

  private onInteractionPending(thread: ThreadResponse, interaction: PendingInteraction): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    if (interaction.status !== 'pending') return
    const known = this.store.interactions.has(interaction.id)
    this.store.setInteraction(interaction)
    const row = this.store.rows.get(thread.id)
    if (row !== undefined && !row.hasPendingInteraction) this.store.rows.set(thread.id, { ...row, hasPendingInteraction: true })
    if (!known) {
      this.noteRequest(interaction.id, true)
      if (fileChangeItemId(interaction) !== null) this.detail.trigger('files', thread.id, true)
    }
    this.markDirty()
  }

  private onCreated(thread: ThreadResponse): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    if (thread.parentThreadId !== null) this.cancelSettleFor(thread.parentThreadId)
    this.markDirty()
  }

  private onActive(thread: ThreadResponse): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    this.cancelSettleFor(thread.id)
    this.markDirty()
  }

  private onIdle(thread: ThreadResponse, text: string | null): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    this.store.lastSettle.set(thread.id, { outcome: 'completed', at: this.timers.now() })
    if (text !== null || !this.store.assistant.has(thread.id)) {
      this.store.assistant.set(thread.id, { key: thread.latestAttentionAt, text })
    }
    this.staleNow.delete(thread.id)
    this.store.now.delete(thread.id)
    this.markDirty()
    if (this.baseline) return
    const rootId = this.current().tree.rootOf.get(thread.id) ?? thread.id
    this.settle.completed(rootId)
  }

  private onFailed(thread: ThreadResponse, error: string | null): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    this.store.lastSettle.set(thread.id, { outcome: 'failed', at: this.timers.now() })
    this.store.retryQueued.delete(thread.id) // a new failure supersedes an earlier queued retry (re-read in the check)
    const previous = this.store.failures.get(thread.id)
    this.store.failures.set(thread.id, {
      text: error === null ? (previous?.text ?? '') : oneLine(error).slice(0, 4_000),
      rateLimit: previous?.rateLimit ?? rateLimitFromText(error, providerLabel(thread.providerId, this.store.providers)),
      at: this.timers.now(),
    })
    this.store.now.delete(thread.id)
    this.markDirty()
    this.scheduleFailureCheck(thread.id, null)
  }

  private onTurnFailed(info: TurnFailedInfo): void {
    if (this.disposed) return
    this.eventRate.mark()
    const row = this.store.rows.get(info.threadId)
    const provider = providerLabel(info.rateLimits?.providerId ?? row?.providerId ?? '', this.store.providers)
    const limited = info.category === 'rate-limit' || info.rateLimits?.status === 'blocked'
    const previous = this.store.failures.get(info.threadId)
    let rateLimit = previous?.rateLimit ?? null
    if (limited) {
      const resets = (info.rateLimits?.windows ?? [])
        .filter((w) => w.resetsAtMs !== null && (w.status === 'blocked' || info.rateLimits?.status === 'blocked'))
        .map((w) => w.resetsAtMs as number)
      const resetsAt = resets.length > 0 ? iso(Math.min(...resets)) : null
      rateLimit = { provider, resetsAt }
    }
    this.store.failures.set(info.threadId, {
      text: previous?.text || (info.category ?? ''),
      rateLimit,
      at: previous?.at ?? this.timers.now(),
    })
    if (row === undefined) this.requestRows([info.threadId])
    this.markDirty()
    this.scheduleFailureCheck(info.threadId, info)
  }

  private onRemoved(thread: ThreadResponse): void {
    if (this.disposed) return
    this.eventRate.mark()
    this.store.touch(thread.id)
    this.store.remove(thread.id, true)
    this.markDirty()
  }

  private onUnarchived(thread: ThreadResponse): void {
    if (this.disposed) return
    this.eventRate.mark()
    this.store.restore(thread.id)
    this.store.touch(thread.id)
    this.requestRows([thread.id])
  }

  private onRead(thread: ThreadResponse): void {
    if (this.disposed || !this.visible(thread)) return
    this.noteRead(thread.id, this.timers.now())
    this.lifecycle(thread)
    this.markDirty()
  }

  /**
   * The user looked at a thread (experimental_thread.read, or a re-read row whose lastReadAt moved): the read gate
   * drops alerts / failures of that thread that are still gating, and a pending settle of a root is cancelled.
   */
  private noteRead(threadId: string, at: number): void {
    const previous = this.store.readAt.get(threadId) ?? Number.NEGATIVE_INFINITY
    if (at > previous) this.store.readAt.set(threadId, at)
    this.settle.cancel(threadId)
  }

  private onEvents(thread: ThreadResponse): void {
    if (this.disposed || !this.visible(thread)) return
    this.eventRate.mark()
    if (!this.store.rows.has(thread.id)) return
    this.itemsMoved(thread.id)
    this.markDirty()
  }

  private onTouchedThread(thread: ThreadResponse): void {
    if (this.disposed || !this.visible(thread)) return
    this.lifecycle(thread)
    this.markDirty()
  }

  private onQueue(threadId: string, delta: number): void {
    if (this.disposed) return
    this.eventRate.mark()
    const count = Math.max(0, (this.store.queuedMessages.get(threadId) ?? 0) + delta)
    this.store.queuedMessages.set(threadId, count)
    if (this.store.rows.has(threadId)) this.requestRows([threadId])
    this.markDirty()
  }

  // =============================================================================================================
  // Sweeps, row re-reads, interactions

  /** Full read (single-flight). Everything a sweep finds is a quiet baseline: no transients. */
  sweep(reason: string): Promise<void> {
    if (this.sweepPromise !== null) {
      this.sweepAgain = true
      return this.sweepPromise
    }
    this.sweepPromise = (async () => {
      try {
        do {
          this.sweepAgain = false
          await this.sweepOnce(reason)
        } while (this.sweepAgain && !this.disposed)
      } finally {
        this.sweepPromise = null
      }
    })()
    return this.sweepPromise
  }

  private async sweepOnce(reason: string): Promise<void> {
    const started = this.timers.now()
    const seqAtStart = this.store.sequence
    try {
      const [rows] = await Promise.all([listAllRows(this.sdk), readNames(this.sdk, this.store, this.log)])
      if (this.disposed) return
      this.stats.rowReads += Math.max(1, Math.ceil(rows.length / PAGE))
      const result = applySweep(this.store, rows, seqAtStart)
      for (let i = 0; i < result.missing.length; i += PAGE) await this.readRows(result.missing.slice(i, i + PAGE))
      // start / reconnect sweeps are a quiet baseline; the 5-min safety-net sweep alerts a request events missed
      const live = reason === 'interval'
      await Promise.all(result.pending.map((id) => this.fetchInteractions(id, live)))
      for (const id of result.cleared) if (!result.pending.includes(id)) this.store.replaceInteractions(id, [])
      this.stats.sweeps += 1
      this.stats.lastSweepAt = this.timers.now()
      this.stats.lastSweepError = null
      this.pruneCaches()
      this.debug(`model: sweep (${reason}): ${rows.length} threads in ${this.timers.now() - started} ms`)
      if (!this.initialSweepDone) {
        this.initialSweepDone = true
        this.flush()
        this.baseline = false
        this.resolveReady()
      } else this.flush()
    } catch (error) {
      this.stats.lastSweepError = errorText(error)
      throw error
    }
  }

  /** Per-thread memory of threads that left the model (archived, deleted, hidden) is dropped after each sweep. */
  private pruneCaches(): void {
    const known = (id: string) => this.store.rows.has(id)
    for (const set of [this.staleNow, this.staleContext, this.staleBackground, this.staleModel]) {
      for (const id of set) if (!known(id)) set.delete(id)
    }
    for (const id of this.nowCandidates.keys()) if (!known(id)) this.nowCandidates.delete(id)
    for (const [id, handle] of this.nowRetry) {
      if (known(id)) continue
      this.timers.clearTimeout(handle)
      this.nowRetry.delete(id)
    }
    if (this.attempted.size > 2_000) {
      for (const key of this.attempted) {
        this.attempted.delete(key)
        if (this.attempted.size <= 1_000) break
      }
    }
  }

  private sweepSoon(): void {
    if (this.sweepSoonTimer !== null || this.disposed) return
    this.sweepSoonTimer = this.timers.setTimeout(() => {
      this.sweepSoonTimer = null
      this.sweep('resync').catch((error: unknown) => this.log.warn(`model: resync sweep failed: ${errorText(error)}`))
    }, 1_000)
  }

  private requestRows(ids: readonly string[]): void {
    if (this.disposed) return
    for (const id of ids) this.pendingRows.add(id)
    if (this.refetchTimer !== null || this.pendingRows.size === 0) return
    this.refetchTimer = this.timers.setTimeout(() => {
      this.refetchTimer = null
      const batch = [...this.pendingRows].slice(0, PAGE)
      for (const id of batch) this.pendingRows.delete(id)
      if (this.pendingRows.size > 0) this.requestRows([])
      this.readRows(batch).catch((error: unknown) => this.debug(`model: row re-read failed: ${errorText(error)}`))
    }, ROW_REFETCH_MS)
  }

  /** Re-reads rows by id and applies them; ids bb no longer lists (archived, deleted, hidden) leave the model. */
  private async readRows(ids: readonly string[]): Promise<void> {
    if (ids.length === 0 || this.disposed) return
    const unique = [...new Set(ids)].slice(0, PAGE)
    const seqAtStart = this.store.sequence
    const rows = await this.sdk.threads.list({ threadIds: unique, limit: unique.length, archived: false })
    this.stats.rowReads += 1
    if (this.disposed) return
    const found = new Set<string>()
    for (const row of rows) {
      found.add(row.id)
      // archived / deleted while this read was in flight: the stale row must not resurrect it
      if (this.store.isAbsent(row.id) && this.store.touchedSince(row.id, seqAtStart)) continue
      const before = this.store.rows.get(row.id)
      this.store.applyRow(row)
      if (before !== undefined && row.lastReadAt !== null && row.lastReadAt > (before.lastReadAt ?? Number.NEGATIVE_INFINITY)) {
        this.noteRead(row.id, row.lastReadAt)
      }
      const known = this.store.interactionsOf(row.id).length > 0
      if (row.hasPendingInteraction && !known) this.requestInteractions(row.id, true)
      if (!row.hasPendingInteraction && (before?.hasPendingInteraction === true || known)) this.requestInteractions(row.id, true)
      if (before !== undefined && hasActivity(before) !== hasActivity(row)) {
        this.staleBackground.add(row.id)
        this.detail.trigger('background', row.id)
      }
    }
    for (const id of unique) if (!found.has(id) && !this.store.touchedSince(id, seqAtStart)) this.store.markAbsent(id)
    this.markDirty()
  }

  private requestInteractions(threadId: string, live: boolean): void {
    this.interactionsThrottle.request(`interactions:${threadId}`, INTERACTIONS_SPACING_MS, () => this.fetchInteractions(threadId, live))
  }

  private async fetchInteractions(threadId: string, live: boolean): Promise<void> {
    const list = await this.budget.run(`interactions:${threadId}`, 0, (signal) =>
      this.sdk.threads.interactions.list({ threadId, signal }),
    )
    if (list === undefined || this.disposed) return
    const before = new Set(this.store.interactionsOf(threadId).map((e) => e.raw.id))
    this.store.replaceInteractions(threadId, list)
    for (const raw of list) {
      if (raw.status !== 'pending' || raw.threadId !== threadId || before.has(raw.id)) continue
      this.noteRequest(raw.id, live)
      if (fileChangeItemId(raw) !== null && live) this.detail.trigger('files', threadId, true)
    }
    this.markDirty()
  }

  // =============================================================================================================
  // Viewport-driven detail reads (SPEC §10.5)

  private applyViewport(): void {
    if (this.disposed) return
    const d = this.current()
    const threads = viewportThreads({
      viewport: this.viewport,
      families: d.families
        .filter((f) => f.lane !== 'idle')
        .map((f) => ({ id: f.id, live: d.info.get(f.id)?.live === true, memberIds: d.info.get(f.id)?.notableIds ?? [] })),
      requestThread: (requestId) => d.requestsById.get(requestId)?.threadId,
    })
    this.detail.setViewport(threads)
    this.detail.refresh()
  }

  private wants(kind: DetailKind, threadId: string): boolean {
    const row = this.store.rows.get(threadId)
    if (row === undefined) return false
    switch (kind) {
      case 'now':
        return row.runtime.displayStatus === 'active' && (this.staleNow.has(threadId) || !this.store.now.has(threadId))
      case 'context':
        return this.staleContext.has(threadId) || (!this.store.context.has(threadId) && row.runtime.displayStatus === 'active')
      case 'background':
        return (
          (row.activity.activeWorkflowCount > 0 || row.activity.activeBackgroundCommandCount > 0) &&
          (this.staleBackground.has(threadId) || !this.store.workflowName.has(threadId))
        )
      case 'model':
        return this.staleModel.has(threadId) || !this.store.models.has(threadId)
      case 'result': {
        const d = this.derived
        if (d?.info.get(threadId)?.state !== 'done') return false
        const text = this.store.assistant.get(threadId)
        return (text === undefined || text.key !== row.latestAttentionAt) && !this.attempted.has(`result:${threadId}:${row.latestAttentionAt}`)
      }
      case 'error': {
        if (this.derived?.states.get(threadId) !== 'failed') return false
        const info = this.store.failures.get(threadId)
        return (info === undefined || info.text === '') && !this.attempted.has(`error:${threadId}:${row.statusChangedAt}`)
      }
      case 'files':
        return this.store.interactionsOf(threadId).some((e) => e.files === null && fileChangeItemId(e.raw) !== null)
    }
  }

  private async readDetail(kind: DetailKind, threadId: string, signal: AbortSignal): Promise<void> {
    const row = this.store.rows.get(threadId)
    if (row === undefined) return
    switch (kind) {
      case 'now': {
        this.staleNow.delete(threadId)
        const events = await this.sdk.threads.events.list({
          threadId,
          order: 'desc',
          limit: 6,
          types: ['item/started', 'item/completed'],
          signal,
        })
        if (!this.store.rows.has(threadId)) return
        const candidate = currentItem(events as unknown as ItemEventLike[])
        if (candidate?.lastItemAt != null && candidate.lastItemAt > (this.store.lastItemAt.get(threadId) ?? 0)) {
          this.store.lastItemAt.set(threadId, candidate.lastItemAt)
        }
        this.nowCandidates.set(threadId, candidate)
        this.offerNow(threadId)
        return
      }
      case 'context': {
        this.staleContext.delete(threadId)
        const result = await this.sdk.threads.context({ threadId, signal })
        const usage = result.usage
        const percent =
          usage === null || usage === undefined || !(usage.modelContextWindow > 0)
            ? null
            : Math.max(0, Math.min(100, Math.round((usage.usedTokens / usage.modelContextWindow) * 100)))
        if (this.store.context.get(threadId) !== percent || !this.store.context.has(threadId)) {
          this.store.context.set(threadId, percent)
          this.markDirty()
        }
        return
      }
      case 'background': {
        this.staleBackground.delete(threadId)
        const result = await this.sdk.threads.experimental_backgroundTasks.list({ threadId, signal })
        const running = result.backgroundTasks.filter((t) => t.taskStatus === 'running' || t.taskStatus === 'pending')
        const workflow = running.find((t) => t.taskType === 'local_workflow')?.description ?? null
        const command = running.find((t) => t.taskType !== 'local_workflow')?.description ?? null
        this.store.workflowName.set(threadId, workflow === null ? null : oneLine(workflow))
        this.store.backgroundText.set(threadId, command === null ? null : oneLine(command))
        this.markDirty()
        return
      }
      case 'model': {
        this.staleModel.delete(threadId)
        const options = await this.sdk.threads.defaultExecutionOptions({ threadId, signal })
        const model = options?.model ?? null
        const level = (options as { reasoningLevel?: string | null } | null)?.reasoningLevel ?? null
        const label = model === null ? null : level === null || level === '' || level === 'default' ? model : `${model} ${level}`
        if (this.store.models.get(threadId) !== label || !this.store.models.has(threadId)) {
          this.store.models.set(threadId, label === null ? null : label.slice(0, 200))
          this.markDirty()
        }
        return
      }
      case 'result': {
        const key = row.latestAttentionAt
        this.attempted.add(`result:${threadId}:${key}`)
        const output = await this.sdk.threads.output({ threadId, signal })
        this.store.assistant.set(threadId, { key, text: output.output })
        this.markDirty()
        return
      }
      case 'error': {
        this.attempted.add(`error:${threadId}:${row.statusChangedAt}`)
        const events = await this.sdk.threads.events.list({
          threadId,
          order: 'desc',
          limit: 5,
          types: ['turn/completed', 'system/error', 'provider/error'],
          signal,
        })
        const text = errorFromEvents(events as unknown as ItemEventLike[])
        if (text !== null) {
          const previous = this.store.failures.get(threadId)
          this.store.failures.set(threadId, {
            text,
            rateLimit: previous?.rateLimit ?? rateLimitFromText(text, providerLabel(row.providerId, this.store.providers)),
            at: previous?.at ?? row.statusChangedAt,
          })
          this.markDirty()
        }
        return
      }
      case 'files': {
        const entries = this.store.interactionsOf(threadId).filter((e) => e.files === null && fileChangeItemId(e.raw) !== null)
        if (entries.length === 0) return
        const events = await this.sdk.threads.events.list({
          threadId,
          order: 'desc',
          limit: 20,
          types: ['item/started', 'item/completed'],
          signal,
        })
        for (const entry of entries) {
          const itemId = fileChangeItemId(entry.raw)
          const match = (events as unknown as ItemEventLike[]).find((e) => {
            const item = (e.data as { item?: { id?: unknown } } | null)?.item
            return item?.id === itemId
          })
          const item = ((match?.data as { item?: Record<string, unknown> } | undefined)?.item ?? null) as Record<string, unknown> | null
          entry.files = fileChangesFromItem(item, row.environmentPath ?? null)
        }
        this.markDirty()
        return
      }
    }
  }

  /** Applies the «Сейчас» update-rate rules; a held-back line is re-offered at its eligible time. */
  private offerNow(threadId: string): void {
    const pending = this.nowRetry.get(threadId)
    if (pending !== undefined) {
      this.timers.clearTimeout(pending)
      this.nowRetry.delete(threadId)
    }
    if (!this.store.rows.has(threadId)) return
    const candidate = this.nowCandidates.get(threadId) ?? null
    const current = this.store.now.get(threadId)
    const now = this.timers.now()
    const decision = smooth(current, candidate, now)
    if (decision.changed || current === undefined) {
      const line = decision.show
      const last = line !== null && line.verb !== 'think' && line.verb !== 'silent' ? coreOf(line) : (current?.last ?? null)
      const changed = current === undefined || !sameLine(current.line, line)
      this.store.now.set(threadId, { line, shownAt: changed ? now : (current?.shownAt ?? now), last })
      if (changed) this.markDirty()
    }
    if (decision.retryAt !== null) {
      this.nowRetry.set(
        threadId,
        this.timers.setTimeout(() => {
          this.nowRetry.delete(threadId)
          this.offerNow(threadId)
        }, Math.max(1, decision.retryAt - now)),
      )
    }
  }

  private debug(message: string): void {
    if (this.config.helper.debugLog) this.log.debug(message)
  }
}

const round2 = (x: number) => Math.round(x * 100) / 100

/** Error text from the newest turn/completed (failed), system/error or provider/error event. */
export function errorFromEvents(events: readonly ItemEventLike[]): string | null {
  const sorted = [...events].sort((a, b) => b.createdAt - a.createdAt)
  for (const event of sorted) {
    const data = event.data as Record<string, unknown> | null
    if (data === null || typeof data !== 'object') continue
    if (event.type === 'turn/completed') {
      const message = (data.error as { message?: unknown } | undefined)?.message
      if (typeof message === 'string' && message !== '') return oneLine(message).slice(0, 4_000)
    } else if (event.type === 'system/error' || event.type === 'provider/error') {
      if (typeof data.message === 'string' && data.message !== '') return oneLine(data.message).slice(0, 4_000)
    }
  }
  return null
}

/** A limit failure recognised from its text («usage limit», «rate limit», «лимит»). */
export function rateLimitFromText(text: string | null, provider: string): { provider: string; resetsAt: string | null } | null {
  if (text === null) return null
  return /rate[ -]?limit|usage limit|quota|\b429\b|лимит/i.test(text) ? { provider, resetsAt: null } : null
}

export function createModel(deps: ModelDeps): Model {
  return new Model(deps)
}

