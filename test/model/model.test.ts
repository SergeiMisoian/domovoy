// NotchModel against a fake SDK: sweep, realtime patches, targeted re-reads, deltas,
// quiet completion and alerts end to end (real timers, short waits).
import assert from 'node:assert/strict'
import { afterEach, describe, it } from 'node:test'
import type { AlertEvent, NotchThread } from '../../src/model/v0-types.ts'
import { NotchModel, type ModelMessage } from '../../src/model/store.ts'
import type { ListRow } from '../../src/shared/sdk-types.ts'
import { FILE_ITEM, NOW, callsTo, delay, fakeSdk, interactions, itemEvent, makeRow, unread, until } from '../support/fixtures.ts'

const settings = {
  language: 'ru',
  appearance: 'black',
  sounds: 'soft',
  volume: 35,
  showCompanion: true,
  hoverToOpen: true,
  openDoneOnHover: false,
  hotkey: 'ctrl+opt+space',
  maxRows: 8,
  quietHours: { enabled: false, from: '22:00', to: '08:00' },
  display: 'notch',
} as const

const quietLog = { debug: () => undefined, info: () => undefined, warn: () => undefined }
const models: NotchModel[] = []
afterEach(() => {
  for (const model of models.splice(0)) model.dispose()
})

function now(): number {
  return Date.now()
}

/** Rows are stamped relative to the real clock so the 24 h window applies. */
function fresh(row: ListRow, ageMs = 60_000): ListRow {
  const shift = now() - ageMs - row.updatedAt
  return {
    ...row,
    createdAt: row.createdAt + shift,
    updatedAt: row.updatedAt + shift,
    statusChangedAt: row.statusChangedAt + shift,
    latestAttentionAt: row.latestAttentionAt + shift,
    lastReadAt: row.lastReadAt === null ? null : row.lastReadAt + shift,
  }
}

async function startModel(rows: ListRow[], pending = [] as ReturnType<typeof interactions.command>[]) {
  const fake = fakeSdk({ rows, interactions: pending })
  const model = new NotchModel({
    sdk: fake.sdk,
    log: quietLog,
    config: () => ({ lang: 'ru', idleWindowHours: 24 }),
    refetchDelayMs: 10,
    recomputeDelayMs: 5,
  })
  models.push(model)
  const messages: ModelMessage[] = []
  model.onMessage((message) => messages.push(message))
  await model.sweep('test')
  await delay(30)
  return { model, messages, ...fake }
}

function threadsIn(messages: ModelMessage[], id: string): NotchThread[] {
  return messages.filter((m): m is Extract<ModelMessage, { type: 'thread' }> => m.type === 'thread' && m.thread.id === id).map((m) => m.thread)
}
function alertsIn(messages: ModelMessage[]): AlertEvent[] {
  return messages.filter((m): m is Extract<ModelMessage, { type: 'alert' }> => m.type === 'alert').map((m) => m.alert)
}

describe('NotchModel sweep', () => {
  it('publishes visible threads with projects, providers, families and interactions', async () => {
    const rows = [
      fresh(makeRow('thr_root', { title: 'ops: Перенести задачи', displayStatus: 'active' })),
      fresh(makeRow('thr_child', { parentThreadId: 'thr_root', hasPendingInteraction: true })),
      fresh(makeRow('thr_old'), 30 * 3_600_000),
      fresh(makeRow('thr_pinned', { pinnedAt: NOW }), 300 * 3_600_000),
      fresh(makeRow('thr_hidden', { visibility: 'hidden', displayStatus: 'active' })),
      fresh(makeRow('thr_archived', { archivedAt: NOW })),
    ]
    const { model, state } = await startModel(rows, [interactions.fileChange('int_file', 'thr_child')])
    state.events.set('thr_child', [itemEvent('item/started', FILE_ITEM, now() - 1_000)])
    const snap = model.snapshot(settings)
    assert.deepEqual(snap.threads.map((t) => t.id).sort(), ['thr_child', 'thr_pinned', 'thr_root'])
    const root = snap.threads.find((t) => t.id === 'thr_root')
    assert.equal(root?.tag, 'ops')
    assert.equal(root?.title, 'Перенести задачи')
    assert.equal(root?.projectName, 'Рабочий хаб')
    assert.equal(root?.providerLabel, 'Codex')
    assert.equal(root?.state, 'running')
    assert.deepEqual(root?.children, { total: 1, running: 0, needs: 1, error: 0, done: 0 })
    const child = snap.threads.find((t) => t.id === 'thr_child')
    assert.equal(child?.state, 'needs')
    assert.equal(child?.rootId, 'thr_root')
    assert.equal(child?.depth, 1)
    assert.equal(child?.pendingCount, 1)
    assert.deepEqual(snap.counts, { needs: 1, error: 0, done: 0, running: 1, queued: 0 })
    assert.equal(snap.interactions.length, 1)
    assert.equal(snap.protocol, 1)
    // Running rows get model and context; the diff of the file change arrives shortly.
    await until(() => model.snapshot(settings).threads.find((t) => t.id === 'thr_root')?.contextPercent === 42, 2_000, 'context')
    await until(() => model.snapshot(settings).threads.find((t) => t.id === 'thr_root')?.model === 'gpt-test', 2_000, 'model')
    assert.ok(callsTo(state, 'system.usageLimits').length >= 1)
    await until(() => model.snapshot(settings).usage.length === 1, 2_000, 'usage')
  })

  it('reads file diffs for a pending file change', async () => {
    const rows = [fresh(makeRow('thr_a', { hasPendingInteraction: true }))]
    const fake = fakeSdk({ rows, interactions: [interactions.fileChange()] })
    fake.state.events.set('thr_a', [itemEvent('item/started', FILE_ITEM, now() - 1_000)])
    const model = new NotchModel({ sdk: fake.sdk, log: quietLog, config: () => ({ lang: 'en', idleWindowHours: 24 }), recomputeDelayMs: 5 })
    models.push(model)
    await model.sweep('test')
    await until(() => (model.snapshot(settings).interactions[0]?.files.length ?? 0) === 2, 2_000, 'file diffs')
    assert.equal(model.snapshot(settings).interactions[0]?.title, 'Edit /repo/src/a.ts +1')
  })
})

describe('NotchModel realtime', () => {
  it('applies statusChange inline and reaches done only after children settle (quiet completion)', async () => {
    const root = fresh(makeRow('thr_root'))
    const child = fresh(makeRow('thr_child', { parentThreadId: 'thr_root', displayStatus: 'active' }))
    const { model, messages, state } = await startModel([unread(root), child])
    assert.equal(model.thread('thr_root')?.state, 'running')
    assert.equal(model.thread('thr_child')?.state, 'running')
    // The child finishes: bb would also mark it unread.
    const t = now()
    const finished = { ...child, status: 'idle', runtime: { displayStatus: 'idle', failure: null }, statusChangedAt: t, lastReadAt: null, latestAttentionAt: t } as ListRow
    state.rows.set('thr_child', finished)
    model.handleThreadChanged({
      id: 'thr_child',
      changes: ['status-changed'],
      metadata: {
        statusChange: {
          status: 'idle',
          runtime: { displayStatus: 'idle', failure: null },
          activity: finished.activity,
          latestAttentionAt: t,
          statusChangedAt: t,
          updatedAt: t,
        },
      },
    })
    await delay(30)
    assert.equal(model.thread('thr_child')?.state, 'done')
    assert.equal(model.thread('thr_root')?.state, 'done')
    // Root alert after the settle; the child (not a root) never alerts.
    await until(() => alertsIn(messages).length > 0, 4_000, 'done alert')
    await delay(200)
    assert.deepEqual(alertsIn(messages).map((a) => [a.kind, a.threadId]), [['done', 'thr_root']])
  })

  it('emits a needs alert for a new request but not for ones present at start', async () => {
    const rows = [fresh(makeRow('thr_a', { hasPendingInteraction: true })), fresh(makeRow('thr_b'))]
    const { model, messages, state } = await startModel(rows, [interactions.command('int_old', 'thr_a')])
    assert.deepEqual(alertsIn(messages), [])
    const question = interactions.question('int_new', 'thr_b')
    state.interactions.set('thr_b', [question])
    state.rows.set('thr_b', { ...state.rows.get('thr_b')!, hasPendingInteraction: true })
    model.onInteractionPending({ ...(state.rows.get('thr_b') as unknown as Parameters<NotchModel['onInteractionPending']>[0]), failedTurn: null } as never, question)
    await until(() => alertsIn(messages).length === 1, 2_000, 'needs alert')
    const [alert] = alertsIn(messages)
    assert.equal(alert?.kind, 'needs')
    assert.equal(alert?.interactionId, 'int_new')
    assert.equal(alert?.body, 'Which environment?')
    assert.equal(model.thread('thr_b')?.state, 'needs')
    assert.ok(messages.some((m) => m.type === 'interaction' && m.interaction.id === 'int_new'))
  })

  it('removes archived and deleted threads', async () => {
    const rows = [fresh(makeRow('thr_a')), fresh(makeRow('thr_b'))]
    const { model, messages, state } = await startModel(rows)
    state.rows.set('thr_a', { ...state.rows.get('thr_a')!, archivedAt: now() })
    model.handleThreadChanged({ id: 'thr_a', changes: ['archived-changed'] })
    model.handleThreadChanged({ id: 'thr_b', changes: ['thread-deleted'] })
    await until(() => model.snapshot(settings).threads.length === 0, 2_000, 'removal')
    const removed = messages.filter((m) => m.type === 'thread-removed').map((m) => (m as { threadId: string }).threadId)
    assert.deepEqual(removed.sort(), ['thr_a', 'thr_b'])
  })

  it('tracks what a running thread is doing', async () => {
    const rows = [fresh(makeRow('thr_a', { displayStatus: 'active' }))]
    const fake = fakeSdk({ rows })
    fake.state.events.set('thr_a', [itemEvent('item/started', { type: 'commandExecution', id: 'c1', command: 'npm test' }, now() - 500)])
    const model = new NotchModel({ sdk: fake.sdk, log: quietLog, config: () => ({ lang: 'ru', idleWindowHours: 24 }), recomputeDelayMs: 5 })
    models.push(model)
    await model.sweep('test')
    await until(() => model.thread('thr_a')?.nowDoing?.kind === 'command', 2_000, 'nowDoing')
    assert.equal(model.thread('thr_a')?.nowDoing?.subject, 'npm test')
    assert.ok((model.thread('thr_a')?.runningSince ?? 0) > 0)
    // A burst of item events is throttled (≥ 700 ms per thread).
    const before = callsTo(fake.state, 'threads.events.list').length
    for (let i = 0; i < 20; i += 1) {
      model.handleThreadChanged({ id: 'thr_a', changes: ['events-appended'], metadata: { eventTypes: ['item/started'] } })
    }
    await delay(300)
    assert.ok(callsTo(fake.state, 'threads.events.list').length - before <= 1)
  })

  it('announces an error after the settle with its text', async () => {
    const rows = [fresh(makeRow('thr_a', { displayStatus: 'active' }))]
    const { model, messages, state } = await startModel(rows)
    const t = now()
    const failed = { ...state.rows.get('thr_a')!, status: 'error', runtime: { displayStatus: 'error', failure: null }, statusChangedAt: t, latestAttentionAt: t, lastReadAt: null } as ListRow
    state.rows.set('thr_a', failed)
    state.events.set('thr_a', [{ type: 'turn/completed', createdAt: t, data: { status: 'failed', error: { message: 'Rate limit reached' } } }])
    model.handleThreadChanged({
      id: 'thr_a',
      changes: ['status-changed'],
      metadata: { statusChange: { status: 'error', runtime: failed.runtime, activity: failed.activity, latestAttentionAt: t, statusChangedAt: t, updatedAt: t } },
    })
    await until(() => alertsIn(messages).length === 1, 4_000, 'error alert')
    assert.deepEqual(
      alertsIn(messages).map((a) => [a.kind, a.threadId, a.body]),
      [['error', 'thr_a', 'Rate limit reached']],
    )
    assert.equal(model.thread('thr_a')?.error, 'Rate limit reached')
    assert.equal(threadsIn(messages, 'thr_a').at(-1)?.state, 'error')
  })

  it('ignores event chatter from hidden threads after one read', async () => {
    const { model, state } = await startModel([fresh(makeRow('thr_a'))])
    state.rows.set('thr_hidden', fresh(makeRow('thr_hidden', { visibility: 'hidden' })))
    model.handleThreadChanged({ id: 'thr_hidden', changes: ['thread-created'] })
    await delay(50)
    const reads = callsTo(state, 'threads.list').length
    for (let i = 0; i < 10; i += 1) {
      model.handleThreadChanged({ id: 'thr_hidden', changes: ['events-appended'], metadata: { eventTypes: ['item/started'] } })
    }
    await delay(50)
    assert.equal(callsTo(state, 'threads.list').length, reads)
    assert.equal(model.thread('thr_hidden'), undefined)
  })

  it('flags live=false while realtime reconnects and resyncs after', async () => {
    const { model, messages: all, state } = await startModel([fresh(makeRow('thr_a'))])
    assert.deepEqual(all.filter((m) => m.type === 'live').map((m) => (m as { live: boolean }).live), [true])
    const mark = all.length
    const messages = { filter: (fn: (m: ModelMessage) => boolean) => all.slice(mark).filter(fn) }
    model.handleConnection({ state: 'disconnected', reconnected: false })
    assert.equal(model.snapshot(settings).live, false)
    const sweepsBefore = callsTo(state, 'projects.list').length
    model.handleConnection({ state: 'connected', reconnected: true })
    assert.equal(model.snapshot(settings).live, true)
    assert.deepEqual(
      messages.filter((m) => m.type === 'live').map((m) => (m as { live: boolean }).live),
      [false, true],
    )
    await until(() => callsTo(state, 'projects.list').length > sweepsBefore, 3_000, 'resync sweep')
  })
})

describe('NotchModel sweep races', () => {
  it('confirms rows a paged sweep missed instead of dropping them', async () => {
    const { model, messages, sdk, state } = await startModel([fresh(makeRow('thr_a')), fresh(makeRow('thr_moving'))])
    const threads = sdk.threads as unknown as { list: (args: { threadIds?: readonly string[] }) => Promise<ListRow[]> }
    const original = threads.list
    // The paged read loses thr_moving (it moved to an earlier page mid-read); the by-id read finds it.
    threads.list = async (args) => {
      const rows = await original(args)
      return args.threadIds === undefined ? rows.filter((row) => row.id !== 'thr_moving') : rows
    }
    await model.sweep('test')
    await delay(30)
    assert.ok(model.thread('thr_moving'))
    assert.equal(messages.some((m) => m.type === 'thread-removed'), false)
    assert.ok(callsTo(state, 'threads.list').some((args) => (args as { threadIds?: string[] }).threadIds?.includes('thr_moving')))
  })

  it('keeps a realtime status patch that is newer than an in-flight sweep page', async () => {
    const { model, sdk } = await startModel([fresh(makeRow('thr_a', { displayStatus: 'active' }))])
    const threads = sdk.threads as unknown as { list: (args: unknown) => Promise<ListRow[]> }
    const original = threads.list
    let release!: () => void
    const gate = new Promise<void>((resolve) => {
      release = resolve
    })
    threads.list = async (args) => {
      const rows = await original(args) // the page is read while the thread is still active…
      await gate
      return rows
    }
    const sweep = model.sweep('test')
    await delay(10)
    const t = now()
    model.handleThreadChanged({
      id: 'thr_a',
      changes: ['status-changed'],
      metadata: {
        statusChange: {
          status: 'idle',
          runtime: { displayStatus: 'idle', failure: null },
          activity: makeRow('x').activity,
          latestAttentionAt: t,
          statusChangedAt: t,
          updatedAt: t,
        },
      },
    })
    release() // …and lands after the realtime patch.
    await sweep
    assert.equal(model.row('thr_a')?.runtime.displayStatus, 'idle')
  })
})
