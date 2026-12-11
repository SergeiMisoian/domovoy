// The in-memory model of bb's threads as the notch sees them.
//
// Sources, cheapest first:
//   - realtime `thread:changed` messages (status/activity/attention arrive inline);
//   - bb.events lifecycle announcements (interaction.pending, thread.idle/failed, read, ...);
//   - targeted re-reads of single rows (`threads.list({threadIds})`, batched);
//   - a full sweep at start, on realtime reconnect and every 5 minutes as a safety net.
// Per-thread detail (activity, context %, preview, error text, model, file diffs) is read
// only for threads the notch shows, throttled per thread.
//
// Every change schedules a recompute that re-derives all rows (pure, see derive.ts),
// diffs the visible set against what was last published and emits ServerMessage deltas.
import { AlertTracker, type ObservedThread } from './alerts.ts'
import {
  PROTOCOL_VERSION,
  type AlertEvent,
  type ClientSettings,
  type Counts,
  type FileDiff,
  type NotchInteraction,
  type NotchThread,
  type NowDoing,
  type ServerMessage,
  type Snapshot,
  type UsageWindow,
} from './v0-types.ts'
import * as D from './derive.ts'
import type { Lang } from '../shared/i18n.ts'
import { KeyedThrottle, Limiter, realTimers, sleep, withTimeout, type Timers } from '../shared/schedule.ts'
import type {
  ListRow,
  PendingInteraction,
  RealtimeConnectionMessage,
  Sdk,
  ThreadChangedMessage,
  ThreadResponse,
} from '../shared/sdk-types.ts'

export type ModelMessage = Exclude<ServerMessage, { type: 'snapshot' } | { type: 'settings' } | { type: 'ping' }>

export interface ModelLog {
  debug(message: string): void
  info(message: string): void
  warn(message: string): void
}

export interface ModelOptions {
  sdk: Sdk
  log: ModelLog
  /** Current server-side settings the derivation depends on. */
  config: () => { lang: Lang; idleWindowHours: number }
  timers?: Timers
  sweepIntervalMs?: number
  refetchDelayMs?: number
  recomputeDelayMs?: number
}

export interface ModelStats {
  rows: number
  visible: number
  interactions: number
  sweeps: number
  lastSweepAt: number | null
  lastSweepMs: number | null
  lastSweepError: string | null
  realtimeMessages: number
  lifecycleEvents: number
  rowReads: number
  detailReads: number
  live: boolean
  ready: boolean
}

const ZERO_COUNTS: Counts = { needs: 0, error: 0, done: 0, running: 0, queued: 0 }
const PAGE = 200
const ROW_TYPES = new Set([
  'thread-created',
  'archived-changed',
  'read-state-changed',
  'pin-state-changed',
  'parent-changed',
  'title-changed',
  'queue-changed',
  'environment-changed',
])
const ITEM_EVENTS = new Set(['item/started', 'item/completed'])
const CONTEXT_EVENTS = new Set(['thread/contextWindowUsage/updated', 'thread/tokenUsage/updated'])

/** Minimum spacing of per-thread detail reads. */
export const THROTTLE_MS = {
  nowDoing: 700,
  context: 5_000,
  model: 60_000,
  preview: 10_000,
  error: 10_000,
  interactions: 100,
  usage: 60_000,
} as const

interface InteractionEntry {
  raw: PendingInteraction
  /** Diffs of a file_change approval; null until read (or for other kinds). */
  files: FileDiff[] | null
}

interface KeyedText {
  key: number
  text: string | null
}

export class NotchModel {
  private readonly sdk: Sdk
  private readonly log: ModelLog
  private readonly config: ModelOptions['config']
  private readonly timers: Timers
  private readonly sweepIntervalMs: number
  private readonly refetchDelayMs: number
  private readonly recomputeDelayMs: number

  private readonly rows = new Map<string, ListRow>()
  private readonly touched = new Map<string, number>()
  /** Ids a row read did not return (hidden workers, archived/deleted threads): ignore their event chatter. */
  private readonly absent = new Set<string>()
  private seq = 0
  private readonly interactions = new Map<string, InteractionEntry>()
  private readonly projects = new Map<string, string>()
  private readonly providers = new Map<string, string>()
  private readonly models = new Map<string, string | null>()
  private readonly runningSince = new Map<string, number>()
  private readonly nowDoing = new Map<string, NowDoing | null>()
  private readonly context = new Map<string, number | null>()
  private readonly previews = new Map<string, KeyedText>()
  private readonly errors = new Map<string, KeyedText>()
  private usage: UsageWindow[] = []
  private live = true

  private families = new Map<string, D.FamilyInfo>()
  private all = new Map<string, NotchThread>()
  private readonly published = new Map<string, { thread: NotchThread; json: string }>()
  private readonly publishedInteractions = new Map<string, { interaction: NotchInteraction; json: string }>()
  private counts: Counts = { ...ZERO_COUNTS }
  private readonly announcedInteractions = new Set<string>()

  private readonly listeners = new Set<(message: ModelMessage) => void>()
  private readonly throttle: KeyedThrottle
  private readonly limiter = new Limiter(4)
  private readonly alerts: AlertTracker

  private initialSweepDone = false
  private resolveReady!: () => void
  readonly ready: Promise<void>
  private sweepPromise: Promise<void> | null = null
  private sweepAgain = false
  private sweepSoonTimer: unknown = null
  private readonly pendingRows = new Set<string>()
  private refetchTimer: unknown = null
  private recomputeTimer: unknown = null
  private disposed = false

  private readonly stats_ = {
    sweeps: 0,
    lastSweepAt: null as number | null,
    lastSweepMs: null as number | null,
    lastSweepError: null as string | null,
    realtimeMessages: 0,
    lifecycleEvents: 0,
    rowReads: 0,
    detailReads: 0,
  }

  constructor(options: ModelOptions) {
    this.sdk = options.sdk
    this.log = options.log
    this.config = options.config
    this.timers = options.timers ?? realTimers
    this.sweepIntervalMs = options.sweepIntervalMs ?? 5 * 60_000
    this.refetchDelayMs = options.refetchDelayMs ?? 120
    this.recomputeDelayMs = options.recomputeDelayMs ?? 25
    this.ready = new Promise((resolve) => {
      this.resolveReady = resolve
    })
    this.throttle = new KeyedThrottle(this.timers, (key, error) =>
      this.log.debug(`detail read ${key} failed: ${errorText(error)}`),
    )
    this.alerts = new AlertTracker({
      timers: this.timers,
      verifyDone: (id) => this.verifyDone(id),
      verifyError: (id) => this.verifyError(id),
      emit: (alert) => this.emit({ type: 'alert', alert }),
      onError: (error) => this.log.debug(`alert check failed: ${errorText(error)}`),
    })
  }

  // -------------------------------------------------------------------------
  // Public surface

  onMessage(listener: (message: ModelMessage) => void): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  /** Runs the initial sweep (with retries) and then the periodic safety-net sweep until `signal` aborts. */
  async start(signal: AbortSignal): Promise<void> {
    let backoff = 1_000
    while (!signal.aborted && !this.disposed) {
      try {
        await this.sweep('start')
        break
      } catch (error) {
        this.log.warn(`initial sweep failed: ${errorText(error)}; retrying in ${backoff} ms`)
        await sleep(backoff, signal)
        backoff = Math.min(backoff * 2, 30_000)
      }
    }
    while (!signal.aborted && !this.disposed) {
      await sleep(this.sweepIntervalMs, signal)
      if (signal.aborted || this.disposed) break
      try {
        await this.sweep('interval')
      } catch (error) {
        this.log.warn(`periodic sweep failed: ${errorText(error)}`)
      }
    }
  }

  snapshot(settings: ClientSettings): Snapshot {
    const threads = [...this.published.values()].map((entry) => entry.thread).sort(D.compareThreads)
    return {
      protocol: PROTOCOL_VERSION,
      generatedAt: this.timers.now(),
      threads,
      interactions: [...this.publishedInteractions.values()].map((entry) => entry.interaction),
      counts: { ...this.counts },
      usage: this.usage,
      settings,
      live: this.live && this.initialSweepDone,
    }
  }

  stats(): ModelStats {
    return {
      ...this.stats_,
      rows: this.rows.size,
      visible: this.published.size,
      interactions: this.publishedInteractions.size,
      live: this.live,
      ready: this.initialSweepDone,
    }
  }

  get isLive(): boolean {
    return this.live
  }

  get currentCounts(): Counts {
    return { ...this.counts }
  }

  /** Raw bb row (any thread in the model, visible or not). */
  row(threadId: string): ListRow | undefined {
    return this.rows.get(threadId)
  }

  /** Derived thread (any thread in the model). */
  thread(threadId: string): NotchThread | undefined {
    return this.all.get(threadId)
  }

  /** The bb interaction behind a notch card, if it is still pending in the model. */
  interaction(interactionId: string): PendingInteraction | undefined {
    return this.interactions.get(interactionId)?.raw
  }

  get isReady(): boolean {
    return this.initialSweepDone
  }

  /** Settings that affect derivation changed (language, idle window). */
  settingsChanged(): void {
    this.scheduleRecompute()
  }

  dispose(): void {
    this.disposed = true
    this.throttle.dispose()
    this.alerts.dispose()
    for (const handle of [this.refetchTimer, this.recomputeTimer, this.sweepSoonTimer]) {
      if (handle !== null) this.timers.clearTimeout(handle)
    }
    this.listeners.clear()
  }

  // -------------------------------------------------------------------------
  // Inputs: realtime feed

  handleThreadChanged(message: ThreadChangedMessage): void {
    if (this.disposed) return
    this.stats_.realtimeMessages += 1
    const id = message.id
    if (id === undefined) {
      this.sweepSoon()
      return
    }
    const changes = new Set(message.changes)
    if (changes.has('thread-deleted')) {
      this.touch(id)
      this.removeRow(id)
      this.scheduleRecompute()
      return
    }
    let needRow = false
    const statusChange = message.metadata?.statusChange
    if (statusChange !== undefined) {
      this.touch(id)
      this.patchRow(id, statusChange)
    } else if (changes.has('status-changed') || message.metadata?.backgroundActivityChanged === true) needRow = true

    const pending = message.metadata?.hasPendingInteraction
    if (pending !== undefined) {
      const row = this.rows.get(id)
      if (row !== undefined && row.hasPendingInteraction !== pending) {
        this.touch(id)
        this.rows.set(id, { ...row, hasPendingInteraction: pending })
        this.requestInteractions(id)
      }
    }
    for (const change of changes) if (ROW_TYPES.has(change)) needRow = true
    // Only row-state changes mark the row as newer than an in-flight sweep; event chatter does not.
    if (needRow) this.touch(id)
    if (!this.rows.has(id) && this.absent.has(id) && !needRow) return
    if (changes.has('interactions-changed')) this.requestInteractions(id)

    const eventTypes = message.metadata?.eventTypes ?? []
    let items = false
    let contextChanged = false
    for (const type of eventTypes) {
      if (ITEM_EVENTS.has(type)) items = true
      else if (CONTEXT_EVENTS.has(type)) contextChanged = true
      else if (type === 'provider/rateLimits/updated') this.requestUsage()
      else if (type === 'turn/started') this.requestModel(id)
    }
    if (items) this.requestNowDoing(id)
    if (contextChanged) this.requestContext(id)
    if (needRow || !this.rows.has(id)) this.requestRows([id])
    this.scheduleRecompute()
  }

  handleConnection(message: RealtimeConnectionMessage): void {
    if (this.disposed) return
    const live = message.state === 'connected'
    if (live !== this.live) {
      this.live = live
      this.emit({ type: 'live', live })
    }
    if (message.state === 'connected' && message.reconnected) this.sweepSoon()
  }

  // -------------------------------------------------------------------------
  // Inputs: bb.events lifecycle announcements

  onInteractionPending(thread: ThreadResponse, interaction: PendingInteraction): void {
    if (this.disposed) return
    this.stats_.lifecycleEvents += 1
    this.touch(thread.id)
    this.patchFromResponse(thread)
    if (interaction.status === 'pending') {
      const previous = this.interactions.get(interaction.id)
      this.interactions.set(interaction.id, { raw: interaction, files: previous?.files ?? null })
      this.loadFiles(interaction)
      const row = this.rows.get(thread.id)
      if (row !== undefined && !row.hasPendingInteraction) this.rows.set(thread.id, { ...row, hasPendingInteraction: true })
    }
    this.requestRows([thread.id])
    this.scheduleRecompute()
  }

  onThreadIdle(thread: ThreadResponse, lastAssistantText: string | null): void {
    if (this.disposed) return
    this.stats_.lifecycleEvents += 1
    this.touch(thread.id)
    this.patchFromResponse(thread)
    if (lastAssistantText !== null) {
      this.previews.set(thread.id, { key: thread.latestAttentionAt, text: D.previewText(lastAssistantText) })
    }
    this.requestRows([thread.id])
    this.scheduleRecompute()
  }

  onThreadFailed(thread: ThreadResponse, error: string | null): void {
    if (this.disposed) return
    this.stats_.lifecycleEvents += 1
    this.touch(thread.id)
    this.patchFromResponse(thread)
    if (error !== null) this.errors.set(thread.id, { key: errorKey(thread), text: D.oneLine(error, 500) })
    this.requestRows([thread.id])
    this.scheduleRecompute()
  }

  /** thread.created/active/archived/unarchived/read/parentChanged/settled: re-read the row. */
  onThreadTouched(thread: ThreadResponse): void {
    if (this.disposed) return
    this.stats_.lifecycleEvents += 1
    this.touch(thread.id)
    this.patchFromResponse(thread)
    this.requestRows([thread.id])
    this.scheduleRecompute()
  }

  onThreadDeleted(threadId: string): void {
    if (this.disposed) return
    this.stats_.lifecycleEvents += 1
    this.touch(threadId)
    this.removeRow(threadId)
    this.scheduleRecompute()
  }

  /** experimental_thread.events: new events were appended (≤ 1/s per thread). */
  onThreadEvents(threadId: string): void {
    if (this.disposed) return
    this.requestNowDoing(threadId)
  }

  // -------------------------------------------------------------------------
  // Sweeps and row reads

  /** Full read of every visible, unarchived thread plus projects/providers/usage. Single-flight. */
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

  private sweepSoon(): void {
    if (this.sweepSoonTimer !== null || this.disposed) return
    this.sweepSoonTimer = this.timers.setTimeout(() => {
      this.sweepSoonTimer = null
      this.sweep('resync').catch((error) => this.log.warn(`resync sweep failed: ${errorText(error)}`))
    }, 1_000)
  }

  private async sweepOnce(reason: string): Promise<void> {
    const started = this.timers.now()
    const seqAtStart = this.seq
    try {
      const [rows, projects, providers] = await Promise.all([
        this.listAllRows(),
        this.sdk.projects.list({ includePersonal: true }),
        this.sdk.providers.list().catch((error: unknown) => {
          this.log.debug(`providers.list failed: ${errorText(error)}`)
          return null
        }),
      ])
      if (this.disposed) return
      this.projects.clear()
      for (const project of projects as Array<{ id: string; name: string }>) this.projects.set(project.id, project.name)
      if (providers !== null) {
        this.providers.clear()
        for (const provider of providers) this.providers.set(provider.id, provider.displayName)
      }
      const seen = new Set<string>()
      for (const row of rows) {
        seen.add(row.id)
        if ((this.touched.get(row.id) ?? 0) > seqAtStart) continue // an event is newer than this page
        this.applyRow(row)
      }
      // Rows the pages did not return may have moved between pages while we read them:
      // confirm by id before dropping them (readRows removes the ones bb no longer lists).
      const missing = [...this.rows.keys()].filter((id) => !seen.has(id) && (this.touched.get(id) ?? 0) <= seqAtStart)
      for (let i = 0; i < missing.length; i += PAGE) await this.readRows(missing.slice(i, i + PAGE))
      // Interactions: list them for every thread that has some; drop the rest.
      const pendingThreads = rows.filter((row) => row.hasPendingInteraction).map((row) => row.id)
      await Promise.all(
        pendingThreads.map((id) => this.limiter.run(() => this.fetchInteractions(id)).catch(() => undefined)),
      )
      const pendingSet = new Set(pendingThreads)
      for (const [interactionId, entry] of this.interactions) {
        const threadId = entry.raw.threadId
        if (!pendingSet.has(threadId) && (this.touched.get(threadId) ?? 0) <= seqAtStart) {
          this.interactions.delete(interactionId)
        }
      }
      this.requestUsage()
      this.stats_.sweeps += 1
      this.stats_.lastSweepAt = this.timers.now()
      this.stats_.lastSweepMs = this.timers.now() - started
      this.stats_.lastSweepError = null
      this.log.debug(`sweep (${reason}): ${rows.length} threads in ${this.stats_.lastSweepMs} ms`)
      const first = !this.initialSweepDone
      this.initialSweepDone = true
      this.recomputeNow()
      if (first) {
        this.resolveReady()
        if (this.live) this.emit({ type: 'live', live: true })
      }
    } catch (error) {
      this.stats_.lastSweepError = errorText(error)
      throw error
    }
  }

  private async listAllRows(): Promise<ListRow[]> {
    const rows: ListRow[] = []
    for (let offset = 0; ; offset += PAGE) {
      const page = await this.sdk.threads.list({ limit: PAGE, offset, archived: false })
      this.stats_.rowReads += 1
      rows.push(...page)
      if (page.length < PAGE || offset > 50_000) return rows
    }
  }

  /** Queue rows for a batched re-read (archived, deleted and hidden rows drop out). */
  requestRows(ids: readonly string[]): void {
    if (this.disposed) return
    for (const id of ids) this.pendingRows.add(id)
    if (this.refetchTimer !== null) return
    this.refetchTimer = this.timers.setTimeout(() => {
      this.refetchTimer = null
      const batch = [...this.pendingRows].slice(0, PAGE)
      for (const id of batch) this.pendingRows.delete(id)
      if (this.pendingRows.size > 0) this.requestRows([])
      this.readRows(batch).catch((error) => this.log.debug(`row re-read failed: ${errorText(error)}`))
    }, this.refetchDelayMs)
  }

  /** Re-reads the given rows now and applies them (missing → removed). */
  async readRows(ids: readonly string[]): Promise<void> {
    if (ids.length === 0 || this.disposed) return
    const unique = [...new Set(ids)].slice(0, PAGE)
    const rows = await this.sdk.threads.list({ threadIds: unique, limit: unique.length, archived: false })
    this.stats_.rowReads += 1
    if (this.disposed) return
    const found = new Set<string>()
    for (const row of rows) {
      found.add(row.id)
      const before = this.rows.get(row.id)
      this.applyRow(row)
      if (row.hasPendingInteraction && !this.hasInteractionsFor(row.id)) this.requestInteractions(row.id)
      if (!row.hasPendingInteraction && before?.hasPendingInteraction === true) this.requestInteractions(row.id)
    }
    for (const id of unique) {
      if (found.has(id)) continue
      this.removeRow(id)
      this.markAbsent(id)
    }
    this.scheduleRecompute()
  }

  private markAbsent(id: string): void {
    this.absent.add(id)
    if (this.absent.size > 5_000) {
      const oldest = this.absent.values().next().value
      if (oldest !== undefined) this.absent.delete(oldest)
    }
  }

  private applyRow(row: ListRow): void {
    this.absent.delete(row.id)
    const current = this.rows.get(row.id)
    if (current !== undefined && current.statusChangedAt > row.statusChangedAt) {
      // A realtime status patch is newer than this read: keep its status fields.
      this.rows.set(row.id, {
        ...row,
        status: current.status,
        runtime: current.runtime,
        activity: current.activity,
        statusChangedAt: current.statusChangedAt,
        latestAttentionAt: Math.max(current.latestAttentionAt, row.latestAttentionAt),
      })
      return
    }
    this.rows.set(row.id, row)
  }

  private patchRow(
    id: string,
    status: NonNullable<NonNullable<ThreadChangedMessage['metadata']>['statusChange']>,
  ): void {
    const row = this.rows.get(id)
    if (row === undefined) {
      if (!this.absent.has(id)) this.requestRows([id])
      return
    }
    if (row.statusChangedAt > status.statusChangedAt) return
    this.rows.set(id, {
      ...row,
      status: status.status,
      runtime: status.runtime,
      activity: status.activity,
      latestAttentionAt: status.latestAttentionAt,
      statusChangedAt: status.statusChangedAt,
      updatedAt: Math.max(row.updatedAt, status.updatedAt),
    })
  }

  /** Copies the fields a ThreadResponse shares with a list row onto the existing row. */
  private patchFromResponse(thread: ThreadResponse): void {
    const row = this.rows.get(thread.id)
    if (row === undefined) return
    if (thread.archivedAt !== null || thread.deletedAt !== null || thread.visibility === 'hidden') {
      this.removeRow(thread.id)
      return
    }
    this.rows.set(thread.id, {
      ...row,
      title: thread.title,
      titleFallback: thread.titleFallback,
      status: thread.status,
      runtime: thread.runtime,
      lastReadAt: thread.lastReadAt,
      latestAttentionAt: thread.latestAttentionAt,
      pinnedAt: thread.pinnedAt,
      parentThreadId: thread.parentThreadId,
      updatedAt: Math.max(row.updatedAt, thread.updatedAt),
    })
  }

  private removeRow(id: string): void {
    this.rows.delete(id)
    for (const [interactionId, entry] of this.interactions) {
      if (entry.raw.threadId === id) this.interactions.delete(interactionId)
    }
    for (const cache of [this.nowDoing, this.context, this.previews, this.errors, this.models, this.runningSince]) {
      cache.delete(id)
    }
  }

  private touch(id: string): void {
    this.seq += 1
    this.touched.set(id, this.seq)
    if (this.touched.size > 5_000) {
      for (const key of this.touched.keys()) {
        if (!this.rows.has(key)) this.touched.delete(key)
      }
    }
  }

  // -------------------------------------------------------------------------
  // Interactions

  private hasInteractionsFor(threadId: string): boolean {
    for (const entry of this.interactions.values()) if (entry.raw.threadId === threadId) return true
    return false
  }

  requestInteractions(threadId: string): void {
    this.throttle.request(`interactions:${threadId}`, THROTTLE_MS.interactions, () =>
      this.limiter.run(() => this.fetchInteractions(threadId)),
    )
  }

  private async fetchInteractions(threadId: string): Promise<void> {
    const list = await this.sdk.threads.interactions.list({ threadId })
    this.stats_.detailReads += 1
    if (this.disposed) return
    const keep = new Set<string>()
    for (const raw of list) {
      if (raw.status !== 'pending') continue
      keep.add(raw.id)
      const previous = this.interactions.get(raw.id)
      this.interactions.set(raw.id, { raw, files: previous?.files ?? null })
      if (previous?.files == null) this.loadFiles(raw)
    }
    for (const [interactionId, entry] of this.interactions) {
      if (entry.raw.threadId === threadId && !keep.has(interactionId)) this.interactions.delete(interactionId)
    }
    this.scheduleRecompute()
  }

  /** Reads the diff of a file_change approval from its timeline item. */
  private loadFiles(raw: PendingInteraction): void {
    const itemId = D.fileChangeItemId(raw)
    if (itemId === null) return
    void this.limiter
      .run(async () => {
        const events = await this.sdk.threads.events.list({
          threadId: raw.threadId,
          order: 'desc',
          limit: 30,
          types: ['item/started', 'item/completed'],
        })
        this.stats_.detailReads += 1
        const match = events.find((event) => {
          const item = (event.data as { item?: { id?: unknown } }).item
          return item?.id === itemId
        })
        const item = (match?.data as { item?: Record<string, unknown> } | undefined)?.item ?? null
        const entry = this.interactions.get(raw.id)
        if (entry === undefined) return
        entry.files = D.fileDiffsFromItem(item, this.rows.get(raw.threadId)?.environmentPath ?? null)
        this.scheduleRecompute()
      })
      .catch((error) => this.log.debug(`file diff read failed: ${errorText(error)}`))
  }

  // -------------------------------------------------------------------------
  // Per-thread detail (only for visible rows)

  private isVisibleRunning(threadId: string): boolean {
    return this.published.has(threadId) && this.all.get(threadId)?.state === 'running'
  }

  private requestNowDoing(threadId: string): void {
    if (!this.isVisibleRunning(threadId)) return
    this.throttle.request(`now:${threadId}`, THROTTLE_MS.nowDoing, () =>
      this.limiter.run(async () => {
        if (!this.isVisibleRunning(threadId)) return
        const events = await this.sdk.threads.events.list({
          threadId,
          order: 'desc',
          limit: 12,
          types: ['item/started', 'item/completed'],
        })
        this.stats_.detailReads += 1
        if (!this.rows.has(threadId)) return
        const next = D.currentActivity(events, this.rows.get(threadId)?.environmentPath ?? null)
        const previous = this.nowDoing.get(threadId)
        this.nowDoing.set(threadId, next)
        if (JSON.stringify(previous) !== JSON.stringify(next)) this.scheduleRecompute()
      }),
    )
  }

  private requestContext(threadId: string): void {
    if (!this.isVisibleRunning(threadId)) return
    this.throttle.request(`context:${threadId}`, THROTTLE_MS.context, () =>
      this.limiter.run(async () => {
        const result = await this.sdk.threads.context({ threadId })
        this.stats_.detailReads += 1
        if (!this.rows.has(threadId)) return
        const next = D.contextPercent(result.usage)
        if (this.context.get(threadId) !== next) {
          this.context.set(threadId, next)
          this.scheduleRecompute()
        }
      }),
    )
  }

  private requestModel(threadId: string): void {
    if (!this.published.has(threadId)) return
    this.throttle.request(`model:${threadId}`, THROTTLE_MS.model, () =>
      this.limiter.run(async () => {
        const options = await this.sdk.threads.defaultExecutionOptions({ threadId })
        this.stats_.detailReads += 1
        if (!this.rows.has(threadId)) return
        const next = options?.model ?? null
        if (this.models.get(threadId) !== next || !this.models.has(threadId)) {
          this.models.set(threadId, next)
          this.scheduleRecompute()
        }
      }),
    )
  }

  private requestPreview(threadId: string): void {
    this.throttle.request(`preview:${threadId}`, THROTTLE_MS.preview, () =>
      this.limiter.run(() => this.fetchPreview(threadId)),
    )
  }

  private async fetchPreview(threadId: string): Promise<void> {
    const row = this.rows.get(threadId)
    if (row === undefined) return
    const key = row.latestAttentionAt
    const result = await this.sdk.threads.output({ threadId })
    this.stats_.detailReads += 1
    this.previews.set(threadId, { key, text: D.previewText(result.output) })
    this.scheduleRecompute()
  }

  private requestError(threadId: string): void {
    this.throttle.request(`error:${threadId}`, THROTTLE_MS.error, () =>
      this.limiter.run(() => this.fetchError(threadId)),
    )
  }

  private async fetchError(threadId: string): Promise<void> {
    const row = this.rows.get(threadId)
    if (row === undefined) return
    const key = errorKey(row)
    const events = await this.sdk.threads.events.list({
      threadId,
      order: 'desc',
      limit: 5,
      types: ['turn/completed', 'system/error', 'provider/error'],
    })
    this.stats_.detailReads += 1
    this.errors.set(threadId, { key, text: D.errorFromEvents(events) })
    this.scheduleRecompute()
  }

  private requestUsage(): void {
    this.throttle.request('usage', THROTTLE_MS.usage, async () => {
      const limits = await withTimeout(this.sdk.system.usageLimits(), 5_000, 'usageLimits')
      this.stats_.detailReads += 1
      const next: UsageWindow[] = []
      for (const [providerId, entry] of Object.entries(limits)) {
        if (entry.status !== 'ok') continue
        for (const window of entry.windows) {
          const resetsAt = window.resetsAt === null ? null : Date.parse(window.resetsAt)
          next.push({
            provider: D.providerLabel(providerId, this.providers),
            label: window.label,
            usedPercent: window.usedPercent,
            resetsAt: resetsAt === null || Number.isNaN(resetsAt) ? null : resetsAt,
          })
        }
      }
      if (JSON.stringify(next) !== JSON.stringify(this.usage)) {
        this.usage = next
        this.emit({ type: 'usage', usage: next })
      }
    })
  }

  // -------------------------------------------------------------------------
  // Derivation and publishing

  scheduleRecompute(): void {
    if (this.recomputeTimer !== null || this.disposed) return
    this.recomputeTimer = this.timers.setTimeout(() => {
      this.recomputeTimer = null
      this.recomputeNow()
    }, this.recomputeDelayMs)
  }

  /** Re-derives everything, emits deltas, feeds alerts and schedules detail reads. */
  recomputeNow(): void {
    if (this.disposed) return
    if (this.recomputeTimer !== null) {
      this.timers.clearTimeout(this.recomputeTimer)
      this.recomputeTimer = null
    }
    const { lang, idleWindowHours } = this.config()
    const now = this.timers.now()

    const pendingCounts = new Map<string, number>()
    for (const { raw } of this.interactions.values()) {
      if (this.rows.has(raw.threadId)) pendingCounts.set(raw.threadId, (pendingCounts.get(raw.threadId) ?? 0) + 1)
    }
    this.families = D.deriveFamilies(this.rows, pendingCounts)

    const previous = this.all
    const all = new Map<string, NotchThread>()
    for (const row of this.rows.values()) {
      const family = this.families.get(row.id)
      if (family === undefined) continue
      if (family.state === 'running') {
        if (!this.runningSince.has(row.id)) {
          const ownRun = D.RUNNING_STATUSES.has(row.runtime.displayStatus)
          this.runningSince.set(row.id, ownRun ? row.statusChangedAt : now)
        }
      } else {
        this.runningSince.delete(row.id)
        this.nowDoing.delete(row.id)
      }
      all.set(row.id, this.buildThread(row, family, pendingCounts.get(row.id) ?? 0, lang))
    }
    this.all = all

    // Threads
    const visible = D.visibleIds(all, now, idleWindowHours)
    for (const id of visible) {
      const thread = all.get(id)
      if (thread === undefined) continue
      const json = JSON.stringify(thread)
      if (this.published.get(id)?.json !== json) {
        this.published.set(id, { thread, json })
        this.emit({ type: 'thread', thread })
      }
    }
    for (const id of [...this.published.keys()]) {
      if (!visible.has(id)) {
        this.published.delete(id)
        this.emit({ type: 'thread-removed', threadId: id })
      }
    }

    // Interactions (only for threads the notch shows)
    const baseline = !this.alerts.isBaselined
    const nextInteractions = new Map<string, NotchInteraction>()
    for (const [id, entry] of this.interactions) {
      if (!visible.has(entry.raw.threadId)) continue
      const mapped = D.mapInteraction(entry.raw, { lang, files: entry.files ?? [] })
      if (mapped !== null) nextInteractions.set(id, mapped)
    }
    for (const [id, interaction] of nextInteractions) {
      const json = JSON.stringify(interaction)
      if (this.publishedInteractions.get(id)?.json !== json) {
        this.publishedInteractions.set(id, { interaction, json })
        this.emit({ type: 'interaction', interaction })
      }
      if (this.initialSweepDone && !this.announcedInteractions.has(id)) {
        this.announcedInteractions.add(id)
        if (!baseline) this.emitNeedsAlert(interaction)
      }
    }
    for (const [id, entry] of [...this.publishedInteractions]) {
      if (!nextInteractions.has(id)) {
        this.publishedInteractions.delete(id)
        this.emit({ type: 'interaction-removed', interactionId: id, threadId: entry.interaction.threadId })
      }
    }
    if (this.announcedInteractions.size > 2_000) {
      for (const id of this.announcedInteractions) {
        if (this.announcedInteractions.size <= 1_000) break
        if (!this.interactions.has(id)) this.announcedInteractions.delete(id)
      }
    }

    // Counts
    const counts = D.countThreads([...this.published.values()].map((entry) => entry.thread))
    if (JSON.stringify(counts) !== JSON.stringify(this.counts)) {
      this.counts = counts
      this.emit({ type: 'counts', counts })
    }

    // Alerts (quiet until the first full sweep is in)
    if (this.initialSweepDone) {
      const observed = new Map<string, ObservedThread>()
      for (const thread of all.values()) {
        observed.set(thread.id, {
          state: thread.state,
          root: thread.parentId === null,
          attentionKey: thread.latestAttentionAt,
        })
      }
      this.alerts.observe(observed)
    }

    // Detail reads for what the notch shows
    for (const id of visible) {
      const thread = all.get(id)
      const row = this.rows.get(id)
      if (thread === undefined || row === undefined) continue
      if (thread.state === 'done' || thread.state === 'error') {
        if (this.previews.get(id)?.key !== row.latestAttentionAt) this.requestPreview(id)
      }
      if (isFailed(row) && this.errors.get(id)?.key !== errorKey(row)) this.requestError(id)
      if (thread.state === 'running') {
        const startedNow = previous.get(id)?.state !== 'running'
        if (!this.nowDoing.has(id) || startedNow) this.requestNowDoing(id)
        if (!this.context.has(id) || startedNow) this.requestContext(id)
        if (startedNow && this.models.has(id)) this.requestModel(id)
      }
      if (!this.models.has(id)) this.requestModel(id)
    }
  }

  private buildThread(row: ListRow, family: D.FamilyInfo, pendingCount: number, lang: Lang): NotchThread {
    const { tag, title } = D.parseTitle(row.title, row.titleFallback, lang)
    const state = family.state
    const preview = this.previews.get(row.id)
    return {
      id: row.id,
      title,
      tag,
      projectId: row.projectId,
      projectName: this.projects.get(row.projectId) ?? null,
      providerId: row.providerId,
      providerLabel: D.providerLabel(row.providerId, this.providers),
      model: this.models.get(row.id) ?? null,
      parentId: row.parentThreadId,
      rootId: family.rootId,
      depth: family.depth,
      state,
      displayStatus: row.runtime.displayStatus,
      unread: D.isUnread(row),
      pinned: row.pinnedAt !== null,
      pendingCount,
      nowDoing: state === 'running' ? (this.nowDoing.get(row.id) ?? null) : null,
      runningSince: state === 'running' ? (this.runningSince.get(row.id) ?? null) : null,
      background: D.backgroundCounts(row),
      queuedWork: row.queuedWork,
      children: family.children,
      contextPercent: this.context.get(row.id) ?? null,
      preview:
        (state === 'done' || state === 'error') && preview !== undefined && preview.key === row.latestAttentionAt
          ? preview.text
          : null,
      error: isFailed(row) ? (this.errors.get(row.id)?.text ?? null) : null,
      isWorktree: row.environmentIsWorktree === true,
      branch: row.environmentBranchName ?? null,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      latestAttentionAt: row.latestAttentionAt,
    }
  }

  private emitNeedsAlert(interaction: NotchInteraction): void {
    const thread = this.all.get(interaction.threadId)
    this.emit({
      type: 'alert',
      alert: {
        kind: 'needs',
        threadId: interaction.threadId,
        interactionId: interaction.id,
        title: thread?.title ?? interaction.title,
        body: D.interactionAlertBody(interaction),
        at: this.timers.now(),
      },
    })
  }

  private async verifyDone(threadId: string): Promise<AlertEvent | null> {
    const family = this.families.get(threadId)
    const ids = [threadId, ...(family?.descendantIds ?? [])].slice(0, PAGE)
    await withTimeout(this.readRows(ids), 2_000, 'done re-check')
    this.recomputeNow()
    const thread = this.all.get(threadId)
    if (thread === undefined || thread.state !== 'done' || thread.parentId !== null) return null
    let body = thread.preview
    if (body === null) {
      await withTimeout(this.fetchPreview(threadId), 2_000, 'preview').catch(() => undefined)
      body = this.previews.get(threadId)?.text ?? null
    }
    return { kind: 'done', threadId, interactionId: null, title: thread.title, body, at: this.timers.now() }
  }

  private async verifyError(threadId: string): Promise<AlertEvent | null> {
    const detail = await withTimeout(this.sdk.threads.get({ threadId }), 2_000, 'error re-check')
    const failed = detail.status === 'error' || detail.runtime.displayStatus === 'error'
    if (!failed || detail.failedTurn?.retryQueued === true || !D.isUnread(detail)) return null
    const row = this.rows.get(threadId)
    if (row !== undefined && this.errors.get(threadId)?.key !== errorKey(row)) {
      await withTimeout(this.fetchError(threadId), 2_000, 'error text').catch(() => undefined)
    }
    const thread = this.all.get(threadId)
    const title = thread?.title ?? D.parseTitle(detail.title, detail.titleFallback, this.config().lang).title
    return {
      kind: 'error',
      threadId,
      interactionId: null,
      title,
      body: this.errors.get(threadId)?.text ?? null,
      at: this.timers.now(),
    }
  }

  private emit(message: ModelMessage): void {
    for (const listener of this.listeners) {
      try {
        listener(message)
      } catch (error) {
        this.log.warn(`listener failed: ${errorText(error)}`)
      }
    }
  }
}

function isFailed(row: Pick<ListRow, 'status' | 'runtime'>): boolean {
  return row.status === 'error' || row.runtime.displayStatus === 'error'
}

function errorKey(row: { statusChangedAt?: number; latestAttentionAt: number }): number {
  return row.latestAttentionAt
}

export function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}
