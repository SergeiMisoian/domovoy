// TEMPORARY v0 → v1 adapter (WP-0). Implements the `DomovoyModel` seam (src/contract/seams.ts) on top of the
// foundation model (store.ts + derive.ts + alerts.ts, v0 types) so the server, bridge and helper can run on the
// `domovoy.v1` contract from day one.
//
// WP-1 (plugin-model) REPLACES this file with the real model (families, classify, rank, ears, settle, now, result,
// stall, requests, transients, viewport budget). Known gaps, all by design of "well enough for the skeleton":
//   - no stalled state, no doneDecayMin, no digest, no 1.2 s read gate, no 2 s / 20 s batching;
//   - «Сейчас» is mapped from the v0 activity kind (no MCP verb map, no wait phrases);
//   - Итог = the v0 preview line; facts carry only the child roll-up;
//   - patches diff the whole v1 snapshot per family with JSON.stringify (the real model hashes dirty families);
//   - hygiene.stale is 0; usage comes from v0 `system.usageLimits`, not provider-usage-local.
import type { DomovoyModel, ModelConfig, ModelCounters, ModelDeps, PluginEvents, SessionInputs } from '../contract/seams.ts'
import type {
  Approval,
  Ears,
  Family,
  FamilyState,
  Lane,
  Meter,
  Member,
  NowLine,
  Patch,
  PatchOp,
  Presence,
  ProjectRef,
  Request,
  Seg,
  Snapshot,
  ToolVerb,
  Transient,
  Viewport,
} from '../contract/v1.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'
import type { RealtimeConnectionMessage, ThreadChangedMessage } from '../shared/sdk-types.ts'
import { commandDanger, toolDanger } from './danger.ts'
import { NotchModel, errorText } from './store.ts'
import type * as V0 from './v0-types.ts'

/** ≤ 4 Hz patch flush (SPEC §10.4). */
export const PATCH_FLUSH_MS = 250
const MAX_LIVE_FAMILIES = 60
const MAX_IDLE_FAMILIES = 10
const MAX_MEMBERS = 8

const V0_SETTINGS: V0.ClientSettings = {
  language: 'ru',
  appearance: 'black',
  sounds: 'soft',
  volume: 25,
  showCompanion: true,
  hoverToOpen: false,
  openDoneOnHover: false,
  hotkey: '',
  maxRows: 50,
  quietHours: { enabled: false, from: '22:00', to: '08:00' },
  display: 'notch',
}

const STATE_ORDER: readonly FamilyState[] = ['needs', 'failed', 'stalled', 'running', 'queued', 'done', 'idle']
const iso = (ms: number) => new Date(ms).toISOString()

function v1State(state: V0.RowState): FamilyState {
  return state === 'error' ? 'failed' : state
}

/** Stable dusty-colour index for a project (SPEC §7.2). */
export function projectMark(projectId: string): number {
  let h = 2166136261
  for (let i = 0; i < projectId.length; i += 1) h = Math.imul(h ^ projectId.charCodeAt(i), 16777619)
  return (h >>> 0) % 8
}

function cut(text: string, max: number): string {
  const line = text.replace(/\s+/g, ' ').trim()
  if (line.length <= max) return line
  const slice = line.slice(0, max - 1)
  const space = slice.lastIndexOf(' ')
  return `${(space > max * 0.6 ? slice.slice(0, space) : slice).trimEnd()}…`
}

const TOOL_VERBS: ReadonlyArray<readonly [ToolVerb, RegExp]> = [
  ['send', /send|post|reply|publish|share|invite/],
  ['comment', /comment/],
  ['move', /move|reschedule/],
  ['create', /create|add/],
  ['update', /update|edit|set|patch/],
  ['delete', /delete|archive|remove/],
  ['search', /search|list|find|query/],
  ['read', /get|read|fetch|view/],
]

/** v0 activity → structured «Сейчас» (coarse; WP-1's now.ts implements SPEC §6.4 fully). */
export function nowFromV0(now: V0.NowDoing | null): NowLine | null {
  if (now === null) return null
  const subject = now.subject.trim()
  switch (now.kind) {
    case 'thinking':
      return { verb: 'think' }
    case 'writing':
      return { verb: 'write' }
    case 'editing': {
      const match = /^(.*?)(?: \+(\d+))?$/.exec(subject)
      const file = (match?.[1] ?? subject).split('/').pop() ?? subject
      return { verb: 'edit', arg: file, more: Number(match?.[2] ?? 0) }
    }
    case 'command': {
      if (/\bgit\s+push\b/.test(subject)) return { verb: 'push', outbound: true }
      if (/\b(?:test|vitest|jest|pytest)\b/.test(subject)) return { verb: 'test' }
      if (/\b(?:build|tsc|swiftc)\b/.test(subject)) return { verb: 'build' }
      if (/^git\s+(?:status|diff|log)\b/.test(subject)) return { verb: 'git' }
      return { verb: 'run', arg: cut(subject, 40) }
    }
    case 'reading':
      return subject === '' ? { verb: 'read' } : { verb: 'read', arg: subject.split('/').pop() ?? subject }
    case 'searching':
      return { verb: 'search', arg: cut(subject, 36) }
    case 'web':
      return subject.includes('.') && !subject.includes(' ') ? { verb: 'fetch', arg: subject } : { verb: 'web' }
    case 'tool': {
      const [server, tool] = subject.includes(' · ') ? subject.split(' · ') : [null, subject]
      const service = server === null || server === undefined ? undefined : server.charAt(0).toUpperCase() + server.slice(1)
      const name = tool ?? subject
      const verb = TOOL_VERBS.find(([, re]) => re.test(name.toLowerCase()))?.[0]
      const line: NowLine = { verb: 'tool', tool: name }
      if (service !== undefined) line.service = service
      if (verb !== undefined) line.toolVerb = verb
      if (verb === 'send' || verb === 'comment') line.outbound = true
      return line
    }
    case 'delegating':
      return { verb: 'delegate', arg: cut(subject, 60) }
    case 'planning':
      return { verb: 'plan' }
    case 'waiting':
      return subject === '' ? null : { verb: 'bg', arg: cut(subject, 60) }
    default:
      return null
  }
}

interface Built {
  snapshot: Snapshot
  familyJson: Map<string, string>
}

export class V1Model implements DomovoyModel {
  readonly ready: Promise<void>
  private readonly v0: NotchModel
  private readonly deps: ModelDeps
  private readonly timers: Timers
  private config: ModelConfig
  private session: SessionInputs
  private presence: Presence = { type: 'presence', away: false, bbFrontmost: false, fullscreen: null, reduceMotion: false }
  private viewport: Viewport | null = null
  private rev_ = 0
  private last: Built | null = null
  private flushTimer: unknown = null
  private pendingAlerts: V0.AlertEvent[] = []
  private readonly patchListeners = new Set<(patch: Patch) => void>()
  private readonly transientListeners = new Set<(transient: Transient) => void>()
  private transientSeq = 0
  private patches = 0
  private readonly startedAt: number
  private disposed = false
  private readonly unsubscribe: () => void

  constructor(deps: ModelDeps) {
    this.deps = deps
    this.timers = deps.timers ?? realTimers
    this.config = deps.config
    this.session = deps.session
    this.startedAt = this.timers.now()
    this.v0 = new NotchModel({
      sdk: deps.sdk,
      log: deps.log,
      config: () => ({ lang: this.config.lang, idleWindowHours: 24 }),
      timers: this.timers,
    })
    this.ready = this.v0.ready
    this.unsubscribe = this.v0.onMessage((message) => {
      if (message.type === 'alert') this.pendingAlerts.push(message.alert)
      this.scheduleFlush()
    })
  }

  /** The foundation model, for tests and the CLI's raw counters only. */
  get foundation(): NotchModel {
    return this.v0
  }

  get rev(): number {
    return this.rev_
  }

  snapshot(): Snapshot {
    if (this.last === null) this.last = this.build()
    return { ...this.last.snapshot, rev: this.rev_, now: iso(this.timers.now()) }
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
    // The foundation model reads detail for every shown thread; the viewport budget is WP-1's (SPEC §10.5).
  }

  setPresence(presence: Presence): void {
    this.presence = presence
  }

  configure(config: ModelConfig): void {
    const langChanged = config.lang !== this.config.lang
    this.config = config
    if (langChanged) this.v0.settingsChanged()
    this.scheduleFlush()
  }

  setSession(session: SessionInputs): void {
    this.session = session
    this.scheduleFlush()
  }

  request(requestId: string): Request | undefined {
    return this.snapshot().requests.find((r) => r.id === requestId)
  }

  touched(threadId: string): void {
    this.v0.requestRows([threadId])
  }

  connectEvents(events: PluginEvents): void {
    const m = this.v0
    events.on('interaction.pending', ({ thread, interaction }) => m.onInteractionPending(thread, interaction))
    events.on('thread.idle', ({ thread, lastAssistantText }) => m.onThreadIdle(thread, lastAssistantText))
    events.on('thread.failed', ({ thread, error }) => m.onThreadFailed(thread, error))
    events.on('thread.created', ({ thread }) => m.onThreadTouched(thread))
    events.on('thread.active', ({ thread }) => m.onThreadTouched(thread))
    events.on('thread.archived', ({ thread }) => m.onThreadTouched(thread))
    events.on('thread.unarchived', ({ thread }) => m.onThreadTouched(thread))
    events.on('thread.deleted', ({ thread }) => m.onThreadDeleted(thread.id))
    events.on('experimental_thread.read', ({ thread }) => m.onThreadTouched(thread))
    events.on('experimental_thread.parentChanged', ({ thread }) => m.onThreadTouched(thread))
    events.on('experimental_thread.events', ({ thread }) => m.onThreadEvents(thread.id))
    events.on('experimental_thread.settled', (event) => {
      if (event.outcome === 'cancelled') m.onThreadTouched(event.thread)
    })
  }

  async run(signal: AbortSignal): Promise<void> {
    const offs: Array<() => void> = []
    try {
      offs.push(
        this.deps.sdk.subscribe({
          event: 'thread:changed',
          callback: (message) => this.v0.handleThreadChanged(message as ThreadChangedMessage),
        }),
        this.deps.sdk.subscribe({
          event: 'realtime:connection',
          callback: (message) => this.v0.handleConnection(message as RealtimeConnectionMessage),
        }),
      )
    } catch (error) {
      // [A] S0.1: subscribe inside a plugin service is unverified; events + sweeps are the fallback (SPEC §11.1).
      this.deps.log.warn(`realtime subscription unavailable, relying on events and sweeps: ${errorText(error)}`)
    }
    try {
      await this.v0.start(signal)
    } finally {
      for (const off of offs) off()
    }
  }

  counters(): ModelCounters {
    const s = this.v0.stats()
    const seconds = Math.max(1, (this.timers.now() - this.startedAt) / 1000)
    const snap = this.last?.snapshot
    return {
      ready: s.ready,
      rev: this.rev_,
      families: snap?.families.length ?? 0,
      requests: snap?.requests.length ?? 0,
      threads: s.rows,
      sweeps: s.sweeps,
      lastSweepAt: s.lastSweepAt,
      lastSweepError: s.lastSweepError,
      eventsPerSec: (s.realtimeMessages + s.lifecycleEvents) / seconds,
      detailReadsPerSec: s.detailReads / seconds,
      detailReadsQueued: 0,
      detailReadsDropped: 0,
      patchesPerSec: this.patches / seconds,
      realtimeLive: s.live,
    }
  }

  dispose(): void {
    this.disposed = true
    if (this.flushTimer !== null) this.timers.clearTimeout(this.flushTimer)
    this.flushTimer = null
    this.unsubscribe()
    this.v0.dispose()
    this.patchListeners.clear()
    this.transientListeners.clear()
  }

  // ---------------------------------------------------------------------------------------------------------------
  // Flush: diff → one patch, then transients

  private scheduleFlush(): void {
    if (this.flushTimer !== null || this.disposed) return
    this.flushTimer = this.timers.setTimeout(() => {
      this.flushTimer = null
      this.flush()
    }, PATCH_FLUSH_MS)
  }

  /** Builds the current v1 view, emits the difference as one patch and any pending transients. */
  flush(): void {
    if (this.disposed) return
    const next = this.build()
    const prev = this.last
    this.last = next
    if (prev !== null) {
      const ops = diff(prev, next)
      if (ops.length > 0) {
        this.rev_ += 1
        this.patches += 1
        const patch: Patch = { type: 'patch', rev: this.rev_, ops }
        for (const listener of this.patchListeners) safe(() => listener(patch), this.deps.log)
      }
    }
    const alerts = this.pendingAlerts
    this.pendingAlerts = []
    for (const alert of alerts) {
      const transient = this.transientFor(alert, next.snapshot)
      if (transient === null) continue
      for (const listener of this.transientListeners) safe(() => listener(transient), this.deps.log)
    }
  }

  private muted(): boolean {
    const quiet = this.session.quietUntil !== null && Date.parse(this.session.quietUntil) > this.timers.now()
    return quiet || this.session.presenting || this.presence.away
  }

  private transientFor(alert: V0.AlertEvent, snapshot: Snapshot): Transient | null {
    if (this.muted()) return null
    this.transientSeq += 1
    const base = { type: 'transient' as const, id: `tr_${this.startedAt.toString(36)}_${this.transientSeq}`, at: iso(alert.at) }
    switch (alert.kind) {
      case 'needs': {
        const request = snapshot.requests.find((r) => r.id === alert.interactionId)
        if (request === undefined) return null
        const signals = this.config.signals
        const signal = signals === 'all' || (signals === 'questions' && (request.kind === 'question' || request.kind === 'plan'))
        const cue = signal && this.config.helper.sound ? ('knock' as const) : null
        return { ...base, kind: 'alert', requestIds: [request.id], nod: signal, signal, cue }
      }
      case 'error': {
        const family = snapshot.families.find((f) => f.id === alert.threadId)
        if (family === undefined) return null
        const rateLimited = family.error?.rateLimit != null
        return { ...base, kind: 'failure', familyId: family.id, signal: true, cue: rateLimited || !this.config.helper.sound ? null : 'fail' }
      }
      case 'done': {
        if (this.presence.bbFrontmost) return null
        const family = snapshot.families.find((f) => f.id === alert.threadId)
        if (family === undefined) return null
        const result = family.result ?? {
          line: alert.body === null ? '' : cut(alert.body, 160),
          facts: { durationMs: null, children: null, link: null },
          hasQuestion: false,
        }
        return {
          ...base,
          kind: 'toast',
          items: [{ familyId: family.id, title: family.title, result }],
          cue: this.config.helper.sound ? 'done' : null,
        }
      }
      default:
        return null
    }
  }

  // ---------------------------------------------------------------------------------------------------------------
  // v0 snapshot → v1 snapshot

  private build(): Built {
    const v0 = this.v0.snapshot(V0_SETTINGS)
    const now = this.timers.now()
    const byId = new Map(v0.threads.map((t) => [t.id, t]))
    const providerCounts = new Map<string, number>()
    for (const t of v0.threads) {
      if (t.state !== 'idle') providerCounts.set(t.providerId, (providerCounts.get(t.providerId) ?? 0) + 1)
    }
    const dominant = [...providerCounts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? 'codex'
    const project = (t: V0.NotchThread): ProjectRef => ({
      id: t.projectId,
      name: t.projectName ?? t.projectId,
      mark: projectMark(t.projectId),
    })
    const title = (t: V0.NotchThread) => ({ tag: t.tag, text: t.title })
    const isRoot = (t: V0.NotchThread) => t.parentId === null || !byId.has(t.parentId)
    const ancestors = (t: V0.NotchThread): V0.NotchThread[] => {
      const out: V0.NotchThread[] = []
      let parent = t.parentId === null ? undefined : byId.get(t.parentId)
      for (let guard = 0; parent !== undefined && guard < 64; guard += 1) {
        out.unshift(parent)
        parent = parent.parentId === null ? undefined : byId.get(parent.parentId)
      }
      return out
    }
    const rootOf = (t: V0.NotchThread) => ancestors(t)[0] ?? t

    // Requests (oldest first)
    const requests: Request[] = []
    for (const i of [...v0.interactions].sort((a, b) => a.createdAt - b.createdAt)) {
      const thread = byId.get(i.threadId)
      if (thread === undefined) continue
      const request = toRequest(i, thread, {
        familyId: rootOf(thread).id,
        breadcrumb: ancestors(thread).map((a) => ({ threadId: a.id, title: title(a) })),
        project: project(thread),
        provider: thread.providerId === dominant ? null : thread.providerLabel,
      })
      if (request !== null) requests.push(request)
    }
    const requestsByFamily = new Map<string, string[]>()
    for (const r of requests) requestsByFamily.set(r.familyId, [...(requestsByFamily.get(r.familyId) ?? []), r.id])

    // Families
    const families: Family[] = []
    for (const root of v0.threads.filter(isRoot)) {
      const members = v0.threads.filter((t) => t.id !== root.id && rootOf(t).id === root.id)
      const states = [root, ...members].map((t) => v1State(t.state))
      let state: FamilyState = STATE_ORDER.find((s) => states.includes(s)) ?? 'idle'
      if (state === 'failed' && root.state !== 'error') state = STATE_ORDER.find((s) => s !== 'failed' && states.includes(s)) ?? 'idle'
      const live = states.some((s) => s === 'running' || s === 'queued' || s === 'stalled')
      const lane: Lane =
        state === 'failed' ? 'needs' : live ? 'working' : state === 'needs' ? 'needs' : state === 'done' ? 'done' : 'idle'
      const c = root.children
      const rollup = c.total > 0 ? { total: c.total, done: c.done, live: c.running, needs: c.needs, failed: c.error, queued: 0 } : null
      const notable = [...members]
        .filter((m) => m.state !== 'done' && m.state !== 'idle')
        .sort((a, b) => STATE_ORDER.indexOf(v1State(a.state)) - STATE_ORDER.indexOf(v1State(b.state)))
        .slice(0, MAX_MEMBERS)
      const shown = new Set(notable.map((m) => m.id))
      const rest = members.filter((m) => !shown.has(m.id))
      const memberRows: Member[] = notable.map((m) => {
        const row: Member = {
          id: m.id,
          depth: Math.max(1, m.depth),
          title: title(m),
          state: v1State(m.state),
          now: nowFromV0(m.nowDoing),
          since: iso(m.runningSince ?? m.latestAttentionAt),
          error: m.state === 'error' && m.error !== null ? { text: m.error, rateLimit: null } : null,
        }
        if (m.projectId !== root.projectId) row.project = project(m)
        return row
      })
      const background =
        root.background.workflows > 0 ? 'workflow' : root.background.commands > 0 ? 'command' : root.background.agents > 0 ? 'agent' : null
      families.push({
        id: root.id,
        rank: 0,
        state,
        lane,
        title: title(root),
        project: project(root),
        provider: root.providerId === dominant ? null : root.providerLabel,
        providerName: root.providerLabel || root.providerId,
        model: root.model,
        since: iso(root.runningSince ?? root.latestAttentionAt),
        unread: root.unread,
        pinned: root.pinned,
        now:
          nowFromV0(root.nowDoing) ??
          (root.state === 'queued' ? { verb: 'limit' } : live && c.running > 0 ? { verb: 'waitChildren', n: c.running } : null),
        result:
          state === 'done' && root.preview !== null
            ? {
                line: cut(root.preview, 160),
                facts: { durationMs: null, children: rollup === null ? null : { done: rollup.done, total: rollup.total, failed: rollup.failed }, link: null },
                hasQuestion: /\?\s*$/.test(root.preview),
              }
            : null,
        error: root.state === 'error' ? { text: root.error ?? '', rateLimit: null } : null,
        rollup,
        ladder: rollup === null ? null : ladder(rollup),
        members: memberRows,
        more:
          rest.length === 0
            ? null
            : {
                n: rest.length,
                done: rest.filter((m) => m.state === 'done' || m.state === 'idle').length,
                live: rest.filter((m) => m.state === 'running').length,
                queued: rest.filter((m) => m.state === 'queued').length,
                failed: rest.filter((m) => m.state === 'error').length,
              },
        context: root.contextPercent,
        queued: 0,
        background,
        requestIds: requestsByFamily.get(root.id) ?? [],
      })
    }
    const oldestRequest = new Map<string, number>()
    for (const r of requests) if (!oldestRequest.has(r.familyId)) oldestRequest.set(r.familyId, Date.parse(r.createdAt))
    families.sort((a, b) => {
      const sa = STATE_ORDER.indexOf(a.state)
      const sb = STATE_ORDER.indexOf(b.state)
      if (sa !== sb) return sa - sb
      if (a.state === 'needs') return (oldestRequest.get(a.id) ?? 0) - (oldestRequest.get(b.id) ?? 0)
      if (a.state === 'queued') return Date.parse(a.since) - Date.parse(b.since)
      return Date.parse(b.since) - Date.parse(a.since)
    })
    const liveFamilies = families.filter((f) => f.lane !== 'idle').slice(0, MAX_LIVE_FAMILIES)
    const idleFamilies = families.filter((f) => f.lane === 'idle')
    const listed = [...liveFamilies, ...idleFamilies.slice(0, MAX_IDLE_FAMILIES)].map((f, rank) => ({ ...f, rank }))

    // Counts and ears
    const count = (lane: Lane) => families.filter((f) => f.lane === lane).length
    const failed = families.filter((f) => f.state === 'failed').length
    const done = families.filter((f) => f.lane === 'done').length
    const working = count('working')
    const counts = {
      requests: requests.length,
      failed,
      done,
      working,
      stalled: families.filter((f) => f.lane === 'working' && f.state === 'stalled').length,
      idle: idleFamilies.length,
      lanes: { all: requests.length + failed + working + done, needs: requests.length + failed, working, done },
    }
    const usage: Meter[] | null = this.config.meters && v0.usage.length > 0 ? v0.usage.map(toMeter) : null
    const top = Math.max(0, ...(usage ?? []).map((m) => m.usedPercent))
    const quiet = this.session.quietUntil !== null && Date.parse(this.session.quietUntil) > now
    const workingWithChildren = families.filter((f) => f.lane === 'working' && f.rollup !== null)
    const total = workingWithChildren.reduce((sum, f) => sum + (f.rollup?.total ?? 0), 0)
    const doneChildren = workingWithChildren.reduce((sum, f) => sum + (f.rollup?.done ?? 0), 0)
    const oldest = requests[0]
    const ears: Ears = {
      left:
        oldest !== undefined
          ? { kind: 'needs', glyph: oldest.kind, count: requests.length }
          : failed > 0
            ? { kind: 'failed', count: failed }
            : done > 0
              ? { kind: 'done', count: done }
              : { kind: 'none' },
      right: working > 0 ? { kind: 'work', count: working, progress: total > 0 ? doneChildren / total : null } : { kind: 'none' },
      fuel: top >= 95 ? 'coral' : top >= 85 ? 'amber' : null,
      quiet,
    }
    const snapshot: Snapshot = {
      type: 'snapshot',
      rev: this.rev_,
      now: iso(now),
      ears,
      requests,
      families: listed,
      counts,
      usage,
      hygiene: { live: this.v0.stats().rows, stale: 0, staleDays: 14 },
      state: {
        quietUntil: quiet ? this.session.quietUntil : null,
        presenting: this.session.presenting,
        pinned: this.session.pinned,
        lang: this.config.lang,
        settings: this.config.helper,
      },
    }
    return { snapshot, familyJson: new Map(listed.map((f) => [f.id, JSON.stringify(f)])) }
  }
}

function safe(run: () => void, log: { warn(message: string): void }): void {
  try {
    run()
  } catch (error) {
    log.warn(`listener failed: ${errorText(error)}`)
  }
}

/** One segment per child (≤ 24), sorted done → live → queued → needs → failed; scaled down beyond 24. */
export function ladder(r: { total: number; done: number; live: number; queued: number; needs: number; failed: number }): Seg[] {
  const parts: Array<[Seg, number]> = [
    ['done', r.done],
    ['live', r.live],
    ['queued', r.queued],
    ['needs', r.needs],
    ['failed', r.failed],
  ]
  const sum = parts.reduce((s, [, n]) => s + n, 0)
  if (sum === 0) return []
  const scale = sum > 24 ? 24 / sum : 1
  const out: Seg[] = []
  for (const [seg, n] of parts) {
    const k = n === 0 ? 0 : Math.max(1, Math.round(n * scale))
    for (let i = 0; i < k && out.length < 24; i += 1) out.push(seg)
  }
  return out
}

function toMeter(w: V0.UsageWindow): Meter {
  const label = w.label.toLowerCase()
  return {
    provider: w.provider.toLowerCase(),
    providerName: w.provider,
    window: w.label,
    windowKey: /week|7d/.test(label) ? 'week' : /5h|5-hour|5 h/.test(label) ? '5h' : null,
    usedPercent: Math.max(0, Math.min(100, w.usedPercent)),
    resetsAt: w.resetsAt === null ? null : new Date(w.resetsAt).toISOString(),
    observedAt: null,
  }
}

function toRequest(
  i: V0.NotchInteraction,
  thread: V0.NotchThread,
  ctx: { familyId: string; breadcrumb: Request['breadcrumb']; project: ProjectRef; provider: string | null },
): Request | null {
  const base = {
    id: i.id,
    threadId: i.threadId,
    familyId: ctx.familyId,
    createdAt: iso(i.createdAt),
    expiresAt: i.expiresAt === null ? null : iso(i.expiresAt),
    title: { tag: thread.tag, text: thread.title },
    breadcrumb: ctx.breadcrumb,
    project: ctx.project,
    provider: ctx.provider,
    providerName: thread.providerLabel || thread.providerId,
    model: thread.model,
  }
  const decisions = i.decisions.length > 0 ? i.decisions : (['allow_once', 'deny'] as const)
  const approval = (extra: Partial<Approval> & Pick<Approval, 'subject' | 'danger'>): Request => ({
    ...base,
    kind: 'approval',
    approval: { decisions: [...decisions], reason: i.reason, ...extra },
  })
  switch (i.kind) {
    case 'question':
      if (i.questions.length === 0) return null
      return { ...base, kind: 'question', question: { questions: i.questions } }
    case 'plan': {
      const markdown = (i.plan ?? '').slice(0, 32_768)
      const steps = markdown.split('\n').filter((line) => /^\s*(?:\d+[.)]|[-*+])\s+/.test(line)).length
      return { ...base, kind: 'plan', plan: { markdown, steps, path: null } }
    }
    case 'command': {
      const text = i.command ?? i.title
      return approval({ subject: 'command', command: { text, cwd: i.cwd, actions: [] }, danger: commandDanger(text) })
    }
    case 'file_change':
      return approval({
        subject: 'file_change',
        files: i.files.map((f) => ({
          path: f.path,
          kind: f.kind === 'add' || f.kind === 'delete' ? f.kind : 'update',
          plus: f.additions,
          minus: f.deletions,
        })),
        danger: null,
      })
    case 'permission':
      return approval({
        subject: 'permission_grant',
        grant: { read: i.grant?.read ?? [], write: i.grant?.write ?? [], network: i.grant?.network ?? false },
        danger: null,
      })
    case 'tool':
      return approval({
        subject: 'tool_use',
        tool: { service: null, tool: i.title, label: i.title, detail: i.reason },
        danger: toolDanger(i.title),
      })
    default:
      return { ...base, kind: 'form', form: { title: i.title } }
  }
}

/** Patch ops that turn `prev` into `next` (temporary; WP-1 diffs dirty families by structural hash). */
function diff(prev: Built, next: Built): PatchOp[] {
  const ops: PatchOp[] = []
  for (const family of next.snapshot.families) {
    if (prev.familyJson.get(family.id) !== next.familyJson.get(family.id)) ops.push({ op: 'family', family })
  }
  for (const id of prev.familyJson.keys()) if (!next.familyJson.has(id)) ops.push({ op: 'familyRemove', id })
  const order = next.snapshot.families.map((f) => f.id)
  if (JSON.stringify(order) !== JSON.stringify(prev.snapshot.families.map((f) => f.id))) ops.push({ op: 'order', ids: order })
  const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
  const p = prev.snapshot
  const n = next.snapshot
  if (!same(p.requests, n.requests)) ops.push({ op: 'requests', requests: n.requests })
  if (!same(p.ears, n.ears)) ops.push({ op: 'ears', ears: n.ears })
  if (!same(p.counts, n.counts)) ops.push({ op: 'counts', counts: n.counts })
  if (!same(p.usage, n.usage)) ops.push({ op: 'usage', usage: n.usage })
  if (!same(p.hygiene, n.hygiene)) ops.push({ op: 'hygiene', hygiene: n.hygiene })
  if (!same(p.state, n.state)) ops.push({ op: 'state', state: n.state })
  return ops
}

export const createModel = (deps: ModelDeps): V1Model => new V1Model(deps)
