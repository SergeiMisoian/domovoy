// SPEC §4.17 / §10.4 transient decisions on a fake clock: 1.2 s read gate, 2 s alert batching with one nod, nod and
// knock limits, signals / children settings, failure gating and cues, 20 s toast batching (3 completions → one toast,
// one cue), bbFrontmost, quiet / presenting / away → one digest (≥ 60 s), never a replay.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { ModelConfig } from '../../src/contract/seams.ts'
import { Transient as TransientSchema, type Transient } from '../../src/contract/v1.ts'
import {
  ALERT_BATCH_MS,
  CUE_GAP_MS,
  NOD_FAMILY_GAP_MS,
  READ_GATE_MS,
  TOAST_BATCH_MS,
  TransientEngine,
  type AlertCandidate,
  type FailureCandidate,
  type Mutes,
} from '../../src/model/transients.ts'
import { FakeTimers } from './_clock.ts'

const HELPER = { hotkey: 'ctrl+option+k', showWork: 'always', signals: 'all', sound: true, volume: 25, debugLog: false, meters: true } as const

function setup(overrides: { config?: Partial<ModelConfig>; helper?: Partial<ModelConfig['helper']> } = {}) {
  const timers = new FakeTimers()
  const emitted: Transient[] = []
  const world = {
    config: {
      lang: 'ru',
      signals: 'all',
      children: 'blockers',
      doneDecayMin: 30,
      stallMinutes: 8,
      meters: true,
      helper: { ...HELPER, ...overrides.helper },
      ...overrides.config,
    } as ModelConfig,
    mutes: { quiet: false, presenting: false, away: false } as Mutes,
    bbFrontmost: false,
    pending: new Set<string>(),
    readAt: new Map<string, number>(),
    done: new Set<string>(),
    failed: new Set<string>(),
  }
  const engine = new TransientEngine({
    timers,
    config: () => world.config,
    mutes: () => world.mutes,
    bbFrontmost: () => world.bbFrontmost,
    requestPending: (id) => world.pending.has(id),
    readSince: (threadId, familyId, since) =>
      (world.readAt.get(threadId) ?? -Infinity) >= since || (world.readAt.get(familyId) ?? -Infinity) >= since,
    familyDoneUnread: (id) => world.done.has(id),
    familyFailed: (id) => world.failed.has(id),
    failureStands: (c) => world.failed.has(c.quiet ? c.threadId : c.familyId),
    emit: (t) => {
      TransientSchema.parse(t)
      emitted.push(t)
    },
  })
  const request = (id: string, extra: Partial<AlertCandidate> = {}): AlertCandidate => {
    world.pending.add(id)
    return { id, threadId: `thr_${id}`, familyId: `fam_${id}`, kind: 'question', child: false, createdAt: timers.now(), ...extra }
  }
  const setMutes = (next: Partial<Mutes>) => {
    world.mutes = { ...world.mutes, ...next }
    engine.setMutes(world.mutes)
  }
  return { timers, emitted, world, engine, request, setMutes }
}

const toast = (familyId: string) => ({
  familyId,
  title: { tag: null, text: familyId },
  result: { line: 'Итог', facts: { durationMs: null, children: null, link: null }, hasQuestion: false },
})

describe('alerts', () => {
  it('a new question: one alert with nod and knock after the 2 s window (1.2 s gate inside it)', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestArrived(request('q1'))
    await timers.advance(ALERT_BATCH_MS - 1)
    assert.equal(emitted.length, 0)
    await timers.advance(1)
    assert.equal(emitted.length, 1)
    assert.deepEqual(
      { ...emitted[0], at: undefined, id: undefined },
      { type: 'transient', kind: 'alert', requestIds: ['q1'], nod: true, signal: true, cue: 'knock', at: undefined, id: undefined },
    )
  })

  it('reading the thread within the gate cancels nod, alert and cue (the ears still count it)', async () => {
    const { timers, emitted, engine, request, world } = setup()
    engine.requestArrived(request('q1'))
    await timers.advance(800)
    world.readAt.set('thr_q1', timers.now())
    await timers.advance(5_000)
    assert.equal(emitted.length, 0)
    assert.equal(engine.stats.gated, 1)
  })

  it('a read of the family root also counts; a read before the request does not', async () => {
    const { timers, emitted, engine, request, world } = setup()
    world.readAt.set('fam_a', timers.now() - 1)
    engine.requestArrived(request('a'))
    await timers.advance(ALERT_BATCH_MS)
    assert.equal(emitted.length, 1)
    engine.requestArrived(request('b'))
    await timers.advance(100)
    world.readAt.set('fam_b', timers.now())
    await timers.advance(ALERT_BATCH_MS)
    assert.equal(emitted.length, 1)
  })

  it('a request resolved within the window is dropped', async () => {
    const { timers, emitted, engine, request, world } = setup()
    engine.requestArrived(request('q1'))
    await timers.advance(500)
    world.pending.delete('q1')
    await timers.advance(ALERT_BATCH_MS)
    assert.equal(emitted.length, 0)
  })

  it('requests within 2 s share one alert (pager, oldest first) and one nod; a late joiner still gets its 1.2 s gate', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestArrived(request('b', { createdAt: timers.now() + 10 }))
    await timers.advance(1_500)
    engine.requestArrived(request('a', { createdAt: timers.now() - 60_000 }))
    await timers.advance(ALERT_BATCH_MS - 1_500)
    assert.equal(emitted.length, 0, 'held for the joiner gate')
    await timers.advance(READ_GATE_MS)
    assert.equal(emitted.length, 1)
    const alert = emitted[0]
    assert.ok(alert?.kind === 'alert')
    if (alert?.kind === 'alert') assert.deepEqual(alert.requestIds, ['a', 'b'])
  })

  it('a request after the 2 s window opens its own batch; the older batch keeps its late joiner\'s full 1.2 s gate', async () => {
    const { timers, emitted, engine, request, world } = setup()
    engine.requestArrived(request('a'))
    await timers.advance(1_900)
    engine.requestArrived(request('b')) // joins: gate until 3.1 s
    await timers.advance(600)
    engine.requestArrived(request('c')) // 2.5 s: outside the window → second batch (flushes at 4.5 s)
    await timers.advance(300)
    world.readAt.set('thr_b', timers.now()) // 2.8 s: b is read inside its own gate
    await timers.advance(300) // 3.1 s
    assert.deepEqual(emitted.map((t) => t.kind === 'alert' && t.requestIds), [['a']], 'b dropped by its read gate, c not yet')
    await timers.advance(1_399)
    assert.equal(emitted.length, 1)
    await timers.advance(1)
    assert.deepEqual(emitted.map((t) => t.kind === 'alert' && t.requestIds), [['a'], ['c']])
  })

  it('a request after the window opens a second alert', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestArrived(request('a'))
    await timers.advance(ALERT_BATCH_MS + 100)
    engine.requestArrived(request('b'))
    await timers.advance(ALERT_BATCH_MS)
    assert.equal(emitted.length, 2)
  })

  it('nod and knock at most once per family per 120 s; any cue at most every 4 s', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestArrived(request('a', { familyId: 'fam' }))
    await timers.advance(ALERT_BATCH_MS)
    engine.requestArrived(request('b', { familyId: 'fam' }))
    await timers.advance(ALERT_BATCH_MS + 10)
    engine.requestArrived(request('c', { familyId: 'other' }))
    await timers.advance(ALERT_BATCH_MS)
    const alerts = emitted.filter((t): t is Extract<Transient, { kind: 'alert' }> => t.kind === 'alert')
    assert.deepEqual(alerts.map((a) => [a.nod, a.cue]), [
      [true, 'knock'],
      [false, null],
      [true, 'knock'],
    ])
    await timers.advance(NOD_FAMILY_GAP_MS)
    engine.requestArrived(request('d', { familyId: 'fam' }))
    await timers.advance(ALERT_BATCH_MS)
    const last = emitted.at(-1)
    assert.ok(last?.kind === 'alert' && last.nod && last.cue === 'knock')
    // cue gap: two families nodding 2 s apart → the second nods silently
    await timers.advance(CUE_GAP_MS)
    engine.requestArrived(request('e', { familyId: 'f1' }))
    await timers.advance(ALERT_BATCH_MS + 1)
    engine.requestArrived(request('f', { familyId: 'f2' }))
    await timers.advance(ALERT_BATCH_MS)
    const [e, f] = emitted.slice(-2)
    assert.ok(e?.kind === 'alert' && e.cue === 'knock')
    assert.ok(f?.kind === 'alert' && f.nod && f.cue === null, `cue within ${CUE_GAP_MS} ms`)
  })

  it('settings: signals questions / off and children none make it ears-only (signal false, no nod, no cue)', async () => {
    {
      const { timers, emitted, engine, request } = setup({ config: { signals: 'questions' } })
      engine.requestArrived(request('plan', { kind: 'plan' }))
      engine.requestArrived(request('appr', { kind: 'approval' }))
      await timers.advance(ALERT_BATCH_MS)
      assert.deepEqual(
        emitted.map((t) => t.kind === 'alert' && [t.requestIds, t.signal, t.nod, t.cue]),
        [
          [['plan'], true, true, 'knock'],
          [['appr'], false, false, null],
        ],
      )
    }
    {
      const { timers, emitted, engine, request } = setup({ config: { signals: 'off' } })
      engine.requestArrived(request('q'))
      await timers.advance(ALERT_BATCH_MS)
      assert.ok(emitted[0]?.kind === 'alert' && !emitted[0].signal && !emitted[0].nod)
    }
    {
      const { timers, emitted, engine, request } = setup({ config: { children: 'none' } })
      engine.requestArrived(request('child', { child: true }))
      engine.requestArrived(request('root'))
      await timers.advance(ALERT_BATCH_MS)
      assert.deepEqual(emitted.map((t) => t.kind === 'alert' && [t.requestIds[0], t.signal]), [
        ['root', true],
        ['child', false],
      ])
    }
  })

  it('a child request nods and knocks (it blocks work) under the default children setting', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestArrived(request('child', { child: true }))
    await timers.advance(ALERT_BATCH_MS)
    assert.ok(emitted[0]?.kind === 'alert' && emitted[0].nod && emitted[0].cue === 'knock')
  })

  it('sound off → no cue, the nod stays', async () => {
    const { timers, emitted, engine, request } = setup({ helper: { sound: false } })
    engine.requestArrived(request('q'))
    await timers.advance(ALERT_BATCH_MS)
    assert.ok(emitted[0]?.kind === 'alert' && emitted[0].nod && emitted[0].cue === null)
  })

  it('each request id is announced once; a baseline (known) request never alerts', async () => {
    const { timers, emitted, engine, request } = setup()
    engine.requestKnown('old')
    engine.requestArrived(request('old'))
    engine.requestArrived(request('q'))
    engine.requestArrived(request('q'))
    await timers.advance(ALERT_BATCH_MS * 2)
    assert.equal(emitted.length, 1)
    assert.ok(emitted[0]?.kind === 'alert' && emitted[0].requestIds.length === 1)
  })
})

describe('failures', () => {
  const failure = (extra: Partial<FailureCandidate> = {}): FailureCandidate => ({
    familyId: 'fam',
    threadId: 'fam',
    key: 'fam:1',
    rateLimited: false,
    quiet: false,
    ...extra,
  })

  it('a root failure: one failure transient with the «Сбой» cue after the read gate', async () => {
    const { timers, emitted, engine, world } = setup()
    world.failed.add('fam')
    engine.failure(failure())
    engine.failure(failure())
    await timers.advance(READ_GATE_MS)
    assert.equal(emitted.length, 1)
    assert.ok(emitted[0]?.kind === 'failure' && emitted[0].familyId === 'fam' && emitted[0].cue === 'fail')
  })

  it('rate limits get no cue; a quiet child failure (blockersFailures) gets no cue; read cancels; a retry clears it', async () => {
    const { timers, emitted, engine, world } = setup()
    world.failed.add('fam')
    world.failed.add('child')
    engine.failure(failure({ key: 'a', rateLimited: true }))
    await timers.advance(READ_GATE_MS + 10_000)
    engine.failure(failure({ key: 'b', familyId: 'fam2', threadId: 'child', quiet: true }))
    await timers.advance(READ_GATE_MS)
    assert.deepEqual(emitted.map((t) => t.kind === 'failure' && t.cue), [null, null])
    engine.failure(failure({ key: 'c' }))
    await timers.advance(200)
    world.readAt.set('fam', timers.now())
    await timers.advance(READ_GATE_MS)
    assert.equal(emitted.length, 2)
    world.failed.delete('fam')
    engine.failure(failure({ key: 'd' }))
    await timers.advance(READ_GATE_MS)
    assert.equal(emitted.length, 2)
  })
})

describe('toasts (completions)', () => {
  it('3 completions within 20 s → one toast and one cue', async () => {
    const { timers, emitted, engine, world } = setup()
    for (const id of ['f1', 'f2', 'f3']) world.done.add(id)
    engine.completion(toast('f1'), 'f1:1')
    await timers.advance(7_000)
    engine.completion(toast('f2'), 'f2:1')
    await timers.advance(7_000)
    engine.completion(toast('f3'), 'f3:1')
    await timers.advance(TOAST_BATCH_MS - 14_000 - 1)
    assert.equal(emitted.length, 0)
    await timers.advance(1)
    assert.equal(emitted.length, 1)
    const t = emitted[0]
    assert.ok(t?.kind === 'toast')
    if (t?.kind === 'toast') {
      assert.deepEqual(t.items.map((i) => i.familyId), ['f1', 'f2', 'f3'])
      assert.equal(t.cue, 'done')
    }
  })

  it('keeps the window open through the last settle, drops read families and ignores duplicate keys', async () => {
    const { timers, emitted, engine, world } = setup()
    world.done.add('f1')
    engine.completion(toast('f1'), 'f1:1')
    engine.completion(toast('f1'), 'f1:1')
    await timers.advance(1_500)
    assert.equal(emitted.length, 0)
    world.done.add('f2')
    engine.completion(toast('f2'), 'f2:1')
    world.done.delete('f2') // read in bb meanwhile
    await timers.advance(TOAST_BATCH_MS - 1_500)
    assert.equal(emitted.length, 1)
    assert.deepEqual(emitted.flatMap((e) => e.kind === 'toast' ? e.items.map((item) => item.familyId) : []), ['f1'])
  })

  it('bb frontmost mutes completion toasts and cues', async () => {
    const { timers, emitted, engine, world } = setup()
    world.bbFrontmost = true
    world.done.add('f1')
    engine.completion(toast('f1'), 'f1:1')
    await timers.advance(TOAST_BATCH_MS)
    assert.equal(emitted.length, 0)
  })
})

describe('quiet, presenting, away → one digest', () => {
  it('quiet mutes nod / alert / toast; ending it after ≥ 60 s sends one digest without replays', async () => {
    const { timers, emitted, engine, world, request, setMutes } = setup()
    setMutes({ quiet: true })
    engine.requestArrived(request('q1'))
    engine.requestArrived(request('q2'))
    world.done.add('f1')
    engine.completion(toast('f1'), 'f1:1')
    world.failed.add('fam')
    engine.failure({ familyId: 'fam', threadId: 'fam', key: 'k', rateLimited: false, quiet: false })
    await timers.advance(30 * 60_000)
    assert.equal(emitted.length, 0)
    setMutes({ quiet: false })
    assert.equal(emitted.length, 1)
    const d = emitted[0]
    assert.ok(d?.kind === 'digest')
    if (d?.kind === 'digest') {
      assert.deepEqual(d.counts, { needs: 2, done: 1, failed: 1 })
      assert.equal(d.awayMs, 30 * 60_000)
      assert.equal(d.cue, 'knock')
    }
    await timers.advance(60_000)
    assert.equal(emitted.length, 1, 'no replay of the muted alerts')
  })

  it('lock ≥ 60 s with 2 requests and 3 completions → one digest and ≤ 1 cue on unlock', async () => {
    const { timers, emitted, engine, world, request, setMutes } = setup()
    setMutes({ away: true })
    engine.requestArrived(request('a'))
    await timers.advance(10_000)
    engine.requestArrived(request('b'))
    for (const id of ['f1', 'f2', 'f3']) {
      world.done.add(id)
      engine.completion(toast(id), `${id}:1`)
    }
    await timers.advance(60_000)
    setMutes({ away: false })
    assert.equal(emitted.length, 1)
    assert.ok(emitted[0]?.kind === 'digest' && emitted[0].counts.needs === 2 && emitted[0].counts.done === 3)
    assert.equal(emitted.filter((t) => 'cue' in t && t.cue !== null).length, 1)
  })

  it('a short absence (< 60 s) sends nothing; the ears already hold the facts', async () => {
    const { timers, emitted, engine, request, setMutes } = setup()
    setMutes({ away: true })
    engine.requestArrived(request('a'))
    await timers.advance(30_000)
    setMutes({ away: false })
    await timers.advance(10_000)
    assert.equal(emitted.length, 0)
  })

  it('nothing happened → no digest; things answered meanwhile do not count', async () => {
    const { timers, emitted, engine, world, request, setMutes } = setup()
    setMutes({ presenting: true })
    engine.requestArrived(request('a'))
    world.pending.delete('a')
    await timers.advance(120_000)
    setMutes({ presenting: false })
    assert.equal(emitted.length, 0)
  })

  it('away ends while quiet is still on: digest without a cue; never while locked', async () => {
    const { timers, emitted, engine, request, setMutes } = setup()
    setMutes({ quiet: true })
    setMutes({ away: true })
    engine.requestArrived(request('a'))
    await timers.advance(90_000)
    setMutes({ quiet: false }) // quiet expires while the screen is locked
    assert.equal(emitted.length, 0)
    setMutes({ quiet: true })
    setMutes({ away: false })
    assert.equal(emitted.length, 1)
    assert.ok(emitted[0]?.kind === 'digest' && emitted[0].cue === null)
  })

  it('a pending alert batch is folded into the digest when quiet starts mid-window', async () => {
    const { timers, emitted, engine, request, setMutes } = setup()
    engine.requestArrived(request('a'))
    await timers.advance(500)
    setMutes({ quiet: true })
    await timers.advance(120_000)
    setMutes({ quiet: false })
    assert.deepEqual(emitted.map((t) => t.kind), ['digest'])
  })
})
