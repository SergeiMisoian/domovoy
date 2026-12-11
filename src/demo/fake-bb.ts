// A stateful fake bb for demos and end-to-end tests (SPEC §10.10, §10.13). Owned by WP-7 (tests/QA).
//
// It implements the part of `bb.sdk` the plugin uses (SPEC §10.3: threads list/get/interactions/events/output/
// context/backgroundTasks/tree/cascade, every action, projects, providers, usage via provider-usage-local, token,
// subscribe) with realistic state transitions, and it emits the same lifecycle announcements bb does
// (`bb.events`: interaction.pending, thread.active/idle/failed/…, experimental_thread.read/events/settled, turn.failed)
// plus `thread:changed` realtime messages for `bb.sdk.subscribe`.
//
// Scenario verbs (`spawn`, `start`, `work`, `ask`, `resolveInBb`, `read`, `finish`, `fail`, `queue`, `archive`, …)
// mutate the state and announce it; every SDK call is recorded in `calls` (path, args, time) so tests can assert the
// exact calls and the read budget (P0-24). It never touches a real thread: it is pure memory.
//
// Lifecycle delivery is pluggable: by default the fake delivers to the handlers registered on `fake.events` (and
// follows idle/failed/archived/deleted with `experimental_thread.settled`, like bb); a test host sets `deliver` to
// route announcements through `createFakePluginHost().harness.behavior.emitThreadEvent` instead.
import type { PluginEvents, Sdk } from '../contract/seams.ts'
import type { ListRow, PendingInteraction } from '../shared/sdk-types.ts'

export type DisplayStatus = 'pending' | 'idle' | 'starting' | 'active' | 'stopping' | 'error' | 'provisioning' | 'waiting-for-host'

export interface ThreadSpec {
  id: string
  title: string
  projectId?: string
  providerId?: string
  parent?: string | null
  status?: DisplayStatus
  visibility?: 'visible' | 'hidden'
  /** default true: read at creation (no unread attention) */
  read?: boolean
  /** ms before now (default 60 s) */
  createdAgoMs?: number
  /** ms before now of the last update (default = createdAgoMs) */
  updatedAgoMs?: number
  pinned?: boolean
  activity?: Partial<Activity>
  queuedWork?: 'none' | 'waiting' | 'failed'
  model?: string
}

export interface Activity {
  activeBackgroundAgentCount: number
  activeBackgroundCommandCount: number
  activePlanModeCount: number
  activeWorkflowCount: number
}

/** A timeline item (`data.item` of an item/* event), e.g. `{type:"toolCall", server:"asana", tool:"update_task"}`. */
export interface FakeItem {
  type: string
  id?: string
  [key: string]: unknown
}

export interface FakeEventRow {
  id: string
  scope: { kind: 'turn'; turnId: string }
  threadId: string
  seq: number
  createdAt: number
  type: string
  data: { providerThreadId: string; item: FakeItem }
}

export interface UsageWindow {
  label: string
  usedPercent: number
  resetsAt: string | null
}

export interface UsageProvider {
  providerId: string
  displayName: string
  windows: UsageWindow[]
}

export interface FakeCall {
  path: string
  args: unknown
  at: number
}

export interface FailedTurn {
  inputAccepted: boolean
  retryQueued: boolean
  turnRequestId: string
}

type Handler = (payload: unknown) => unknown
type Deliver = (event: string, payload: unknown) => Promise<unknown>
type Callback = (message: unknown) => void

/** The fake's own idea of a thread (a superset of the list row). */
interface FakeThread {
  row: ListRow
  model: string
  failedTurn: FailedTurn | null
  openItem: FakeItem | null
  turn: number
  queued: number
}

const PROJECTS = [
  { id: 'proj_hub', name: 'Рабочий хаб' },
  { id: 'proj_alpina', name: 'Alpina AI' },
  { id: 'proj_site', name: 'Alps2Alps сайт' },
  { id: 'proj_notch', name: 'Домовой' },
]

const PROVIDERS = [
  { id: 'codex', displayName: 'Codex' },
  { id: 'claude-code', displayName: 'Claude' },
  { id: 'pi', displayName: 'Pi' },
]

const READ_ONLY_HEAVY = new Set(['threads.timeline', 'threads.experimental_headState'])

function httpError(message: string, status: number): Error {
  return Object.assign(new Error(message), { status })
}

export class FakeBb {
  readonly threads = new Map<string, FakeThread>()
  readonly interactionsById = new Map<string, PendingInteraction>()
  readonly eventsByThread = new Map<string, FakeEventRow[]>()
  readonly outputs = new Map<string, string | null>()
  readonly backgroundTasks = new Map<string, Array<{ itemId: string; taskType: string; description: string }>>()
  readonly calls: FakeCall[] = []
  projects = [...PROJECTS]
  providers = [...PROVIDERS]
  /** provider-usage-local; null = the plugin is not installed (callRpc throws). */
  usage: UsageProvider[] | null = [
    { providerId: 'codex', displayName: 'Codex', windows: [{ label: 'Weekly limit', usedPercent: 58, resetsAt: null }, { label: '5h', usedPercent: 21, resetsAt: null }] },
  ]
  /** Context window use per thread (tokens used of 1 M). */
  readonly context = new Map<string, number>()
  /** Where lifecycle announcements go; default: the handlers on `this.events`. */
  deliver: Deliver
  /** Simulated latency of SDK reads (ms); 0 = resolve on the next microtask. */
  latencyMs = 0

  private seq = 0
  private interactionSeq = 0
  private readonly handlers = new Map<string, Set<Handler>>()
  private readonly subscribers = new Map<string, Set<{ threadId?: string; callback: Callback }>>()

  readonly sdk: Sdk
  readonly events: PluginEvents

  private readonly demoId?: string

  interactionId(id: string): string {
    return this.demoId ? `int_demo_${this.demoId}_${id}` : id
  }

  threadId(id: string): string {
    if (!this.demoId || id.startsWith('thr_demo_')) return id
    return `thr_demo_${this.demoId}_${id}`
  }

  private scope(spec: ThreadSpec): ThreadSpec {
    if (!this.demoId) return spec
    return { ...spec, id: this.threadId(spec.id), parent: spec.parent ? this.threadId(spec.parent) : spec.parent }
  }

  constructor(options: { deliver?: Deliver; demoId?: string } = {}) {
    this.demoId = options.demoId
    this.deliver = options.deliver ?? ((event, payload) => this.deliverOwn(event, payload))
    this.sdk = this.buildSdk()
    this.events = {
      on: (event: string, handler: Handler) => {
        const set = this.handlers.get(event) ?? new Set<Handler>()
        set.add(handler)
        this.handlers.set(event, set)
        return () => set.delete(handler)
      },
    } as unknown as PluginEvents
  }

  now(): number {
    return Date.now()
  }

  // -------------------------------------------------------------------------------------------------------------
  // Inspection

  row(id: string): ListRow {
    id = this.threadId(id)
    const thread = this.threads.get(id)
    if (thread === undefined) throw new Error(`fake bb: no thread ${id}`)
    return thread.row
  }

  callsTo(path: string): unknown[] {
    return this.calls.filter((c) => c.path === path).map((c) => c.args)
  }

  /** Calls whose path starts with `prefix` within [from, to). */
  callsBetween(from: number, to: number, prefix = ''): FakeCall[] {
    return this.calls.filter((c) => c.at >= from && c.at < to && c.path.startsWith(prefix))
  }

  childrenOf(id: string, includeHidden = true): string[] {
    return [...this.threads.values()]
      .filter((t) => t.row.parentThreadId === id && t.row.archivedAt === null && (includeHidden || t.row.visibility === 'visible'))
      .map((t) => t.row.id)
  }

  descendantsOf(id: string, includeHidden = true): string[] {
    const out: string[] = []
    const walk = (parent: string) => {
      for (const child of this.childrenOf(parent, includeHidden)) {
        out.push(child)
        walk(child)
      }
    }
    walk(id)
    return out
  }

  pendingOf(threadId: string): PendingInteraction[] {
    return [...this.interactionsById.values()].filter((i) => i.threadId === threadId && i.status === 'pending')
  }

  /** bb's DTO for a thread (GET /threads/:id). */
  dto(id: string): Record<string, unknown> {
    const thread = this.threads.get(id)
    if (thread === undefined) throw httpError(`thread ${id} not found`, 404)
    const r = thread.row
    return {
      id: r.id,
      projectId: r.projectId,
      environmentId: r.environmentId,
      providerId: r.providerId,
      title: r.title,
      titleFallback: r.titleFallback,
      sectionId: r.sectionId,
      status: r.status,
      parentThreadId: r.parentThreadId,
      sourceThreadId: r.sourceThreadId,
      lifecycleOwnerThreadId: r.lifecycleOwnerThreadId,
      originKind: r.originKind,
      originPluginId: r.originPluginId,
      visibility: r.visibility,
      parentNotifications: r.parentNotifications,
      archivedAt: r.archivedAt,
      pinnedAt: r.pinnedAt,
      deletedAt: r.deletedAt,
      lastReadAt: r.lastReadAt,
      latestAttentionAt: r.latestAttentionAt,
      createdAt: r.createdAt,
      updatedAt: r.updatedAt,
      runtime: r.runtime,
      workEnvironmentIds: r.workEnvironmentIds,
      activeBackgroundAgentCount: r.activity.activeBackgroundAgentCount,
      queuedMessageCount: thread.queued,
      failedTurn: thread.failedTurn,
      canEditMessages: true,
      canRestoreEnvironment: false,
      canSpawnChild: true,
    }
  }

  // -------------------------------------------------------------------------------------------------------------
  // Scenario verbs (each returns after bb's announcements were delivered)

  async spawn(spec: ThreadSpec): Promise<void> {
    spec = this.scope(spec)
    const now = this.now()
    const created = now - (spec.createdAgoMs ?? 60_000)
    const updated = now - (spec.updatedAgoMs ?? spec.createdAgoMs ?? 60_000)
    const status = spec.status ?? 'idle'
    const row = {
      id: spec.id,
      projectId: spec.projectId ?? 'proj_hub',
      environmentId: null,
      providerId: spec.providerId ?? 'codex',
      title: spec.title,
      titleFallback: null,
      sectionId: null,
      status: rowStatus(status),
      parentThreadId: spec.parent ?? null,
      sourceThreadId: null,
      lifecycleOwnerThreadId: null,
      originKind: null,
      originPluginId: null,
      visibility: spec.visibility ?? 'visible',
      parentNotifications: 'auto',
      archivedAt: null,
      pinnedAt: spec.pinned === true ? created : null,
      pinSortKey: null,
      deletedAt: null,
      lastReadAt: spec.read === false ? null : updated,
      latestAttentionAt: updated,
      createdAt: created,
      updatedAt: updated,
      statusChangedAt: updated,
      activity: { activeBackgroundAgentCount: 0, activeBackgroundCommandCount: 0, activePlanModeCount: 0, activeWorkflowCount: 0, ...spec.activity },
      queuedWork: spec.queuedWork ?? 'none',
      hasPendingInteraction: false,
      runtime: { displayStatus: status, failure: null },
      environmentBranchName: null,
      environmentHostId: null,
      environmentName: null,
      environmentPath: null,
      environmentStatus: null,
      environmentHostLifecycle: null,
      environmentProviderId: null,
      environmentIsWorktree: null,
      environmentWorkspaceDisplayKind: 'other',
      workEnvironmentIds: [],
    } as unknown as ListRow
    this.threads.set(spec.id, { row, model: spec.model ?? (row.providerId === 'codex' ? 'gpt-5.5' : 'claude-opus-5-5'), failedTurn: null, openItem: null, turn: 1, queued: 0 })
    this.eventsByThread.set(spec.id, [])
    await this.announce('thread.created', { thread: this.dto(spec.id) })
    this.publish(spec.id, ['thread-created'], true)
    if (status === 'active') await this.announce('thread.active', { thread: this.dto(spec.id) })
  }

  /** A batch of threads created long ago (sweep only; no announcements): idle history for hygiene and «Спят». */
  seed(specs: ThreadSpec[]): void {
    for (const item of specs) {
      const spec = this.scope(item)
      const now = this.now()
      const created = now - (spec.createdAgoMs ?? 86_400_000)
      const updated = now - (spec.updatedAgoMs ?? spec.createdAgoMs ?? 86_400_000)
      const status = spec.status ?? 'idle'
      const row = {
        id: spec.id, projectId: spec.projectId ?? 'proj_hub', environmentId: null, providerId: spec.providerId ?? 'codex',
        title: spec.title, titleFallback: null, sectionId: null, status: rowStatus(status), parentThreadId: spec.parent ?? null,
        sourceThreadId: null, lifecycleOwnerThreadId: null, originKind: null, originPluginId: null,
        visibility: spec.visibility ?? 'visible', parentNotifications: 'auto', archivedAt: null, pinnedAt: null, pinSortKey: null,
        deletedAt: null, lastReadAt: spec.read === false ? null : updated, latestAttentionAt: updated, createdAt: created,
        updatedAt: updated, statusChangedAt: updated,
        activity: { activeBackgroundAgentCount: 0, activeBackgroundCommandCount: 0, activePlanModeCount: 0, activeWorkflowCount: 0, ...spec.activity },
        queuedWork: spec.queuedWork ?? 'none', hasPendingInteraction: false, runtime: { displayStatus: status, failure: null },
        environmentBranchName: null, environmentHostId: null, environmentName: null, environmentPath: null, environmentStatus: null,
        environmentHostLifecycle: null, environmentProviderId: null, environmentIsWorktree: null,
        environmentWorkspaceDisplayKind: 'other', workEnvironmentIds: [],
      } as unknown as ListRow
      this.threads.set(spec.id, { row, model: spec.model ?? 'gpt-5.5', failedTurn: null, openItem: null, turn: 1, queued: 0 })
      this.eventsByThread.set(spec.id, [])
    }
  }

  async start(id: string): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    t.failedTurn = null
    t.turn += 1
    this.setStatus(id, 'active')
    await this.announce('thread.active', { thread: this.dto(id) })
    this.publish(id, ['status-changed'], true)
  }

  /** The concurrency queue / provisioning / host waits (SPEC §6.5). */
  async queue(id: string, status: 'pending' | 'provisioning' | 'waiting-for-host' = 'pending'): Promise<void> {
    id = this.threadId(id)
    this.setStatus(id, status)
    this.publish(id, ['status-changed'], true)
  }

  /** The agent starts an item (completing the previous open one): drives «Сейчас» and stall detection. */
  async work(id: string, item: FakeItem): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    const types: string[] = []
    if (t.openItem !== null) {
      this.appendEvent(id, 'item/completed', { ...t.openItem, status: 'completed' })
      types.push('item/completed')
    }
    const opened = { ...item, id: item.id ?? `item_${id}_${++this.seq}` }
    t.openItem = opened
    this.appendEvent(id, 'item/started', opened)
    types.push('item/started')
    t.row = { ...t.row, updatedAt: this.now() }
    this.publish(id, ['events-appended'], false, types)
    await this.announce('experimental_thread.events', { thread: this.dto(id), sequence: this.seq })
  }

  /** A pending interaction (question, approval, plan, form) on `threadId`. */
  async ask(threadId: string, payload: Record<string, unknown>, options: { id?: string; expiresInMs?: number | null; providerId?: string } = {}): Promise<PendingInteraction> {
    threadId = this.threadId(threadId)
    const now = this.now()
    const id = this.interactionId(options.id ?? `int_${++this.interactionSeq}`)
    const interaction = {
      id,
      threadId,
      turnId: `turn_${this.thread(threadId).turn}`,
      createdAt: now,
      expiresAt: options.expiresInMs === undefined || options.expiresInMs === null ? null : now + options.expiresInMs,
      status: 'pending',
      statusReason: null,
      resolution: null,
      resolvedAt: null,
      providerId: options.providerId ?? this.row(threadId).providerId,
      providerRequestId: `preq_${id}`,
      providerThreadId: `pthr_${threadId}`,
      payload,
    } as unknown as PendingInteraction
    this.interactionsById.set(id, interaction)
    const t = this.thread(threadId)
    t.row = { ...t.row, hasPendingInteraction: true, latestAttentionAt: now, updatedAt: now }
    await this.announce('interaction.pending', { thread: this.dto(threadId), interaction })
    this.publish(threadId, ['interactions-changed'], true)
    return interaction
  }

  /** The user answers in bb itself (a race for the helper, P0-32). */
  async resolveInBb(interactionId: string, resolution: unknown = { decision: 'allow_once', grantedPermissions: null }): Promise<void> {
    const id = this.interactionsById.has(interactionId) ? interactionId : this.interactionId(interactionId)
    this.markResolved(id, resolution)
    const interaction = this.interactionsById.get(id)
    if (interaction !== undefined) this.publish(interaction.threadId, ['interactions-changed'], true)
  }

  /** The user reads the thread in bb (or `threads.markRead`). */
  async read(id: string): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    t.row = { ...t.row, lastReadAt: Math.max(this.now(), t.row.latestAttentionAt) }
    await this.announce('experimental_thread.read', { thread: this.dto(id) })
    this.publish(id, ['read-state-changed'], false)
  }

  /** The turn completes: idle + unread attention + lastAssistantText. */
  async finish(id: string, lastAssistantText: string | null): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    if (t.openItem !== null) {
      this.appendEvent(id, 'item/completed', { ...t.openItem, status: 'completed' })
      t.openItem = null
    }
    if (lastAssistantText !== null) {
      const message = { type: 'agentMessage', id: `item_${id}_${++this.seq}`, text: lastAssistantText }
      this.appendEvent(id, 'item/started', message)
      this.appendEvent(id, 'item/completed', message)
    }
    this.outputs.set(id, lastAssistantText)
    const now = this.now()
    t.row = { ...t.row, latestAttentionAt: now }
    this.setStatus(id, 'idle')
    this.publish(id, ['status-changed', 'events-appended'], true, ['item/completed', 'turn/completed'])
    await this.announce('thread.idle', { thread: this.dto(id), lastAssistantText })
  }

  /** The turn dies; `rateLimit` makes it the limit variant (no cue, «Повторить после сброса»). */
  async fail(id: string, error: string, options: { rateLimit?: { resetsAtMs: number | null; label?: string } } = {}): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    t.openItem = null
    const turnRequestId = `treq_${id}_${t.turn}`
    t.failedTurn = { inputAccepted: true, retryQueued: false, turnRequestId }
    const now = this.now()
    t.row = { ...t.row, latestAttentionAt: now }
    this.setStatus(id, 'error')
    const rateLimits = options.rateLimit === undefined ? null : {
      kind: 'subscription-window', overageReason: null, overageStatus: null, providerId: t.row.providerId,
      reachedReason: 'limit', status: 'blocked',
      windows: [{ label: options.rateLimit.label ?? 'Weekly limit', providerKey: null, resetsAtMs: options.rateLimit.resetsAtMs, status: 'blocked' }],
    }
    await this.announce('turn.failed', {
      threadId: id, requestId: turnRequestId, turnId: `turn_${t.turn}`,
      errorInfo: { category: options.rateLimit === undefined ? 'stream-disconnected' : 'rate-limit', httpStatusCode: options.rateLimit === undefined ? null : 429, providerCode: null },
      inputAccepted: true, rateLimits, attemptNumber: 1, originPluginId: null,
    })
    this.publish(id, ['status-changed'], true)
    await this.announce('thread.failed', { thread: this.dto(id), error })
  }

  async archive(id: string): Promise<string[]> {
    id = this.threadId(id)
    const ids = [id, ...this.descendantsOf(id)]
    const now = this.now()
    for (const tid of ids) {
      const t = this.thread(tid)
      t.row = { ...t.row, archivedAt: now }
    }
    for (const tid of ids) {
      await this.announce('thread.archived', { thread: this.dto(tid) })
      this.publish(tid, ['archived-changed'], false)
    }
    return ids
  }

  async setActivity(id: string, activity: Partial<Activity>): Promise<void> {
    id = this.threadId(id)
    const t = this.thread(id)
    t.row = { ...t.row, activity: { ...t.row.activity, ...activity } }
    this.publish(id, ['status-changed'], true)
  }

  // -------------------------------------------------------------------------------------------------------------
  // Internals

  private thread(id: string): FakeThread {
    const thread = this.threads.get(id)
    if (thread === undefined) throw httpError(`thread ${id} not found`, 404)
    return thread
  }

  private setStatus(id: string, status: DisplayStatus): void {
    const t = this.thread(id)
    const now = this.now()
    t.row = {
      ...t.row,
      status: rowStatus(status),
      runtime: { displayStatus: status, failure: null },
      statusChangedAt: now,
      updatedAt: now,
    } as ListRow
  }

  private appendEvent(threadId: string, type: string, item: FakeItem): void {
    const list = this.eventsByThread.get(threadId) ?? []
    const seq = ++this.seq
    list.push({
      id: `evt_${seq}`,
      scope: { kind: 'turn', turnId: `turn_${this.thread(threadId).turn}` },
      threadId,
      seq,
      createdAt: this.now(),
      type,
      data: { providerThreadId: `pthr_${threadId}`, item },
    })
    this.eventsByThread.set(threadId, list)
  }

  private markResolved(interactionId: string, resolution: unknown): void {
    const interaction = this.interactionsById.get(interactionId)
    if (interaction === undefined) return
    this.interactionsById.set(interactionId, { ...interaction, status: 'resolved', resolution, resolvedAt: this.now() } as unknown as PendingInteraction)
    const t = this.thread(interaction.threadId)
    t.row = { ...t.row, hasPendingInteraction: this.pendingOf(interaction.threadId).length > 0, updatedAt: this.now() }
  }

  /** Announces a lifecycle event to the plugin (bb.events). */
  async announce(event: string, payload: unknown): Promise<void> {
    await this.deliver(event, payload)
  }

  private async deliverOwn(event: string, payload: unknown): Promise<void> {
    const run = async (name: string, body: unknown) => {
      for (const handler of [...(this.handlers.get(name) ?? [])]) {
        try {
          await handler(body)
        } catch {
          // bb isolates handler errors (fire-and-forget)
        }
      }
    }
    await run(event, payload)
    const settled: Record<string, string> = { 'thread.idle': 'completed', 'thread.failed': 'failed', 'thread.archived': 'archived', 'thread.deleted': 'deleted' }
    const outcome = settled[event]
    if (outcome !== undefined) await run('experimental_thread.settled', { outcome, ...(payload as object) })
  }

  /** A `thread:changed` realtime message (what bb.sdk.subscribe delivers). */
  publish(id: string, changes: string[], withStatus: boolean, eventTypes: string[] = []): void {
    const t = this.threads.get(id)
    if (t === undefined) return
    const r = t.row
    const message = {
      type: 'changed',
      entity: 'thread',
      id,
      changes,
      metadata: {
        projectId: r.projectId,
        hasPendingInteraction: r.hasPendingInteraction,
        ...(eventTypes.length > 0 ? { eventTypes } : {}),
        ...(withStatus
          ? { statusChange: { status: r.status, runtime: r.runtime, activity: r.activity, latestAttentionAt: r.latestAttentionAt, statusChangedAt: r.statusChangedAt, updatedAt: r.updatedAt } }
          : {}),
      },
    }
    for (const sub of [...(this.subscribers.get('thread:changed') ?? [])]) {
      if (sub.threadId !== undefined && sub.threadId !== id) continue
      try {
        sub.callback(message)
      } catch {
        // a throwing subscriber must not break the fake
      }
    }
  }

  /** `realtime:connection` (reconnect → the model re-sweeps). */
  connection(state: 'connected' | 'connecting' | 'disconnected', reconnected: boolean): void {
    for (const sub of [...(this.subscribers.get('realtime:connection') ?? [])]) sub.callback({ state, reconnected, reconnectDelayMs: 0 })
  }

  private async answer<T>(path: string, args: unknown, body: () => T): Promise<T> {
    this.calls.push({ path, args, at: this.now() })
    if (this.latencyMs > 0) await new Promise((resolve) => setTimeout(resolve, this.latencyMs))
    else await Promise.resolve()
    return body()
  }

  private visibleRows(args: { archived?: boolean; includeHidden?: boolean }): ListRow[] {
    return [...this.threads.values()]
      .map((t) => t.row)
      .filter((r) => r.deletedAt === null)
      .filter((r) => (args.archived === true ? r.archivedAt !== null : r.archivedAt === null))
      .filter((r) => args.includeHidden === true || r.visibility === 'visible')
  }

  private buildSdk(): Sdk {
    type Args = Record<string, unknown>
    const ids = (a: Args, key = 'threadIds') => (a[key] as readonly string[] | undefined) ?? []
    const sdk = {
      subscribe: (args: { event: string; threadId?: string; callback: Callback }) => {
        this.calls.push({ path: 'subscribe', args: { event: args.event, threadId: args.threadId }, at: this.now() })
        const set = this.subscribers.get(args.event) ?? new Set()
        const entry = { threadId: args.threadId, callback: args.callback }
        set.add(entry)
        this.subscribers.set(args.event, set)
        return () => set.delete(entry)
      },
      threads: {
        list: (a: Args) => this.answer('threads.list', a, () => {
          let rows = this.visibleRows(a as { archived?: boolean; includeHidden?: boolean })
          const wanted = a.threadIds as readonly string[] | undefined
          if (wanted !== undefined) {
            rows = [...this.threads.values()].map((t) => t.row).filter((r) => wanted.includes(r.id) && r.deletedAt === null)
            if (a.includeHidden !== true) rows = rows.filter((r) => r.visibility === 'visible')
          }
          if (typeof a.parentThreadId === 'string') rows = rows.filter((r) => r.parentThreadId === a.parentThreadId)
          if (a.hasParent === false) rows = rows.filter((r) => r.parentThreadId === null)
          if (a.hasParent === true) rows = rows.filter((r) => r.parentThreadId !== null)
          if (typeof a.projectId === 'string') rows = rows.filter((r) => r.projectId === a.projectId)
          rows.sort((x, y) => y.updatedAt - x.updatedAt)
          const offset = (a.offset as number | undefined) ?? 0
          return rows.slice(offset, offset + ((a.limit as number | undefined) ?? 200)).map((r) => ({ ...r }))
        }),
        count: (a: Args) => this.answer('threads.count', a, () => ({ count: this.visibleRows(a as { archived?: boolean }).length })),
        get: (a: Args) => this.answer('threads.get', a, () => this.dto(a.threadId as string)),
        output: (a: Args) => this.answer('threads.output', a, () => ({ output: this.outputs.get(a.threadId as string) ?? null })),
        context: (a: Args) => this.answer('threads.context', a, () => ({
          usage: { usedTokens: this.context.get(a.threadId as string) ?? 240_000, modelContextWindow: 1_000_000, estimated: false },
        })),
        defaultExecutionOptions: (a: Args) => this.answer('threads.defaultExecutionOptions', a, () => ({
          model: this.thread(a.threadId as string).model, permissionMode: 'full', reasoningLevel: 'high', serviceTier: null, source: 'thread',
        })),
        timeline: (a: Args) => this.answer('threads.timeline', a, () => ({ rows: [], heavy: 'x'.repeat(10_000) })),
        experimental_headState: (a: Args) => this.answer('threads.experimental_headState', a, () => ({ pendingTodos: [], providerCommands: [] })),
        experimental_backgroundTasks: {
          list: (a: Args) => this.answer('threads.experimental_backgroundTasks.list', a, () => ({
            backgroundTasks: (this.backgroundTasks.get(a.threadId as string) ?? []).map((t) => ({ ...t, taskStatus: 'running', stoppable: true })),
          })),
          stop: (a: Args) => this.answer('threads.experimental_backgroundTasks.stop', a, () => ({ ok: true })),
        },
        experimental_listDescendants: (a: Args) => this.answer('threads.experimental_listDescendants', a, () => ({
          threads: ids(a).map((threadId) => ({ threadId, descendantIds: this.descendantsOf(threadId, a.includeHidden === true) })),
        })),
        experimental_listAncestors: (a: Args) => this.answer('threads.experimental_listAncestors', a, () => ({
          threads: ids(a).map((threadId) => {
            const ancestorIds: string[] = []
            let parent = this.threads.get(threadId)?.row.parentThreadId ?? null
            while (parent !== null && ancestorIds.length < 64) {
              ancestorIds.push(parent)
              parent = this.threads.get(parent)?.row.parentThreadId ?? null
            }
            return { threadId, ancestorIds }
          }),
        })),
        experimental_listCascade: (a: Args) => this.answer('threads.experimental_listCascade', a, () => ({
          threads: ids(a).map((threadId) => ({ threadId, cascadeThreadIds: this.descendantsOf(threadId) })),
        })),
        childSummary: (a: Args) => this.answer('threads.childSummary', a, () => ({
          nonDeletedChildCount: this.childrenOf(a.threadId as string).length,
          unarchivedDescendantCount: this.descendantsOf(a.threadId as string).length,
        })),
        events: {
          list: (a: Args) => this.answer('threads.events.list', a, () => {
            let rows = [...(this.eventsByThread.get(a.threadId as string) ?? [])]
            const types = a.types as readonly string[] | undefined
            if (types !== undefined) rows = rows.filter((e) => types.includes(e.type))
            if (typeof a.afterSeq === 'number') rows = rows.filter((e) => e.seq > (a.afterSeq as number))
            if (a.order === 'desc') rows.reverse()
            return rows.slice(0, (a.limit as number | undefined) ?? 50)
          }),
        },
        interactions: {
          list: (a: Args) => this.answer('threads.interactions.list', a, () => this.pendingOf(a.threadId as string)),
          get: (a: Args) => this.answer('threads.interactions.get', a, () => {
            const found = this.interactionsById.get(a.interactionId as string)
            if (found === undefined || found.threadId !== a.threadId) throw httpError('interaction not found', 404)
            return found
          }),
          resolve: (a: Args) => this.answer('threads.interactions.resolve', a, () => {
            const found = this.interactionsById.get(a.interactionId as string)
            if (found === undefined) throw httpError('interaction not found', 404)
            if (found.status !== 'pending') throw httpError('interaction is not pending', 409)
            this.markResolved(found.id, a.resolution)
            this.publish(found.threadId, ['interactions-changed'], true)
            return {}
          }),
          respond: (a: Args) => this.answer('threads.interactions.respond', a, () => {
            this.markResolved(a.interactionId as string, { value: a.value })
            return {}
          }),
          cancel: (a: Args) => this.answer('threads.interactions.cancel', a, () => {
            this.markResolved(a.interactionId as string, { cancelled: true })
            return {}
          }),
        },
        open: (a: Args) => this.answer('threads.open', a, () => ({ delivered: 1 })),
        markRead: (a: Args) => this.answer('threads.markRead', a, () => {
          const id = a.threadId as string
          const t = this.thread(id)
          t.row = { ...t.row, lastReadAt: Math.max(this.now(), t.row.latestAttentionAt) }
          queueMicrotask(() => void this.announce('experimental_thread.read', { thread: this.dto(id) }))
          this.publish(id, ['read-state-changed'], false)
          return this.dto(id)
        }),
        markUnread: (a: Args) => this.answer('threads.markUnread', a, () => {
          const id = a.threadId as string
          const t = this.thread(id)
          t.row = { ...t.row, lastReadAt: null }
          this.publish(id, ['read-state-changed'], false)
          return this.dto(id)
        }),
        send: (a: Args) => this.answer('threads.send', a, () => {
          const t = this.thread(a.threadId as string)
          const busy = t.row.runtime.displayStatus === 'active' || t.row.runtime.displayStatus === 'starting'
          const mode = a.mode as string
          if (busy && (mode === 'queue-if-active' || (mode === 'steer-if-supported' && t.row.providerId !== 'codex') || mode === 'auto')) {
            t.queued += 1
            return { ok: true, delivery: 'queued', queuedMessage: { id: `qm_${++this.seq}`, waitingOn: { kind: 'thread-busy' } } }
          }
          return { ok: true, delivery: 'sent', messageSequence: ++this.seq }
        }),
        stop: (a: Args) => this.answer('threads.stop', a, () => {
          this.setStatus(a.threadId as string, 'idle')
          this.publish(a.threadId as string, ['status-changed'], true)
          return { ok: true, status: 'idle' }
        }),
        retry: (a: Args) => this.answer('threads.retry', a, () => {
          const t = this.thread(a.threadId as string)
          if (t.failedTurn === null) throw httpError('nothing to retry', 409)
          t.failedTurn = { ...t.failedTurn, retryQueued: true }
          const sendAt = (a.sendAt as number | undefined) ?? null
          return sendAt === null
            ? { ok: true, delivery: 'sent', attempt: 2, turnRequestId: t.failedTurn.turnRequestId }
            : { ok: true, delivery: 'queued', attempt: 2, queuedMessageId: `qm_${++this.seq}`, sendAt, turnRequestId: t.failedTurn.turnRequestId, waitingOn: { kind: 'time' } }
        }),
        archive: (a: Args) => this.answer('threads.archive', a, () => {
          const id = a.threadId as string
          const archived = [id, ...this.descendantsOf(id)]
          const now = this.now()
          for (const tid of archived) {
            const t = this.thread(tid)
            t.row = { ...t.row, archivedAt: now }
            this.publish(tid, ['archived-changed'], false)
          }
          queueMicrotask(() => {
            void (async () => {
              for (const tid of archived) await this.announce('thread.archived', { thread: this.dto(tid) })
            })()
          })
          return { ok: true, archivedThreadIds: archived }
        }),
        unarchive: (a: Args) => this.answer('threads.unarchive', a, () => {
          const id = a.threadId as string
          const t = this.thread(id)
          t.row = { ...t.row, archivedAt: null }
          this.publish(id, ['archived-changed'], false)
          queueMicrotask(() => void this.announce('thread.unarchived', { thread: this.dto(id) }))
          return { ok: true }
        }),
        queuedMessages: {
          list: (a: Args) => this.answer('threads.queuedMessages.list', a, () => []),
        },
      },
      projects: {
        list: (a: Args = {}) => this.answer('projects.list', a, () => this.projects.map((p) => ({ ...p }))),
      },
      providers: {
        list: (a: Args = {}) => this.answer('providers.list', a, () => this.providers.map((p) => ({ ...p }))),
      },
      system: {
        version: (a: Args = {}) => this.answer('system.version', a, () => ({ currentVersion: '0.52.0' })),
        attention: (a: Args = {}) => this.answer('system.attention', a, () => ({ hasAttention: [...this.threads.values()].some((t) => t.row.hasPendingInteraction) })),
        usageLimits: (a: Args = {}) => this.answer('system.usageLimits', a, () => {
          const out: Record<string, unknown> = {}
          for (const p of this.usage ?? []) {
            out[p.providerId] = { status: 'ok', accountEmail: null, planLabel: null, windows: p.windows.map((w) => ({ ...w })) }
          }
          return out
        }),
      },
      plugins: {
        token: (a: Args = {}) => this.answer('plugins.token', a, () => ({ ok: true, token: 'tok-demo' })),
        callRpc: (a: Args) => this.answer('plugins.callRpc', a, () => {
          if (a.pluginId !== 'provider-usage-local' || a.method !== 'getUsage' || this.usage === null) {
            throw httpError(`plugin ${String(a.pluginId)} is not installed`, 404)
          }
          const observedAt = this.now()
          return {
            machines: [{
              machineId: 'local',
              label: 'Этот Mac',
              providers: this.usage.map((p) => ({
                providerId: p.providerId,
                displayName: p.displayName,
                usage: { status: 'ok', planLabel: 'Pro', windows: p.windows.map((w) => ({ ...w, cost: null })), observedAt },
              })),
            }],
          }
        }),
      },
    }
    return sdk as unknown as Sdk
  }

  /** True for the two calls that must never be on a hot path (P0-24). */
  static isHeavyRead(path: string): boolean {
    return READ_ONLY_HEAVY.has(path)
  }
}

function rowStatus(status: DisplayStatus): ListRow['status'] {
  if (status === 'active' || status === 'starting' || status === 'stopping') return status as ListRow['status']
  if (status === 'error') return 'error' as ListRow['status']
  return 'idle' as ListRow['status']
}
