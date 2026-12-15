// The whole plugin-side model (src/model/model.ts, the DomovoyModel seam) on a fake bb and a fake clock:
// sweep → contract-valid snapshot and a quiet startup baseline; live requests → one gated alert (1.2 s read cancel);
// family-aware completion (2.5 s settle incl. hidden workers, unknown → silent) → one toast + one cue; failures;
// stall and the hourglass; done decay; quiet / away → one digest; rev-numbered patches ≤ 4 Hz; the viewport-driven
// detail budget (≤ 8 reads/s, ≤ 2 in flight, zero reads outside the viewport); the fallback without bb.sdk.subscribe;
// never threads.timeline / experimental_headState.
import assert from 'node:assert/strict'
import { afterEach, describe, it } from 'node:test'
import type { ModelConfig, PluginEvents, SessionInputs } from '../../src/contract/seams.ts'
import { Patch as PatchSchema, Snapshot as SnapshotSchema, Transient as TransientSchema } from '../../src/contract/v1.ts'
import type { Meter, Patch, Transient, Viewport } from '../../src/contract/v1.ts'
import { createModel, type Model } from '../../src/model/model.ts'
import type { ListRow, PendingInteraction, ThreadChangedMessage } from '../../src/shared/sdk-types.ts'
import { NOW, callsTo, fakeSdk, interactions, itemEvent, makeRow, type RowOverrides } from '../support/fixtures.ts'
import { FakeTimers } from './_clock.ts'

const HELPER: ModelConfig['helper'] = {
  hotkey: 'ctrl+option+k',
  showWork: 'always',
  signals: 'all',
  sound: true,
  volume: 25,
  debugLog: false,
  meters: true,
}
const CONFIG: ModelConfig = { lang: 'ru', signals: 'all', children: 'blockers', doneDecayMin: 30, stallMinutes: 8, meters: true, helper: HELPER }
const SESSION: SessionInputs = { quietUntil: null, presenting: false, pinned: false }

type Handler = (payload: unknown) => void

interface World {
  model: Model
  timers: FakeTimers
  fake: ReturnType<typeof fakeSdk>
  patches: Patch[]
  transients: Transient[]
  emit(event: string, payload: unknown): void
  realtime(message: ThreadChangedMessage): void
  setRow(id: string, overrides: RowOverrides): ListRow
  forbidden: string[]
  stop(): Promise<void>
}

const cleanups: Array<() => Promise<void>> = []
afterEach(async () => {
  for (const cleanup of cleanups.splice(0)) await cleanup()
})

const thread = (row: ListRow) => ({ ...row, queuedMessageCount: 0 })

async function start(
  options: {
    rows?: ListRow[]
    interactions?: PendingInteraction[]
    subscribe?: 'ok' | 'missing' | 'throws'
    config?: Partial<ModelConfig>
    outputs?: Record<string, string>
  } = {},
): Promise<World> {
  const timers = new FakeTimers(NOW)
  const fake = fakeSdk({ rows: options.rows ?? [], interactions: options.interactions ?? [] })
  for (const [id, text] of Object.entries(options.outputs ?? {})) fake.state.outputs.set(id, text)
  const sdk = fake.sdk as unknown as Record<string, unknown>
  const threads = sdk.threads as Record<string, unknown>
  const forbidden: string[] = []
  threads.timeline = async () => forbidden.push('threads.timeline')
  threads.experimental_headState = async () => forbidden.push('threads.experimental_headState')
  const subscribers = new Map<string, Handler>()
  if ((options.subscribe ?? 'ok') === 'ok') {
    sdk.subscribe = (args: { event: string; callback: Handler }) => {
      subscribers.set(args.event, args.callback)
      return () => subscribers.delete(args.event)
    }
  } else if (options.subscribe === 'throws') {
    sdk.subscribe = () => {
      throw new Error('not available in a plugin service')
    }
  }
  const handlers = new Map<string, Handler>()
  const events = {
    on: (name: string, handler: Handler) => {
      handlers.set(name, handler)
      return () => handlers.delete(name)
    },
  } as unknown as PluginEvents
  const log = { debug() {}, info() {}, warn() {}, error() {} }
  const model = createModel({ sdk: fake.sdk, log, config: { ...CONFIG, ...options.config }, session: SESSION, timers })
  model.connectEvents(events)
  const patches: Patch[] = []
  const transients: Transient[] = []
  model.onPatch((patch) => patches.push(PatchSchema.parse(patch)))
  model.onTransient((transient) => transients.push(TransientSchema.parse(transient)))
  const controller = new AbortController()
  const running = model.run(controller.signal)
  for (let i = 0; i < 20 && model.counters().ready === false; i += 1) await timers.advance(0)
  assert.equal(model.counters().ready, true, 'initial sweep done')
  const stop = async () => {
    controller.abort()
    await running
    model.dispose()
  }
  cleanups.push(stop)
  return {
    model,
    timers,
    fake,
    patches,
    transients,
    forbidden,
    emit: (event, payload) => handlers.get(event)?.(payload),
    realtime: (message) => subscribers.get('thread:changed')?.(message),
    setRow: (id, overrides) => {
      const before = fake.state.rows.get(id)
      // makeRow derives runtime / status from displayStatus: never carry the old ones over a new displayStatus
      const { runtime: _runtime, status: _status, ...kept } = before ?? ({} as Partial<ListRow>)
      const row = makeRow(id, { ...kept, ...overrides } as RowOverrides)
      if (overrides.displayStatus === undefined && before !== undefined) {
        row.runtime = before.runtime
        row.status = before.status
      }
      fake.state.rows.set(id, row)
      return row
    },
    stop,
  }
}

const active = (id: string, o: RowOverrides = {}) => makeRow(id, { displayStatus: 'active', statusChangedAt: NOW - 60_000, ...o })
const snapshotOf = (w: World) => SnapshotSchema.parse(w.model.snapshot())
const kinds = (w: World) => w.transients.map((t) => t.kind)

/** A live request: bb's row says so, interactions.list returns it, then `interaction.pending` fires. */
function ask(w: World, pi: PendingInteraction): void {
  const row = w.setRow(pi.threadId, { hasPendingInteraction: true })
  w.fake.state.interactions.set(pi.threadId, [...(w.fake.state.interactions.get(pi.threadId) ?? []), pi])
  w.emit('interaction.pending', { thread: thread(row), interaction: pi })
}

describe('startup', () => {
  it('a sweep builds a contract-valid snapshot; what it finds is a quiet baseline (no transient)', async () => {
    const w = await start({
      rows: [active('run', { title: 'feat: Notch bridge' }), makeRow('ask', { hasPendingInteraction: true })],
      interactions: [interactions.question('int_q', 'ask')],
    })
    const snap = snapshotOf(w)
    assert.equal(snap.requests.length, 1)
    assert.deepEqual(snap.ears.left, { kind: 'needs', glyph: 'question', count: 1 })
    assert.deepEqual(snap.ears.right, { kind: 'work', count: 1, progress: null })
    assert.deepEqual(snap.families.map((f) => [f.id, f.lane]), [['ask', 'needs'], ['run', 'working']])
    assert.equal(snap.state.lang, 'ru')
    await w.timers.advance(10_000)
    assert.equal(w.transients.length, 0, 'startup requests never alert')
    assert.equal(w.model.counters().realtimeLive, true)
    assert.equal(w.model.request('int_q')?.kind, 'question')
  })
})

describe('requests → alert (SPEC §4.17, §10.4)', () => {
  it('a live question: the ears count it at once; one alert with nod and knock after the gate', async () => {
    const w = await start({ rows: [makeRow('t1', { title: 'ops: Перенести задачи' })] })
    ask(w, interactions.question('int_new', 't1'))
    await w.timers.advance(300)
    const ears = w.patches.flatMap((p) => p.ops).find((op) => op.op === 'ears')
    assert.deepEqual(ears?.op === 'ears' && ears.ears.left, { kind: 'needs', glyph: 'question', count: 1 })
    assert.equal(w.transients.length, 0, 'held by the gate')
    await w.timers.advance(2_000)
    assert.equal(w.transients.length, 1)
    const alert = w.transients[0]
    assert.ok(alert?.kind === 'alert')
    if (alert?.kind === 'alert') assert.deepEqual([alert.requestIds, alert.nod, alert.signal, alert.cue], [['int_new'], true, true, 'knock'])
  })

  it('reading the thread in bb within 1.2 s cancels nod, alert and cue; the ears still count it (P0-15)', async () => {
    const w = await start({ rows: [makeRow('t1')] })
    ask(w, interactions.question('int_new', 't1'))
    await w.timers.advance(800)
    w.emit('experimental_thread.read', { thread: thread(w.setRow('t1', { lastReadAt: NOW + 800 })) })
    await w.timers.advance(10_000)
    assert.equal(w.transients.length, 0)
    assert.equal(snapshotOf(w).requests.length, 1)
  })

  it('a grandchild question is hoisted with its breadcrumb and alerts (it blocks work); the family stays one row', async () => {
    const w = await start({
      rows: [
        makeRow('root', { title: 'research: Judge eval harness' }),
        active('batch', { parentThreadId: 'root', title: 'Прогон судей' }),
        makeRow('r1', { parentThreadId: 'batch', title: 'Судья r1' }),
      ],
    })
    ask(w, interactions.question('int_r1', 'r1'))
    await w.timers.advance(2_500)
    const snap = snapshotOf(w)
    assert.deepEqual(snap.families.map((f) => f.id), ['root'])
    assert.deepEqual(snap.requests[0]?.breadcrumb.map((c) => c.threadId), ['root', 'batch'])
    assert.equal(snap.families[0]?.lane, 'working')
    assert.deepEqual(snap.families[0]?.requestIds, ['int_r1'])
    assert.deepEqual(kinds(w), ['alert'])
  })

  it('a request answered in bb leaves the ears after the interactions re-read', async () => {
    const w = await start({ rows: [makeRow('t1', { hasPendingInteraction: true })], interactions: [interactions.command('int_c', 't1')] })
    assert.equal(snapshotOf(w).requests.length, 1)
    w.fake.state.interactions.set('t1', [])
    w.setRow('t1', { hasPendingInteraction: false })
    w.realtime({ id: 't1', changes: ['interactions-changed'], metadata: { hasPendingInteraction: false } })
    await w.timers.advance(1_000)
    assert.equal(snapshotOf(w).requests.length, 0)
    assert.deepEqual(snapshotOf(w).ears.left, { kind: 'none' })
  })
})

describe('completion (SPEC §10.4, §6.6)', () => {
  function fanOut(n: number, extra: ListRow[] = []): ListRow[] {
    const rows = [makeRow('fan', { title: 'research: Fan-out', lastReadAt: null, latestAttentionAt: NOW - 500 })]
    for (let i = 0; i < n; i += 1) rows.push(i === n - 1 ? active(`fan.c${i}`, { parentThreadId: 'fan' }) : makeRow(`fan.c${i}`, { parentThreadId: 'fan' }))
    return [...rows, ...extra]
  }

  it('a 6-child fan-out is one row; after the settle and batch window one toast with the Итог and one cue; children never chime', async () => {
    const w = await start({ rows: fanOut(6), outputs: { fan: 'Готово: прогнал 6 судей.\n\nhttps://github.com/o/r/pull/412' } })
    const before = snapshotOf(w)
    assert.equal(before.families.length, 1)
    assert.equal(before.families[0]?.ladder?.length, 6)
    const last = w.setRow('fan.c5', { displayStatus: 'idle', statusChangedAt: NOW + 10 })
    w.emit('thread.idle', { thread: thread(last), lastAssistantText: 'child done' })
    await w.timers.advance(2_400)
    assert.equal(w.transients.length, 0, 'settle window')
    await w.timers.advance(4_000)
    assert.equal(w.transients.length, 0, 'the batch stays open for other completions')
    await w.timers.advance(20_000)
    assert.deepEqual(kinds(w), ['toast'])
    const toast = w.transients[0]
    assert.ok(toast?.kind === 'toast')
    if (toast?.kind === 'toast') {
      assert.deepEqual(toast.items.map((i) => i.familyId), ['fan'])
      assert.equal(toast.items[0]?.result.line, 'Готово: прогнал 6 судей.')
      assert.deepEqual(toast.items[0]?.result.facts.children, { done: 6, total: 6, failed: 0 })
      assert.deepEqual(toast.items[0]?.result.facts.link, { label: 'PR #412', url: 'https://github.com/o/r/pull/412' })
      assert.equal(toast.cue, 'done')
    }
    assert.deepEqual(callsTo(w.fake.state, 'threads.experimental_listDescendants').at(-1), { threadIds: ['fan'], includeHidden: true, signal: (callsTo(w.fake.state, 'threads.experimental_listDescendants').at(-1) as { signal: unknown }).signal })
    await w.timers.advance(60_000)
    assert.equal(w.transients.length, 1, 'one completion per settle')
  })

  it('a hidden workflow worker still running keeps the family unsettled: no toast (fail-silent)', async () => {
    const hidden = active('fan.worker', { parentThreadId: 'fan', visibility: 'hidden' })
    const w = await start({ rows: fanOut(2, [hidden]) })
    const last = w.setRow('fan.c1', { displayStatus: 'idle', statusChangedAt: NOW + 10 })
    w.emit('thread.idle', { thread: thread(last), lastAssistantText: null })
    await w.timers.advance(30_000)
    assert.equal(w.transients.length, 0)
    assert.equal(w.model.diagnostics().settle.busy, 1)
  })

  it('the settle read failing (unknown) stays silent', async () => {
    const w = await start({ rows: fanOut(2) })
    ;(w.fake.sdk.threads as unknown as Record<string, unknown>).experimental_listDescendants = async () => {
      throw new Error('boom')
    }
    const last = w.setRow('fan.c1', { displayStatus: 'idle', statusChangedAt: NOW + 10 })
    w.emit('thread.idle', { thread: thread(last), lastAssistantText: null })
    await w.timers.advance(30_000)
    assert.equal(w.transients.length, 0)
    assert.equal(w.model.diagnostics().settle.unknown, 1)
  })

  it('a member going active within 2.5 s cancels the announcement', async () => {
    const w = await start({ rows: fanOut(2) })
    const last = w.setRow('fan.c1', { displayStatus: 'idle', statusChangedAt: NOW + 10 })
    w.emit('thread.idle', { thread: thread(last), lastAssistantText: null })
    await w.timers.advance(1_000)
    const again = w.setRow('fan.c0', { displayStatus: 'active', statusChangedAt: NOW + 1_100 })
    w.emit('thread.active', { thread: thread(again) })
    await w.timers.advance(30_000)
    assert.equal(w.transients.length, 0)
  })

  it('a realtime status delta to idle is the same fact as thread.idle: both arriving still give one toast', async () => {
    const w = await start({ rows: [active('solo', { lastReadAt: null })], outputs: { solo: 'Итог: всё сделано.' } })
    const t = NOW + 50
    const idle = w.setRow('solo', { displayStatus: 'idle', statusChangedAt: t, latestAttentionAt: t, lastReadAt: null })
    w.realtime({
      id: 'solo',
      changes: ['status-changed'],
      metadata: { statusChange: { status: 'idle', runtime: idle.runtime, activity: idle.activity, latestAttentionAt: t, statusChangedAt: t, updatedAt: t } },
    })
    w.emit('thread.idle', { thread: thread(idle), lastAssistantText: 'Итог: всё сделано.' })
    assert.equal(w.model.counters().threadChanges?.statusChange, 1)
    await w.timers.advance(30_000)
    assert.deepEqual(kinds(w), ['toast'])
  })

  it('3 completions within 20 s → one toast and one cue; bb frontmost mutes completions', async () => {
    const rows = ['a', 'b', 'c'].map((id) => active(id, { lastReadAt: null }))
    const w = await start({ rows: [...rows, active('busy')] })
    for (const [i, id] of ['a', 'b', 'c'].entries()) {
      const t = NOW + i * 5_000
      w.emit('thread.idle', { thread: thread(w.setRow(id, { displayStatus: 'idle', statusChangedAt: t, latestAttentionAt: t })), lastAssistantText: `Итог: ${id}.` })
      await w.timers.advance(5_000)
    }
    await w.timers.advance(20_000)
    assert.deepEqual(kinds(w), ['toast'])
    const toast = w.transients[0]
    assert.ok(toast?.kind === 'toast' && toast.items.length === 3 && toast.cue === 'done')

    const front = await start({ rows: [active('x', { lastReadAt: null })] })
    front.model.setPresence({ type: 'presence', away: false, bbFrontmost: true, fullscreen: null, reduceMotion: false })
    front.emit('thread.idle', { thread: thread(front.setRow('x', { displayStatus: 'idle', statusChangedAt: NOW + 1 })), lastAssistantText: 'Итог.' })
    await front.timers.advance(30_000)
    assert.equal(front.transients.length, 0)
    assert.equal(snapshotOf(front).ears.left.kind, 'done', 'the ear still shows it')
  })
})

describe('failures (SPEC §10.4 «Failure», §6.6)', () => {
  it('a root failure: re-checked after 1.5 s, then one failure transient with the «Сбой» cue and the reason', async () => {
    const w = await start({ rows: [active('root')] })
    w.fake.state.failedTurns.set('root', { retryQueued: false })
    const failed = w.setRow('root', { displayStatus: 'error', status: 'error', lastReadAt: null, statusChangedAt: NOW + 5 })
    w.emit('thread.failed', { thread: thread(failed), error: 'Ход прервался: таймаут провайдера' })
    await w.timers.advance(1_400)
    assert.equal(w.transients.length, 0)
    await w.timers.advance(1_500)
    assert.deepEqual(kinds(w), ['failure'])
    const t = w.transients[0]
    assert.ok(t?.kind === 'failure' && t.familyId === 'root' && t.cue === 'fail')
    const family = snapshotOf(w).families[0]
    assert.equal(family?.state, 'failed')
    assert.equal(family?.error?.text, 'Ход прервался: таймаут провайдера')
    assert.deepEqual(snapshotOf(w).ears.left, { kind: 'failed', count: 1 })
  })

  it('a rate-limited root failure gets no cue and carries the limit (card variant)', async () => {
    const w = await start({ rows: [active('root')] })
    const failed = w.setRow('root', { displayStatus: 'error', status: 'error', lastReadAt: null, statusChangedAt: NOW + 5 })
    w.emit('turn.failed', {
      threadId: 'root',
      errorInfo: { category: 'rate-limit' },
      rateLimits: { status: 'blocked', providerId: 'codex', windows: [{ resetsAtMs: NOW + 3_600_000, status: 'blocked' }] },
    })
    w.emit('thread.failed', { thread: thread(failed), error: 'usage limit reached' })
    await w.timers.advance(5_000)
    const t = w.transients[0]
    assert.ok(t?.kind === 'failure' && t.cue === null)
    assert.deepEqual(snapshotOf(w).families[0]?.error?.rateLimit, { provider: 'Codex', resetsAt: new Date(NOW + 3_600_000).toISOString() })
  })

  it('a single child failure is silent (coral segment only)', async () => {
    const w = await start({ rows: [active('root'), active('c1', { parentThreadId: 'root' }), active('c2', { parentThreadId: 'root' })] })
    const failed = w.setRow('c1', { displayStatus: 'error', status: 'error', lastReadAt: null, statusChangedAt: NOW + 5 })
    w.emit('thread.failed', { thread: thread(failed), error: 'пустой ответ' })
    await w.timers.advance(10_000)
    assert.equal(w.transients.length, 0)
    const family = snapshotOf(w).families[0]
    assert.equal(family?.state, 'running')
    assert.deepEqual(family?.ladder, ['live', 'failed'])
    assert.equal(family?.members.find((m) => m.id === 'c1')?.error?.text, 'пустой ответ')
  })

  it('a failed child stays coral in the ladder after it was read in bb', async () => {
    const w = await start({
      rows: [active('root'), makeRow('c1', { parentThreadId: 'root', displayStatus: 'error', status: 'error' }), active('c2', { parentThreadId: 'root' })],
    })
    const family = snapshotOf(w).families[0]
    assert.deepEqual(family?.rollup, { total: 2, done: 0, live: 1, needs: 0, failed: 1, queued: 0 })
  })
})

describe('stall, decay, quiet, away (SPEC §6.5, §4.2, §4.12, §4.9)', () => {
  it('an active thread silent for stallMinutes reads «Молчит N мин»; every working family silent → hourglass', async () => {
    const w = await start({ rows: [active('s1')] })
    w.realtime({ id: 's1', changes: [], metadata: { eventTypes: ['item/completed'] } })
    await w.timers.advance(7 * 60_000)
    assert.equal(snapshotOf(w).families[0]?.state, 'running')
    await w.timers.advance(90_000)
    const snap = snapshotOf(w)
    assert.equal(snap.families[0]?.state, 'stalled')
    assert.equal(snap.families[0]?.now?.verb, 'silent')
    assert.equal(snap.families[0]?.now?.minutes, 8)
    assert.deepEqual(snap.ears.right, { kind: 'stalled', count: 1 })
    assert.ok(w.patches.some((p) => p.ops.some((op) => op.op === 'ears' && op.ears.right.kind === 'stalled')), 'the 30 s tick re-derived')
    // an item event wakes it
    w.realtime({ id: 's1', changes: [], metadata: { eventTypes: ['item/started'] } })
    await w.timers.advance(500)
    assert.equal(snapshotOf(w).families[0]?.state, 'running')
  })

  it('the left-ear ✓ decays after doneDecayMin without any event; the family stays in «Готово»', async () => {
    const w = await start({ rows: [makeRow('d', { lastReadAt: null, statusChangedAt: NOW - 29 * 60_000 })] })
    assert.deepEqual(snapshotOf(w).ears.left, { kind: 'done', count: 1 })
    await w.timers.advance(61_000)
    assert.ok(w.patches.some((p) => p.ops.some((op) => op.op === 'ears' && op.ears.left.kind === 'none')))
    assert.equal(snapshotOf(w).counts.done, 1)
  })

  it('quiet: the ears keep updating with the moon; no alert; ending it sends one digest', async () => {
    const w = await start({ rows: [makeRow('t1'), makeRow('t2')] })
    w.model.setSession({ quietUntil: new Date(NOW + 3_600_000).toISOString(), presenting: false, pinned: false })
    await w.timers.advance(300)
    assert.equal(snapshotOf(w).ears.quiet, true)
    assert.ok(snapshotOf(w).state.quietUntil !== null)
    ask(w, interactions.question('q1', 't1'))
    ask(w, interactions.plan('p1', 't2'))
    await w.timers.advance(10 * 60_000)
    assert.equal(w.transients.length, 0)
    assert.equal(snapshotOf(w).ears.left.kind, 'needs')
    w.model.setSession(SESSION)
    assert.deepEqual(kinds(w), ['digest'])
    const digest = w.transients[0]
    assert.ok(digest?.kind === 'digest')
    if (digest?.kind === 'digest') {
      assert.deepEqual(digest.counts, { needs: 2, done: 0, failed: 0 })
      assert.equal(digest.cue, 'knock')
    }
  })

  it('quiet expires on its own: the moon goes and the digest comes', async () => {
    const w = await start({ rows: [makeRow('t1')] })
    w.model.setSession({ quietUntil: new Date(NOW + 2 * 60_000).toISOString(), presenting: false, pinned: false })
    ask(w, interactions.question('q1', 't1'))
    await w.timers.advance(3 * 60_000)
    assert.equal(snapshotOf(w).ears.quiet, false)
    assert.deepEqual(kinds(w), ['digest'])
  })

  it('lock ≥ 60 s with 2 requests and 3 completions → one digest and ≤ 1 cue on unlock; no replays (P0-16)', async () => {
    const roots = ['a', 'b', 'c'].map((id) => active(id, { lastReadAt: null }))
    const w = await start({ rows: [...roots, makeRow('t1'), makeRow('t2')] })
    const presence = (away: boolean) => ({ type: 'presence' as const, away, bbFrontmost: false, fullscreen: null, reduceMotion: false })
    w.model.setPresence(presence(true))
    ask(w, interactions.question('q1', 't1'))
    ask(w, interactions.command('c1', 't2'))
    for (const id of ['a', 'b', 'c']) {
      w.emit('thread.idle', { thread: thread(w.setRow(id, { displayStatus: 'idle', statusChangedAt: NOW + 100 })), lastAssistantText: 'Итог.' })
    }
    await w.timers.advance(5 * 60_000)
    assert.equal(w.transients.length, 0)
    w.model.setPresence(presence(false))
    assert.deepEqual(kinds(w), ['digest'])
    const digest = w.transients[0]
    assert.ok(digest?.kind === 'digest' && digest.counts.needs === 2 && digest.counts.done === 3 && digest.cue === 'knock')
    await w.timers.advance(60_000)
    assert.equal(w.transients.length, 1)
  })

  it('stallMinutes from the settings (3…30) re-derives at once', async () => {
    const w = await start({ rows: [active('s1')], config: { stallMinutes: 30 } })
    w.realtime({ id: 's1', changes: [], metadata: { eventTypes: ['item/completed'] } })
    await w.timers.advance(4 * 60_000)
    assert.equal(snapshotOf(w).families[0]?.state, 'running')
    w.model.configure({ ...CONFIG, stallMinutes: 3 })
    await w.timers.advance(300)
    assert.equal(snapshotOf(w).families[0]?.state, 'stalled')
    assert.equal(snapshotOf(w).families[0]?.now?.minutes, 4)
  })
})

describe('event paths beyond the lifecycle (robustness)', () => {
  it('a read seen only through a realtime row re-read (lastReadAt moved) also cancels the alert', async () => {
    const w = await start({ rows: [makeRow('t1')] })
    ask(w, interactions.question('int_new', 't1'))
    await w.timers.advance(700)
    w.setRow('t1', { hasPendingInteraction: true, lastReadAt: w.timers.now() })
    w.realtime({ id: 't1', changes: ['read-state-changed'] })
    await w.timers.advance(10_000)
    assert.equal(w.transients.length, 0)
    assert.equal(snapshotOf(w).requests.length, 1, 'the request stays in the ears')
  })

  it('a realtime status delta to error raises the same failure check as thread.failed', async () => {
    const w = await start({ rows: [active('root')] })
    w.fake.state.failedTurns.set('root', { retryQueued: false })
    const t = NOW + 20
    const failed = w.setRow('root', { displayStatus: 'error', status: 'error', lastReadAt: null, statusChangedAt: t, latestAttentionAt: t })
    w.realtime({
      id: 'root',
      changes: ['status-changed'],
      metadata: { statusChange: { status: 'error', runtime: failed.runtime, activity: failed.activity, latestAttentionAt: t, statusChangedAt: t, updatedAt: t } },
    })
    await w.timers.advance(5_000)
    assert.deepEqual(kinds(w), ['failure'])
  })

  it('the 5-min safety-net sweep alerts a request the events missed; a reconnect sweep is a quiet baseline', async () => {
    const w = await start({ rows: [makeRow('t1'), makeRow('t2')] })
    // missed by events: bb has it, nobody told the model
    w.setRow('t1', { hasPendingInteraction: true })
    w.fake.state.interactions.set('t1', [interactions.question('missed', 't1')])
    await w.model.sweep('interval')
    await w.timers.advance(3_000)
    assert.deepEqual(w.transients.map((t) => t.kind === 'alert' && t.requestIds), [['missed']])
    w.setRow('t2', { hasPendingInteraction: true })
    w.fake.state.interactions.set('t2', [interactions.command('during-outage', 't2')])
    await w.model.sweep('resync')
    await w.timers.advance(3_000)
    assert.equal(w.transients.length, 1, 'reconnect: no replay')
    assert.equal(snapshotOf(w).requests.length, 2)
  })
})

describe('patches (SPEC §10.4 «Patches», §10.6 revisions)', () => {
  for (const gap of [10, 300]) it(`a new run ranks first even with only ${gap} ms between runs`, async () => {
    const w = await start({ rows: [active('older'), active('newer', { statusChangedAt: NOW - 5_000 })] })
    const order = () => snapshotOf(w).families.map((f) => f.id)
    assert.deepEqual(order(), ['newer', 'older'])
    for (const id of ['older', 'newer', 'older']) {
      w.realtime({ id, changes: [], metadata: { eventTypes: ['item/completed'] } })
      await w.timers.advance(300)
      assert.deepEqual(order(), ['newer', 'older'])
    }
    for (const displayStatus of ['idle', 'active'] as const) {
      const t = w.timers.now()
      const row = w.setRow('older', { displayStatus, statusChangedAt: t, updatedAt: t })
      w.realtime({ id: row.id, changes: ['status-changed'], metadata: { statusChange: row } })
      await w.timers.advance(displayStatus === 'idle' ? gap : 300)
    }
    assert.deepEqual(order(), ['older', 'newer'])
    assert.equal(snapshotOf(w).families[0]?.since, new Date(w.timers.now() - 300).toISOString())
  })

  it('starts the running clock when a queued thread begins work', async () => {
    const w = await start({ rows: [
      makeRow('waiting', { displayStatus: 'pending', statusChangedAt: NOW - 90_000 }),
      active('other'),
    ] })
    const t = w.timers.now()
    const row = w.setRow('waiting', { displayStatus: 'active', statusChangedAt: t, updatedAt: t })
    w.realtime({ id: row.id, changes: ['status-changed'], metadata: { statusChange: row } })
    await w.timers.advance(300)
    assert.equal(snapshotOf(w).families[0]?.id, 'waiting')
    assert.equal(snapshotOf(w).families[0]?.since, new Date(t).toISOString())
  })

  it('keeps the family clock during background work but gives the root chat its own update', async () => {
    const w = await start({ rows: [active('parent'), active('other', { statusChangedAt: NOW - 10_000 })] })
    const t = w.timers.now()
    const row = w.setRow('parent', { displayStatus: 'idle', activity: { activeBackgroundAgentCount: 1 },
      statusChangedAt: t, updatedAt: t })
    w.realtime({ id: row.id, changes: ['status-changed'], metadata: { statusChange: row } })
    await w.timers.advance(300)
    const families = snapshotOf(w).families
    assert.deepEqual(families.map(f => f.id), ['other', 'parent'])
    assert.equal(families[1]?.since, new Date(NOW - 60_000).toISOString())
    assert.equal(families[1]?.rootSince, new Date(t).toISOString())
  })

  it('refreshes a new root turn while a child keeps the family in place', async () => {
    const w = await start({ rows: [
      active('parent'), active('child', { parentThreadId: 'parent', statusChangedAt: NOW - 20_000 }),
      active('other', { statusChangedAt: NOW - 10_000 }),
    ] })
    for (const displayStatus of ['idle', 'active'] as const) {
      const t = w.timers.now()
      const row = w.setRow('parent', { displayStatus, statusChangedAt: t, updatedAt: t })
      w.realtime({ id: row.id, changes: ['status-changed'], metadata: { statusChange: row } })
      await w.timers.advance(displayStatus === 'idle' ? 10 : 300)
    }
    const families = snapshotOf(w).families
    assert.deepEqual(families.map(f => f.id), ['other', 'parent'])
    assert.equal(families[1]?.since, new Date(NOW - 60_000).toISOString())
    assert.equal(families[1]?.rootSince, new Date(w.timers.now() - 300).toISOString())
  })

  it('keeps a family in place while a child finishes and restarts beside a running parent', async () => {
    const w = await start({ rows: [
      active('parent'), active('child', { parentThreadId: 'parent', statusChangedAt: NOW - 20_000 }),
      active('other', { statusChangedAt: NOW - 10_000 }),
    ] })
    for (const displayStatus of ['idle', 'active'] as const) {
      const t = w.timers.now()
      const row = w.setRow('child', { displayStatus, statusChangedAt: t, updatedAt: t })
      w.realtime({ id: row.id, changes: ['status-changed'], metadata: { statusChange: row } })
      await w.timers.advance(300)
      const families = snapshotOf(w).families
      assert.deepEqual(families.map(f => f.id), ['other', 'parent'])
      assert.equal(families[1]?.since, new Date(NOW - 60_000).toISOString())
    }
  })

  it('rev-numbered, consecutive, ≤ 4 Hz under an event storm; snapshot().rev === rev', async () => {
    const rows: ListRow[] = [makeRow('root')]
    for (let i = 0; i < 24; i += 1) rows.push(active(`c${i}`, { parentThreadId: 'root' }))
    const w = await start({ rows })
    assert.equal(snapshotOf(w).families.length, 1, '24 children are one row')
    const startRev = w.model.rev
    const t0 = w.timers.now()
    for (let k = 0; k < 100; k += 1) {
      const id = `c${k % 24}`
      const display = k % 2 === 0 ? 'idle' : 'active'
      const t = t0 + k * 10
      const row = w.setRow(id, { displayStatus: display, statusChangedAt: t })
      w.realtime({
        id,
        changes: ['status-changed'],
        metadata: { statusChange: { status: row.status, runtime: row.runtime, activity: row.activity, latestAttentionAt: row.latestAttentionAt, statusChangedAt: t, updatedAt: t } },
      })
      await w.timers.advance(10)
    }
    await w.timers.advance(1_000)
    const window = w.patches.filter((p) => p.rev > startRev)
    assert.ok(window.length >= 2, 'the storm produced patches')
    assert.ok(window.length <= 6, `≤ 4 Hz over ~2 s (got ${window.length})`)
    window.forEach((p, i) => assert.equal(p.rev, startRev + 1 + i))
    assert.equal(w.model.snapshot().rev, w.model.rev)
    assert.ok(w.model.counters().patchesPerSec <= 4)
  })

  it('configure (settings) and setUsage re-derive: language → state op; meters → usage + fuel line', async () => {
    const w = await start({ rows: [active('a')] })
    w.model.configure({ ...CONFIG, lang: 'en' })
    await w.timers.advance(300)
    assert.ok(w.patches.some((p) => p.ops.some((op) => op.op === 'state' && op.state.lang === 'en')))
    const meter: Meter = { provider: 'codex', providerName: 'Codex', window: 'Weekly limit', windowKey: 'week', usedPercent: 91, resetsAt: null, observedAt: null }
    w.model.setUsage([meter])
    await w.timers.advance(300)
    assert.deepEqual(snapshotOf(w).usage, [meter])
    assert.equal(snapshotOf(w).ears.fuel, 'amber')
    w.model.configure({ ...CONFIG, meters: false })
    await w.timers.advance(300)
    assert.equal(snapshotOf(w).usage, null)
    assert.equal(snapshotOf(w).ears.fuel, null)
  })
})

describe('viewport-driven detail reads (SPEC §10.5)', () => {
  it('reads only viewport threads (+ the top 3 running), ≤ 8 reads/s, ≤ 2 in flight; never timeline / headState', async () => {
    const rows: ListRow[] = []
    for (let i = 0; i < 40; i += 1) rows.push(active(`r${String(i).padStart(2, '0')}`, { statusChangedAt: NOW - 60_000 - i * 1_000 }))
    const w = await start({ rows })
    // slow events.list: 300 ms per read on the fake clock, recording concurrency and start times
    let inFlight = 0
    let maxInFlight = 0
    const starts: number[] = []
    const readThreads = new Set<string>()
    const threads = w.fake.sdk.threads as unknown as Record<string, unknown>
    threads.events = {
      list: (args: { threadId: string }) => {
        readThreads.add(args.threadId)
        starts.push(w.timers.now())
        inFlight += 1
        maxInFlight = Math.max(maxInFlight, inFlight)
        return new Promise((resolve) => {
          w.timers.setTimeout(() => {
            inFlight -= 1
            resolve([itemEvent('item/started', { type: 'commandExecution', id: 'i1', command: 'npm test' }, w.timers.now() - 100)])
          }, 300)
        })
      },
    }
    readThreads.clear()
    const viewport: Viewport = {
      type: 'viewport',
      surface: 'panel',
      familyIds: ['r10', 'r11', 'r12', 'r13', 'r14', 'r15', 'r16', 'r17', 'r18', 'r19'],
      expanded: null,
      cardRequestId: null,
      resultFamilyId: null,
    }
    w.model.setViewport(viewport)
    // every thread reports item events
    for (let round = 0; round < 3; round += 1) {
      for (const row of rows) w.realtime({ id: row.id, changes: [], metadata: { eventTypes: ['item/started'] } })
      await w.timers.advance(1_000)
    }
    await w.timers.advance(10_000)
    // The warm set (top 3 running) stays in start order. r20…r39 are never on screen nor near the top.
    assert.ok(readThreads.size > 0)
    assert.ok(readThreads.size <= 16, `≤ 16 threads read (got ${readThreads.size})`)
    for (const id of viewport.familyIds) assert.ok(readThreads.has(id), `${id} is on screen and read`)
    for (let i = 20; i < 40; i += 1) assert.ok(!readThreads.has(`r${i}`), `r${i} is outside the viewport: zero reads`)
    assert.ok(maxInFlight <= 2, `≤ 2 in flight (got ${maxInFlight})`)
    for (const t of starts) assert.ok(starts.filter((s) => s > t - 1_000 && s <= t).length <= 8, '≤ 8 reads in any second')
    const family = snapshotOf(w).families.find((f) => f.id === 'r10')
    assert.deepEqual(family?.now, { verb: 'test' })
    assert.equal(snapshotOf(w).families.find((f) => f.id === 'r39')?.now, null, 'no read, no line')
    assert.deepEqual(w.forbidden, [])
    const counters = w.model.counters()
    assert.ok(counters.detailReadsPerSec <= 8)
    assert.equal(counters.detailReadsDropped, 0)
  })

  it('a file-change approval reads its diff counts when it is shown', async () => {
    const w = await start({ rows: [makeRow('t1')] })
    w.fake.state.events.set('t1', [
      itemEvent('item/started', { type: 'fileChange', id: 'item_file', changes: [{ path: '/repo/src/a.ts', kind: 'update', diff: '+a\n+b\n-c\n' }] }, NOW - 10),
    ])
    ask(w, interactions.fileChange('int_f', 't1'))
    await w.timers.advance(3_000)
    const request = snapshotOf(w).requests[0]
    assert.ok(request?.kind === 'approval')
    if (request?.kind === 'approval') assert.deepEqual(request.approval.files, [{ path: '/repo/src/a.ts', kind: 'update', plus: 2, minus: 1 }])
  })
})

describe('fallback without bb.sdk.subscribe (SPEC §10.3, S0.1)', () => {
  for (const mode of ['missing', 'throws'] as const) {
    it(`subscribe ${mode}: lifecycle events and sweeps still drive the model; counters say so`, async () => {
      const w = await start({ rows: [makeRow('t1')], subscribe: mode })
      assert.equal(w.model.counters().realtimeLive, false)
      ask(w, interactions.question('q1', 't1'))
      await w.timers.advance(2_500)
      assert.deepEqual(kinds(w), ['alert'])
      assert.equal(snapshotOf(w).requests.length, 1)
    })
  }
})

describe('counters (P0-24)', () => {
  it('reports threads, families, requests, sweeps and rates', async () => {
    const w = await start({ rows: [active('a'), makeRow('b')] })
    w.realtime({ id: 'a', changes: [], metadata: { eventTypes: ['item/started'] } })
    const c = w.model.counters()
    assert.equal(c.ready, true)
    assert.equal(c.threads, 2)
    assert.equal(c.families, 2)
    assert.equal(c.sweeps, 1)
    assert.deepEqual(c.threadChanges, { total: 1, statusChange: 0, eventTypes: 1 })
    assert.ok(c.eventsPerSec > 0)
    assert.equal(c.lastSweepError, null)
  })
})
