// Test helpers for the plugin-server package (WP-2): a stub DomovoyModel (the WP-1 seam), a manual clock, and the
// shared fake SDK (test/support, WP-0) extended with the calls the actions, meters and doctor use.
import { snapshotBusy } from '../../src/contract/fixtures.ts'
import type { DomovoyModel, ModelConfig, ModelCounters, SessionInputs } from '../../src/contract/seams.ts'
import type { Meter, Patch, Presence, Request, Snapshot, Transient, Viewport } from '../../src/contract/v1.ts'
import type { Timers } from '../../src/shared/schedule.ts'
import { fakeSdk, type FakeSdkState } from '../support/fixtures.ts'

export interface StubModel extends DomovoyModel {
  emitPatch(patch: Patch): void
  emitTransient(transient: Transient): void
  setSnapshot(snapshot: Snapshot): void
  seen: {
    viewports: Viewport[]
    presences: Presence[]
    configs: ModelConfig[]
    sessions: SessionInputs[]
    touched: string[]
    usage: Array<Meter[] | null>
  }
  requests: Map<string, Request>
  disposed: boolean
}

export function stubModel(initial: Snapshot = snapshotBusy): StubModel {
  let snapshot = initial
  const patchListeners = new Set<(p: Patch) => void>()
  const transientListeners = new Set<(t: Transient) => void>()
  const seen: StubModel['seen'] = { viewports: [], presences: [], configs: [], sessions: [], touched: [], usage: [] }
  const requests = new Map<string, Request>(initial.requests.map((r) => [r.id, r]))
  const counters: ModelCounters = {
    ready: true,
    rev: initial.rev,
    families: initial.families.length,
    requests: initial.requests.length,
    threads: 3,
    sweeps: 1,
    lastSweepAt: Date.now(),
    lastSweepError: null,
    eventsPerSec: 0.5,
    detailReadsPerSec: 0,
    detailReadsQueued: 0,
    detailReadsDropped: 0,
    patchesPerSec: 0,
    realtimeLive: true,
  }
  const model: StubModel = {
    ready: Promise.resolve(),
    get rev() {
      return snapshot.rev
    },
    snapshot: () => snapshot,
    onPatch: (l) => {
      patchListeners.add(l)
      return () => patchListeners.delete(l)
    },
    onTransient: (l) => {
      transientListeners.add(l)
      return () => transientListeners.delete(l)
    },
    setViewport: (v) => seen.viewports.push(v),
    setPresence: (p) => seen.presences.push(p),
    configure: (c) => seen.configs.push(c),
    setSession: (s) => seen.sessions.push(s),
    setUsage: (u) => {
      seen.usage.push(u)
    },
    request: (id) => requests.get(id),
    touched: (id) => seen.touched.push(id),
    connectEvents: () => undefined,
    run: (signal) => new Promise<void>((resolve) => signal.addEventListener('abort', () => resolve(), { once: true })),
    counters: () => ({ ...counters, rev: snapshot.rev }),
    dispose: () => {
      model.disposed = true
    },
    emitPatch: (p) => {
      snapshot = { ...snapshot, rev: p.rev }
      for (const l of [...patchListeners]) l(p)
    },
    emitTransient: (t) => {
      for (const l of [...transientListeners]) l(t)
    },
    setSnapshot: (s) => {
      snapshot = s
    },
    seen,
    requests,
    disposed: false,
  }
  return model
}

/** A clock the test moves by hand. */
export function manualTimers(start = 1_800_000_000_000): Timers & { advance(ms: number): void; pending(): number } {
  let now = start
  let nextId = 1
  const queue = new Map<number, { at: number; fn: () => void }>()
  const timers = {
    now: () => now,
    setTimeout: (fn: () => void, ms: number) => {
      const id = nextId++
      queue.set(id, { at: now + Math.max(0, ms), fn })
      return id
    },
    clearTimeout: (handle: unknown) => {
      queue.delete(handle as number)
    },
    advance(ms: number) {
      const target = now + ms
      for (;;) {
        let first: [number, { at: number; fn: () => void }] | null = null
        for (const entry of queue) if (entry[1].at <= target && (first === null || entry[1].at < first[1].at)) first = entry
        if (first === null) break
        queue.delete(first[0])
        now = first[1].at
        first[1].fn()
      }
      now = target
    },
    pending: () => queue.size,
  }
  return timers
}

export type ExtendedFake = ReturnType<typeof extendedSdk>

/** The shared fake SDK plus markUnread / unarchive / cascade / descendants / plugin RPC and list. */
export function extendedSdk(initial: Parameters<typeof fakeSdk>[0] = {}) {
  const fake = fakeSdk(initial)
  const state = fake.state as FakeSdkState & {
    descendants: Map<string, string[]>
    cascade: Map<string, string[]>
    archived: Map<string, string[]>
    usage: unknown
    usageError: Error | null
    sendError: Error | null
    sendDelivery: 'sent' | 'queued'
    resolveError: Error | null
    openDelivered: number[]
    plugins: Array<{ id: string; enabled: boolean }>
  }
  state.descendants = new Map()
  state.cascade = new Map()
  state.archived = new Map()
  state.usage = { machines: [] }
  state.usageError = null
  state.sendError = null
  state.sendDelivery = 'sent'
  state.resolveError = null
  state.openDelivered = []
  state.plugins = [{ id: 'domovoy', enabled: true }]
  const record = (path: string, args: unknown) => state.calls.push({ path, args })
  const sdk = fake.sdk as unknown as {
    threads: Record<string, unknown> & { interactions: Record<string, unknown> }
    plugins: Record<string, unknown>
  }
  const threads = sdk.threads
  threads.markUnread = async (args: unknown) => {
    record('threads.markUnread', args)
    return {}
  }
  threads.unarchive = async (args: unknown) => {
    record('threads.unarchive', args)
    return { ok: true }
  }
  threads.experimental_listCascade = async (args: { threadIds: string[] }) => {
    record('threads.experimental_listCascade', args)
    return { threads: args.threadIds.map((threadId) => ({ threadId, cascadeThreadIds: state.cascade.get(threadId) ?? [] })) }
  }
  threads.experimental_listDescendants = async (args: { threadIds: string[] }) => {
    record('threads.experimental_listDescendants', args)
    return { threads: args.threadIds.map((threadId) => ({ threadId, descendantIds: state.descendants.get(threadId) ?? [] })) }
  }
  threads.archive = async (args: { threadId: string }) => {
    record('threads.archive', args)
    return { ok: true, archivedThreadIds: state.archived.get(args.threadId) ?? [args.threadId] }
  }
  threads.send = async (args: unknown) => {
    record('threads.send', args)
    if (state.sendError !== null) throw state.sendError
    return state.sendDelivery === 'queued'
      ? { ok: true, delivery: 'queued', queuedMessage: { id: 'q1' } }
      : { ok: true, delivery: 'sent', messageSequence: 1 }
  }
  threads.open = async (args: unknown) => {
    record('threads.open', args)
    return { delivered: state.openDelivered.length > 0 ? (state.openDelivered.shift() ?? 1) : 1 }
  }
  const resolve = threads.interactions.resolve as (args: unknown) => Promise<unknown>
  threads.interactions.resolve = async (args: unknown) => {
    if (state.resolveError !== null) {
      record('threads.interactions.resolve', args)
      throw state.resolveError
    }
    return resolve(args)
  }
  sdk.plugins.callRpc = async (args: unknown) => {
    record('plugins.callRpc', args)
    if (state.usageError !== null) throw state.usageError
    return state.usage
  }
  sdk.plugins.list = async () => ({ plugins: state.plugins })
  return { sdk: fake.sdk, state }
}

export const quietLog = { debug() {}, info() {}, warn() {}, error() {} }

export function memoryKv() {
  const data = new Map<string, unknown>()
  return {
    data,
    get: async <T>(key: string) => data.get(key) as T | undefined,
    set: async (key: string, value: unknown) => {
      data.set(key, value)
    },
  }
}
