// The derivation (SPEC §6.1–6.6, §6.10, §4.2): families as one row, hoisting with the breadcrumb, lanes, rank order,
// ears priority, counts, quiet completion, hygiene, provider badge, «Сейчас» on rows. Pure: a ThreadStore in, a
// contract-valid snapshot part out.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { ModelConfig } from '../../src/contract/seams.ts'
import { Family as FamilySchema, Request as RequestSchema, type Meter } from '../../src/contract/v1.ts'
import { ThreadStore } from '../../src/model/store.ts'
import { derive, type DeriveInput } from '../../src/model/view.ts'
import type { ListRow, PendingInteraction } from '../../src/shared/sdk-types.ts'
import { NOW, interactions, makeRow, unread, type RowOverrides } from '../support/fixtures.ts'

const CONFIG: ModelConfig = {
  lang: 'ru',
  signals: 'all',
  children: 'blockers',
  doneDecayMin: 30,
  stallMinutes: 8,
  meters: true,
  helper: { hotkey: 'ctrl+option+k', showWork: 'always', signals: 'all', sound: true, volume: 25, debugLog: false, meters: true },
}

function store(rows: ListRow[], pending: PendingInteraction[] = []): ThreadStore {
  const s = new ThreadStore()
  for (const row of rows) s.applyRow(row)
  for (const pi of pending) s.setInteraction(pi)
  s.projects.set('proj_1', 'Рабочий хаб')
  s.projects.set('proj_2', 'Alpina AI')
  s.providers.set('codex', 'Codex')
  s.providers.set('claude-code', 'Claude')
  return s
}

function run(s: ThreadStore, extra: Partial<DeriveInput> = {}) {
  const d = derive({
    store: s,
    config: CONFIG,
    now: NOW,
    startedAt: NOW - 3_600_000,
    runStart: new Map(),
    usage: null,
    quiet: false,
    pinned: false,
    presenting: false,
    quietUntil: null,
    ...extra,
  })
  for (const f of d.families) FamilySchema.parse(f)
  for (const r of d.requests) RequestSchema.parse(r)
  return d
}

const row = (id: string, o: RowOverrides = {}) => makeRow(id, o)
const active = (id: string, o: RowOverrides = {}) => makeRow(id, { displayStatus: 'active', statusChangedAt: NOW - 60_000, ...o })

describe('families: one row per family', () => {
  it('a 24-child fan-out is 1 row with a 24-segment ladder and «18/24 · 1 ждёт · 1 сбой» roll-up', () => {
    const rows: ListRow[] = [row('root', { title: 'research: Judge eval harness', projectId: 'proj_2' })]
    for (let i = 0; i < 18; i += 1) rows.push(row(`d${i}`, { parentThreadId: 'root', title: `Судья r${i}` }))
    rows.push(active('l1', { parentThreadId: 'root' }), active('l2', { parentThreadId: 'root' }))
    rows.push(row('q1', { parentThreadId: 'root', displayStatus: 'pending' }), row('q2', { parentThreadId: 'root', displayStatus: 'pending' }))
    rows.push(row('ask', { parentThreadId: 'root', title: 'Судья r1 · таймаут' }))
    rows.push(unread(row('bad', { parentThreadId: 'root', displayStatus: 'error', title: 'Судья r12 · пустой ответ' })))
    const d = run(store(rows, [interactions.question('req_child', 'ask')]))
    assert.equal(d.families.length, 1, 'no child appears as a top-level row')
    const f = d.families[0]
    assert.ok(f !== undefined)
    assert.equal(f.id, 'root')
    assert.equal(f.state, 'needs')
    assert.equal(f.lane, 'working', 'a hoisted request keeps a working family in «В работе»')
    assert.deepEqual(f.rollup, { total: 24, done: 18, live: 2, needs: 1, failed: 1, queued: 2 })
    assert.equal(f.ladder?.length, 24)
    assert.deepEqual(f.ladder?.slice(-6), ['live', 'live', 'queued', 'queued', 'needs', 'failed'])
    assert.deepEqual(f.title, { tag: 'research', text: 'Judge eval harness' })
    assert.deepEqual(f.requestIds, ['req_child'])
    assert.deepEqual(f.now, { verb: 'waitChildren', n: 5 }, 'live + queued + waiting children')
    // notable members: needs, failed, live, queued; done never
    assert.deepEqual(f.members.map((m) => m.state), ['needs', 'failed', 'running', 'running', 'queued', 'queued'])
    assert.deepEqual(f.more, { n: 18, done: 18, live: 0, queued: 0, failed: 0 })
    assert.equal(f.members[1]?.error?.text, '')
  })

  it('a 6-child fan-out reads as one running family; the right ear ring is Σdone / Σtotal', () => {
    const rows = [active('root')]
    for (let i = 0; i < 6; i += 1) rows.push(i < 4 ? row(`c${i}`, { parentThreadId: 'root' }) : active(`c${i}`, { parentThreadId: 'root' }))
    const d = run(store(rows))
    assert.equal(d.families.length, 1)
    assert.equal(d.families[0]?.ladder?.length, 6)
    assert.deepEqual(d.ears.right, { kind: 'work', count: 1, progress: 0.667 })
  })

  it('10 running threads plus a 24-child fan-out fit in ≤ 10 + 1 working rows, no child at the top level (P0-10)', () => {
    const rows: ListRow[] = []
    for (let i = 0; i < 9; i += 1) rows.push(active(`run${i}`))
    rows.push(row('fan'))
    for (let i = 0; i < 24; i += 1) rows.push(active(`fan.c${i}`, { parentThreadId: 'fan' }))
    const d = run(store(rows))
    const working = d.families.filter((f) => f.lane === 'working')
    assert.equal(working.length, 10)
    assert.ok(!d.families.some((f) => f.id.startsWith('fan.c')))
    assert.equal(d.counts.working, 10)
  })

  it('hoisting: a grandchild question becomes its own request with the breadcrumb «из root › child»', () => {
    const rows = [
      row('root', { title: 'research: Judge eval harness' }),
      active('batch', { parentThreadId: 'root', title: 'Прогон судей · партия 1' }),
      row('r1', { parentThreadId: 'batch', title: 'Судья r1 · таймаут', projectId: 'proj_2' }),
    ]
    const d = run(store(rows, [interactions.question('req', 'r1')]))
    const request = d.requests[0]
    assert.ok(request !== undefined)
    assert.equal(request.familyId, 'root')
    assert.deepEqual(request.breadcrumb, [
      { threadId: 'root', title: { tag: 'research', text: 'Judge eval harness' } },
      { threadId: 'batch', title: { tag: null, text: 'Прогон судей · партия 1' } },
    ])
    const family = d.families[0]
    assert.deepEqual(family?.requestIds, ['req'])
    const hoisted = family?.members.find((m) => m.id === 'r1')
    assert.equal(hoisted?.depth, 2)
    assert.equal(hoisted?.state, 'needs')
    assert.deepEqual(hoisted?.project, { id: 'proj_2', name: 'Alpina AI', mark: hoisted?.project?.mark ?? -1 }, 'cross-project child shows its own project')
    assert.deepEqual(d.ears.left, { kind: 'needs', glyph: 'question', count: 1 })
  })

  it('a request on a root with nothing live sits in the «Ждут» lane; its age is the request time', () => {
    const d = run(store([row('root', { hasPendingInteraction: true })], [interactions.command('req', 'root')]))
    const f = d.families[0]
    assert.equal(f?.lane, 'needs')
    assert.equal(f?.since, new Date(interactions.command().createdAt).toISOString())
    assert.equal(d.counts.lanes.needs, 1)
  })
})

describe('quiet completion and failure rules', () => {
  it('the root is not done while any descendant (any depth) still works', () => {
    const rows = [unread(row('root')), row('child', { parentThreadId: 'root' }), active('grand', { parentThreadId: 'child' })]
    const d = run(store(rows))
    assert.equal(d.families[0]?.state, 'running')
    assert.equal(d.counts.done, 0)
    const settled = run(store([unread(row('root')), row('child', { parentThreadId: 'root' }), row('grand', { parentThreadId: 'child' })]))
    assert.equal(settled.families[0]?.state, 'done')
    assert.equal(settled.families[0]?.lane, 'done')
  })

  it('background work or queued messages keep a root from being done', () => {
    assert.equal(run(store([unread(row('r', { activity: { activeWorkflowCount: 1 } }))])).families[0]?.state, 'running')
    assert.equal(run(store([unread(row('r', { queuedWork: 'waiting' }))])).families[0]?.queued, 1)
  })

  it('a single child failure is silent (coral segment only); every child failed with an idle root → family failed', () => {
    const partial = run(store([unread(row('root')), unread(row('a', { parentThreadId: 'root', displayStatus: 'error' })), row('b', { parentThreadId: 'root' })]))
    assert.equal(partial.families[0]?.state, 'done')
    assert.deepEqual(partial.families[0]?.ladder, ['done', 'failed'])
    assert.deepEqual(partial.ears.left, { kind: 'done', count: 1 })
    const all = run(store([row('root'), unread(row('a', { parentThreadId: 'root', displayStatus: 'error' }))]))
    assert.equal(all.families[0]?.state, 'failed')
    assert.equal(all.families[0]?.lane, 'needs')
    assert.deepEqual(all.ears.left, { kind: 'failed', count: 1 })
  })

  it('a failed root shows its error and the rate limit', () => {
    const s = store([unread(row('root', { displayStatus: 'error' }))])
    s.failures.set('root', { text: 'Достигнут недельный лимит Codex', rateLimit: { provider: 'Codex', resetsAt: new Date(NOW + 3_600_000).toISOString() }, at: NOW - 5_000 })
    const f = run(s).families[0]
    assert.equal(f?.state, 'failed')
    assert.deepEqual(f?.error, { text: 'Достигнут недельный лимит Codex', rateLimit: { provider: 'Codex', resetsAt: new Date(NOW + 3_600_000).toISOString() } })
    assert.equal(f?.since, new Date(NOW - 5_000).toISOString())
  })

  it('a done family carries the Итог with facts (duration from the run start, children, link)', () => {
    const s = store([unread(row('root', { statusChangedAt: NOW - 1_000 })), row('c', { parentThreadId: 'root', statusChangedAt: NOW - 2_000 })])
    const rootRow = s.rows.get('root')
    s.assistant.set('root', { key: rootRow?.latestAttentionAt ?? 0, text: 'Итог: всё готово.\n\nhttps://github.com/a/b/pull/7' })
    const f = run(s, { runStart: new Map([['root', NOW - 41 * 60_000]]) }).families[0]
    assert.deepEqual(f?.result, {
      line: 'Итог: всё готово.',
      facts: { durationMs: 41 * 60_000 - 1_000, children: { done: 1, total: 1, failed: 0 }, link: { label: 'PR #7', url: 'https://github.com/a/b/pull/7' } },
      hasQuestion: false,
    })
  })
})

describe('rank order (SPEC §6.2)', () => {
  it('keeps running threads in start order while they and their children report progress', () => {
    const s = store([
      active('first', { statusChangedAt: NOW - 40_000 }),
      active('second', { statusChangedAt: NOW - 10_000 }),
      active('child', { parentThreadId: 'first', statusChangedAt: NOW - 1_000 }),
    ])
    for (const id of ['child', 'first', 'second', 'first']) {
      s.lastItemAt.set(id, NOW)
      assert.deepEqual(run(s).families.map((f) => f.id), ['second', 'first'])
    }
    s.setInteraction(interactions.question('q', 'child'))
    assert.deepEqual(run(s).families.map((f) => f.id), ['first', 'second'])
  })

  it('requests (oldest) > failed (newest) > stalled (longest silence) > running (latest start) > queued (oldest) > done (newest) > idle', () => {
    const rows: ListRow[] = [
      row('idle1', { updatedAt: NOW - 10_000 }),
      row('idle2', { updatedAt: NOW - 1_000 }),
      unread(row('done1', { statusChangedAt: NOW - 50_000 })),
      unread(row('done2', { statusChangedAt: NOW - 5_000 })),
      row('queued1', { displayStatus: 'pending', statusChangedAt: NOW - 9_000 }),
      row('queued2', { displayStatus: 'pending', statusChangedAt: NOW - 90_000 }),
      active('run1', { statusChangedAt: NOW - 100_000 }),
      active('run2', { statusChangedAt: NOW - 10_000 }),
      unread(row('fail1', { displayStatus: 'error', statusChangedAt: NOW - 70_000 })),
      unread(row('fail2', { displayStatus: 'error', statusChangedAt: NOW - 7_000 })),
      row('ask1'),
      row('ask2'),
    ]
    const older = { ...interactions.question('r_old', 'ask2'), createdAt: NOW - 600_000 } as PendingInteraction
    const s = store(rows, [interactions.question('r_new', 'ask1'), older])
    s.lastItemAt.set('stall1', NOW - 20 * 60_000)
    s.applyRow(active('stall1', { statusChangedAt: NOW - 30 * 60_000 }))
    s.applyRow(active('stall2', { statusChangedAt: NOW - 12 * 60_000 }))
    s.lastItemAt.set('stall1', NOW - 20 * 60_000)
    s.lastItemAt.set('stall2', NOW - 10 * 60_000)
    const d = run(s, { startedAt: NOW - 3_600_000 })
    assert.deepEqual(d.families.map((f) => f.id), [
      'ask2', 'ask1', 'fail2', 'fail1', 'stall1', 'stall2', 'run2', 'run1', 'queued2', 'queued1', 'done2', 'done1', 'idle2', 'idle1',
    ])
    assert.deepEqual(d.families.map((f) => f.rank), d.families.map((_, i) => i))
    assert.equal(d.families.find((f) => f.id === 'stall1')?.now?.verb, 'silent')
  })

  it('lists ≤ 60 live families, then the 10 most recent idle roots; counts.idle has them all', () => {
    const rows: ListRow[] = []
    for (let i = 0; i < 70; i += 1) rows.push(active(`a${i}`))
    for (let i = 0; i < 15; i += 1) rows.push(row(`i${i}`, { updatedAt: NOW - i * 1_000 }))
    const d = run(store(rows))
    assert.equal(d.families.length, 70)
    assert.equal(d.families.filter((f) => f.lane === 'idle').length, 10)
    assert.equal(d.families.at(-10)?.id, 'i0')
    assert.equal(d.counts.idle, 15)
    assert.equal(d.counts.working, 70)
  })
})

describe('ears (SPEC §4.2)', () => {
  it('L1 requests > L2 failed > L3 fresh done > none; R2 hourglass when every working family is silent', () => {
    const base = [unread(row('done1')), unread(row('fail1', { displayStatus: 'error' })), row('ask')]
    const all = run(store(base, [interactions.plan('p', 'ask')]))
    assert.deepEqual(all.ears.left, { kind: 'needs', glyph: 'plan', count: 1 })
    assert.deepEqual(run(store(base)).ears.left, { kind: 'failed', count: 1 })
    assert.deepEqual(run(store([unread(row('done1'))])).ears.left, { kind: 'done', count: 1 })
    const stale = run(store([unread(row('done1', { statusChangedAt: NOW - 31 * 60_000 }))]))
    assert.deepEqual(stale.ears.left, { kind: 'none' }, 'done decays from the ear after doneDecayMin')
    assert.equal(stale.counts.done, 1, 'but stays in «Готово»')
    const silent = store([active('s1', { statusChangedAt: NOW - 3_600_000 }), row('q', { displayStatus: 'pending' })])
    silent.lastItemAt.set('s1', NOW - 20 * 60_000)
    const ears = run(silent, { startedAt: NOW - 7_200_000 }).ears
    assert.deepEqual(ears.right, { kind: 'work', count: 2, progress: null }, 'a queued family is not silent')
    const onlySilent = store([active('s1', { statusChangedAt: NOW - 3_600_000 })])
    onlySilent.lastItemAt.set('s1', NOW - 20 * 60_000)
    assert.deepEqual(run(onlySilent, { startedAt: NOW - 7_200_000 }).ears.right, { kind: 'stalled', count: 1 })
  })

  it('the stall clock of a thread with no item seen starts at the model start', () => {
    const s = store([active('s1', { statusChangedAt: NOW - 3_600_000 })])
    assert.equal(run(s, { startedAt: NOW - 60_000 }).families[0]?.state, 'running')
    assert.equal(run(s, { startedAt: NOW - 9 * 60_000 }).families[0]?.state, 'stalled')
  })

  it('fuel line: ≥ 85 % amber, ≥ 95 % coral; meters off → none; quiet flag', () => {
    const meter = (usedPercent: number): Meter => ({ provider: 'codex', providerName: 'Codex', window: 'Weekly limit', windowKey: 'week', usedPercent, resetsAt: null, observedAt: null })
    assert.equal(run(store([]), { usage: [meter(84)] }).ears.fuel, null)
    assert.equal(run(store([]), { usage: [meter(85), meter(10)] }).ears.fuel, 'amber')
    assert.equal(run(store([]), { usage: [meter(95)] }).ears.fuel, 'coral')
    assert.equal(run(store([]), { quiet: true }).ears.quiet, true)
  })

  it('counts: lanes.needs = requests + failed families; all = needs + working + done', () => {
    const d = run(
      store(
        [row('a'), row('b'), unread(row('f', { displayStatus: 'error' })), active('w'), unread(row('d'))],
        [interactions.question('q1', 'a'), interactions.command('q2', 'a'), interactions.plan('q3', 'b')],
      ),
    )
    assert.deepEqual(d.counts, { requests: 3, failed: 1, done: 1, working: 1, stalled: 0, idle: 0, lanes: { all: 6, needs: 4, working: 1, done: 1 } })
    assert.deepEqual(d.ears.left, { kind: 'needs', glyph: 'question', count: 3 })
  })
})

describe('rows', () => {
  it('provider badge only for non-dominant providers; providerName always; model from the cache', () => {
    const s = store([active('a'), active('b'), active('c', { providerId: 'claude-code' })])
    s.models.set('a', 'gpt-5.5 high')
    const d = run(s)
    const byId = new Map(d.families.map((f) => [f.id, f]))
    assert.equal(byId.get('a')?.provider, null)
    assert.equal(byId.get('a')?.providerName, 'Codex')
    assert.equal(byId.get('a')?.model, 'gpt-5.5 high')
    assert.equal(byId.get('c')?.provider, 'Claude')
  })

  it('«Сейчас» on a running root comes from the detail cache; waits come from the row', () => {
    const s = store([active('a'), row('b', { displayStatus: 'waiting-for-host', environmentName: 'mac-mini' }), row('c', { activity: { activeWorkflowCount: 1 } })])
    s.now.set('a', { line: { verb: 'tool', service: 'Asana', toolVerb: 'move', tool: 'move_task', arg: 'Счёт Kalinka' }, shownAt: NOW, last: null })
    s.workflowName.set('c', 'judges')
    const byId = new Map(run(s).families.map((f) => [f.id, f]))
    assert.equal(byId.get('a')?.now?.toolVerb, 'move')
    assert.deepEqual(byId.get('b')?.now, { verb: 'host', arg: 'mac-mini' })
    assert.deepEqual(byId.get('c')?.now, { verb: 'workflow', arg: 'judges' })
    assert.equal(byId.get('c')?.background, 'judges')
  })

  it('titles: tag split, fallback, «Без названия»', () => {
    const d = run(store([row('a', { title: 'ops: Перенести задачи' }), row('b', { title: null, titleFallback: 'Черновик' }), row('c', { title: '  ' })]))
    const titles = new Map(d.families.map((f) => [f.id, f.title]))
    assert.deepEqual(titles.get('a'), { tag: 'ops', text: 'Перенести задачи' })
    assert.deepEqual(titles.get('b'), { tag: null, text: 'Черновик' })
    assert.deepEqual(titles.get('c'), { tag: null, text: 'Без названия' })
  })

  it('hygiene: live threads and the ones untouched for 14+ days that do not run', () => {
    const d = run(store([row('new'), row('old', { updatedAt: NOW - 15 * 86_400_000 }), active('oldRunning', { updatedAt: NOW - 15 * 86_400_000 })]))
    assert.deepEqual(d.hygiene, { live: 3, stale: 1, staleDays: 14 })
  })
})
