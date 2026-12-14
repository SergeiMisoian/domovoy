// Intents → exact SDK calls against a fake bb (SPEC §5.4, §10.7, P0-06/07/19/32): guarded resolve from the stored
// interaction, grants, answer validation, deny + send, reply modes, family stop, retry guards, mark read / archive
// with the 8 s undo ledger, open retries, runtime state.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { IntentExecutor, sdkFailure } from '../../src/actions/intents.ts'
import { RequestMemory } from '../../src/actions/requests.ts'
import { SessionStore } from '../../src/actions/session.ts'
import { UndoLedger } from '../../src/actions/undo.ts'
import type { AnswerValue, Intent, IntentResult, Request } from '../../src/contract/v1.ts'
import type { PendingInteraction } from '../../src/shared/sdk-types.ts'
import { callsTo, interactions, makeRow, NOW } from '../support/fixtures.ts'
import { extendedSdk, manualTimers, memoryKv, quietLog, stubModel } from './support.ts'

function request(id: string, threadId: string, kind: Request['kind'] = 'approval'): Request {
  return { id, threadId, kind } as unknown as Request
}

async function setup(opts: { interactions?: PendingInteraction[]; rows?: ReturnType<typeof makeRow>[]; known?: Request[] } = {}) {
  const fake = extendedSdk({ rows: opts.rows ?? [makeRow('thr_a')], interactions: opts.interactions ?? [] })
  const model = stubModel()
  model.requests.clear()
  for (const r of opts.known ?? []) model.requests.set(r.id, r)
  const timers = manualTimers(NOW)
  const kv = memoryKv()
  const session = new SessionStore(kv, timers)
  await session.load()
  const requests = new RequestMemory(timers)
  const undo = new UndoLedger(timers)
  const executor = new IntentExecutor({ sdk: fake.sdk, model, requests, undo, session, log: quietLog, timers })
  const run = (intent: Intent): Promise<IntentResult> => executor.execute(intent)
  return { fake, model, timers, session, kv, requests, undo, executor, run }
}

describe('decide (approvals and plans)', () => {
  it('allow_once on a command → resolve with grantedPermissions null, flash ok.allowed', async () => {
    const t = await setup({ interactions: [interactions.command()], known: [request('int_cmd', 'thr_a')] })
    assert.deepEqual(await t.run({ type: 'decide', requestId: 'int_cmd', decision: 'allow_once' }), { ok: true, flash: 'ok.allowed' })
    assert.deepEqual(callsTo(t.fake.state, 'threads.interactions.get'), [{ threadId: 'thr_a', interactionId: 'int_cmd' }])
    assert.deepEqual(callsTo(t.fake.state, 'threads.interactions.resolve'), [
      { threadId: 'thr_a', interactionId: 'int_cmd', resolution: { decision: 'allow_once', grantedPermissions: null } },
    ])
    assert.deepEqual(t.model.seen.touched, ['thr_a'])
  })

  it('allow_for_session takes the grant from the stored subject (sessionGrant / permissions), never from input', async () => {
    const t = await setup({
      interactions: [interactions.command(), interactions.permission()],
      known: [request('int_cmd', 'thr_a'), request('int_perm', 'thr_a')],
    })
    assert.deepEqual(await t.run({ type: 'decide', requestId: 'int_cmd', decision: 'allow_for_session' }), { ok: true, flash: 'ok.session' })
    assert.deepEqual(await t.run({ type: 'decide', requestId: 'int_perm', decision: 'allow_once' }), { ok: true, flash: 'ok.allowed' })
    const grant = { fileSystem: { read: ['/repo'], write: ['/repo/src'] }, network: { enabled: true } }
    const resolved = callsTo(t.fake.state, 'threads.interactions.resolve') as Array<{ resolution: unknown }>
    assert.deepEqual(resolved.map((r) => r.resolution), [
      { decision: 'allow_for_session', grantedPermissions: grant },
      { decision: 'allow_once', grantedPermissions: grant },
    ])
  })

  it('refuses a decision bb did not offer (no ⇧Y without allow_for_session) and a question as an approval', async () => {
    const t = await setup({
      interactions: [interactions.fileChange(), interactions.question()],
      known: [request('int_file', 'thr_a'), request('int_q', 'thr_a', 'question')],
    })
    const r = await t.run({ type: 'decide', requestId: 'int_file', decision: 'allow_for_session' })
    assert.equal(!r.ok && r.code, 'invalid')
    const q = await t.run({ type: 'decide', requestId: 'int_q', decision: 'allow_once' })
    assert.equal(!q.ok && q.code, 'invalid')
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 0)
  })

  it('plan: y approves (allow_once → ok.planApproved), n keeps planning (deny → ok.keepPlanning)', async () => {
    const t = await setup({
      interactions: [interactions.plan('int_plan'), interactions.plan('int_plan2')],
      known: [request('int_plan', 'thr_a', 'plan'), request('int_plan2', 'thr_a', 'plan')],
    })
    assert.deepEqual(await t.run({ type: 'decide', requestId: 'int_plan', decision: 'allow_once' }), { ok: true, flash: 'ok.planApproved' })
    assert.deepEqual(await t.run({ type: 'decide', requestId: 'int_plan2', decision: 'deny' }), { ok: true, flash: 'ok.keepPlanning' })
  })

  it('a form (plugin / provider request) is answered in bb only in P0', async () => {
    const t = await setup({ interactions: [interactions.pluginForm()], known: [request('int_plugin', 'thr_a', 'form')] })
    const r = await t.run({ type: 'decide', requestId: 'int_plugin', decision: 'allow_once' })
    assert.equal(!r.ok && r.code, 'unsupported')
  })
})

describe('guards (P0-32 answer races)', () => {
  it('already resolved in bb → already_resolved, no resolve', async () => {
    const resolved = { ...interactions.command(), status: 'resolved' } as PendingInteraction
    const t = await setup({ interactions: [resolved], known: [request('int_cmd', 'thr_a')] })
    const r = await t.run({ type: 'decide', requestId: 'int_cmd', decision: 'allow_once' })
    assert.equal(!r.ok && r.code, 'already_resolved')
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 0)
  })

  it('past expiresAt → expired', async () => {
    const expired = { ...interactions.question(), expiresAt: NOW - 1 } as PendingInteraction
    const t = await setup({ interactions: [expired], known: [request('int_q', 'thr_a', 'question')] })
    const r = await t.run({ type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } })
    assert.equal(!r.ok && r.code, 'expired')
  })

  it('the model already dropped it: the wire memory still finds the thread → already_resolved, not not_found', async () => {
    const t = await setup({ interactions: [] })
    t.requests.remember([request('int_gone', 'thr_a')])
    const r = await t.run({ type: 'decide', requestId: 'int_gone', decision: 'deny' })
    assert.equal(!r.ok && r.code, 'already_resolved')
    const unknown = await t.run({ type: 'decide', requestId: 'never_seen', decision: 'deny' })
    assert.equal(!unknown.ok && unknown.code, 'not_found')
  })

  it('two submits at once → one resolve, the other already_resolved (no double resolve)', async () => {
    const t = await setup({ interactions: [interactions.question()], known: [request('int_q', 'thr_a', 'question')] })
    const answer: Intent = { type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } }
    const [a, b] = await Promise.all([t.run(answer), t.run(answer)])
    assert.deepEqual(a, { ok: true, flash: 'ok.answered' })
    assert.equal(!b.ok && b.code, 'already_resolved')
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 1)
  })

  it('a resolve that loses the race in bb (409) → already_resolved', async () => {
    const t = await setup({ interactions: [interactions.command()], known: [request('int_cmd', 'thr_a')] })
    t.fake.state.resolveError = Object.assign(new Error('interaction is resolving'), { status: 409 })
    const r = await t.run({ type: 'decide', requestId: 'int_cmd', decision: 'allow_once' })
    assert.equal(!r.ok && r.code, 'already_resolved')
  })

  it('maps SDK errors to contract codes', () => {
    assert.equal((sdkFailure(Object.assign(new Error('x'), { status: 404 })) as { code: string }).code, 'not_found')
    assert.equal((sdkFailure(new Error('fetch failed')) as { code: string }).code, 'offline')
    assert.equal((sdkFailure(new Error('boom')) as { code: string }).code, 'sdk_error')
  })
})

describe('answer', () => {
  it('validates all Codex questions, including text-only questions, before responding', async () => {
    const pi = interactions.codexQuestion()
    pi.payload.data = { questions: [{ title: 'Pick', options: ['A', 'B'] }, { title: 'Why?', options: null }, { title: 'When?' }] }
    const t = await setup({ interactions: [pi], known: [request(pi.id, pi.threadId, 'question')] })
    const answer = (answers: Record<string, AnswerValue>) => t.run({ type: 'answer', requestId: pi.id, answers })
    const choice = { 'question-1': { selected: ['option-1'] } }
    const text = { 'question-2': { selected: [], freeText: '  Reason  ' }, 'question-3': { selected: [], freeText: 'Today' } }
    for (const answers of [
      choice, text, { ...choice, ...text, 'question-4': { selected: [] } },
      { ...text, 'question-1': { selected: ['A'] } },
      { ...text, 'question-1': { selected: ['option-1', 'option-2'] } },
      { ...text, 'question-1': { selected: ['option-1'], freeText: 'B' } },
      { ...choice, ...text, 'question-2': { selected: ['option-1'] } },
    ]) {
      const result = await answer(answers)
      assert.equal(!result.ok && result.code, 'invalid')
    }
    assert.equal(callsTo(t.fake.state, 'threads.interactions.respond').length, 0)
    assert.deepEqual(await answer({ ...choice, ...text }), { ok: true, flash: 'ok.answered' })
    assert.deepEqual(callsTo(t.fake.state, 'threads.interactions.respond'), [{
      threadId: pi.threadId, interactionId: pi.id,
      value: { answers: { ...choice, ...text, 'question-2': { selected: [], freeText: 'Reason' } } },
    }])
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 0)
    assert.equal(callsTo(t.fake.state, 'threads.send').length, 0)
  })

  it('re-checks the stored form and refuses a different renderer even when the model saw a question', async () => {
    const pi = interactions.codexQuestion()
    pi.origin.rendererId = 'other'
    const t = await setup({ interactions: [pi], known: [request(pi.id, pi.threadId, 'question')] })
    const result = await t.run({ type: 'answer', requestId: pi.id, answers: { 'question-1': { selected: ['option-2'] } } })
    assert.equal(!result.ok && result.code, 'unsupported')
    assert.equal(callsTo(t.fake.state, 'threads.interactions.respond').length, 0)
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 0)
  })

  it('allows retry after a failed Codex submission', async () => {
    const pi = interactions.codexQuestion()
    const t = await setup({ interactions: [pi], known: [request(pi.id, pi.threadId, 'question')] })
    const send = () => t.run({ type: 'answer', requestId: pi.id, answers: { 'question-1': { selected: ['option-2'] } } })
    const { interactions: sdk } = t.fake.sdk.threads
    const respond = sdk.respond
    sdk.respond = async () => { throw new Error('fetch failed') }
    const first = await send()
    assert.equal(!first.ok && first.code, 'offline')
    sdk.respond = respond
    assert.deepEqual(await send(), { ok: true, flash: 'ok.answered' })
    assert.deepEqual(t.model.seen.touched, [pi.threadId])
  })

  it('validates against the stored questions and resolves user_answer', async () => {
    const t = await setup({ interactions: [interactions.question()], known: [request('int_q', 'thr_a', 'question')] })
    const bad: Array<Record<string, AnswerValue>> = [
      { q1: { selected: ['nope'] } },
      { q1: { selected: ['staging', 'prod'] } },
      { q2: { selected: ['ops'] } },
      { q1: { selected: ['prod'] }, q9: { selected: [] } },
      { q1: { selected: ['prod'] }, q2: { selected: [], freeText: 'x' } },
    ]
    for (const answers of bad) {
      const r = await t.run({ type: 'answer', requestId: 'int_q', answers })
      assert.equal(!r.ok && r.code, 'invalid', JSON.stringify(answers))
    }
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 0)
    const good = await t.run({
      type: 'answer',
      requestId: 'int_q',
      answers: { q1: { selected: [], freeText: '  staging-2  ' }, q2: { selected: ['ops', 'dev'] } },
    })
    assert.deepEqual(good, { ok: true, flash: 'ok.answered' })
    assert.deepEqual((callsTo(t.fake.state, 'threads.interactions.resolve')[0] as { resolution: unknown }).resolution, {
      kind: 'user_answer',
      answers: { q1: { selected: [], freeText: 'staging-2' }, q2: { selected: ['ops', 'dev'] } },
    })
  })
})

describe('deny with a reason / revise a plan = deny + send (P0-06, P0-07)', () => {
  it('denyWithReason → resolve deny, then send(auto) with the text', async () => {
    const t = await setup({ interactions: [interactions.command()], known: [request('int_cmd', 'thr_a')] })
    assert.deepEqual(await t.run({ type: 'denyWithReason', requestId: 'int_cmd', text: 'не трогай прод' }), { ok: true, flash: 'ok.deniedReason', delivery: 'sent' })
    assert.deepEqual(callsTo(t.fake.state, 'threads.interactions.resolve'), [
      { threadId: 'thr_a', interactionId: 'int_cmd', resolution: { decision: 'deny' } },
    ])
    assert.deepEqual(callsTo(t.fake.state, 'threads.send'), [
      { threadId: 'thr_a', mode: 'auto', input: [{ type: 'text', text: 'не трогай прод', mentions: [] }] },
    ])
    const order = t.fake.state.calls.map((c) => c.path).filter((p) => p === 'threads.interactions.resolve' || p === 'threads.send')
    assert.deepEqual(order, ['threads.interactions.resolve', 'threads.send'])
  })

  it('revisePlan → deny + send, flash ok.planRevised; on a non-plan → invalid', async () => {
    const t = await setup({ interactions: [interactions.plan(), interactions.command()], known: [request('int_plan', 'thr_a', 'plan'), request('int_cmd', 'thr_a')] })
    assert.deepEqual(await t.run({ type: 'revisePlan', requestId: 'int_plan', text: 'сначала тесты' }), { ok: true, flash: 'ok.planRevised', delivery: 'sent' })
    const r = await t.run({ type: 'revisePlan', requestId: 'int_cmd', text: 'x' })
    assert.equal(!r.ok && r.code, 'invalid')
  })

  it('the deny stands when the send fails → ok.deniedReasonFailed', async () => {
    const t = await setup({ interactions: [interactions.plan()], known: [request('int_plan', 'thr_a', 'plan')] })
    t.fake.state.sendError = new Error('thread busy')
    assert.deepEqual(await t.run({ type: 'revisePlan', requestId: 'int_plan', text: 'x' }), { ok: true, flash: 'ok.deniedReasonFailed' })
    assert.equal(callsTo(t.fake.state, 'threads.interactions.resolve').length, 1)
  })
})

describe('reply modes (SPEC §5.4)', () => {
  it('idle → auto; running → queue-if-active; running + steer → steer-if-supported; queued delivery → ok.queued', async () => {
    const t = await setup({ rows: [makeRow('thr_idle'), makeRow('thr_run', { displayStatus: 'active' })] })
    assert.deepEqual(await t.run({ type: 'reply', threadId: 'thr_idle', text: 'привет', steer: false }), { ok: true, flash: 'ok.sent', delivery: 'sent' })
    assert.deepEqual(await t.run({ type: 'reply', threadId: 'thr_idle', text: 'x', steer: true }), { ok: true, flash: 'ok.sent', delivery: 'sent' })
    assert.deepEqual(await t.run({ type: 'reply', threadId: 'thr_run', text: 'x', steer: true }), { ok: true, flash: 'ok.steered', delivery: 'sent' })
    t.fake.state.sendDelivery = 'queued'
    assert.deepEqual(await t.run({ type: 'reply', threadId: 'thr_run', text: 'x', steer: false }), { ok: true, flash: 'ok.queued', delivery: 'queued' })
    assert.deepEqual(await t.run({ type: 'reply', threadId: 'thr_run', text: 'x', steer: true }), { ok: true, flash: 'ok.queued', delivery: 'queued' })
    const modes = (callsTo(t.fake.state, 'threads.send') as Array<{ mode: string }>).map((c) => c.mode)
    assert.deepEqual(modes, ['auto', 'auto', 'steer-if-supported', 'queue-if-active', 'steer-if-supported'])
  })
})

describe('stop', () => {
  it('a family stops its running members deepest first', async () => {
    const rows = [
      makeRow('root', { displayStatus: 'active' }),
      makeRow('child_a', { displayStatus: 'active', parentThreadId: 'root' }),
      makeRow('child_b', { displayStatus: 'idle', parentThreadId: 'root' }),
      makeRow('grand', { displayStatus: 'starting', parentThreadId: 'child_a' }),
    ]
    const t = await setup({ rows })
    t.fake.state.descendants.set('root', ['child_a', 'child_b', 'grand'])
    assert.deepEqual(await t.run({ type: 'stop', threadId: 'root', family: true }), { ok: true, flash: 'ok.stopped', affected: 3 })
    assert.deepEqual(callsTo(t.fake.state, 'threads.stop'), [{ threadId: 'grand' }, { threadId: 'child_a' }, { threadId: 'root' }])
  })

  it('a single thread stops just that thread', async () => {
    const t = await setup({ rows: [makeRow('thr_a', { displayStatus: 'active' })] })
    assert.deepEqual(await t.run({ type: 'stop', threadId: 'thr_a', family: false }), { ok: true, flash: 'ok.stopped', affected: 1 })
    assert.deepEqual(callsTo(t.fake.state, 'threads.stop'), [{ threadId: 'thr_a' }])
  })
})

describe('retry', () => {
  it('only while failedTurn && !retryQueued; at → retry({sendAt}) with ok.retryAt', async () => {
    const t = await setup({ rows: [makeRow('thr_ok'), makeRow('thr_fail'), makeRow('thr_queued')] })
    t.fake.state.failedTurns.set('thr_fail', { retryQueued: false })
    t.fake.state.failedTurns.set('thr_queued', { retryQueued: true })
    const none = await t.run({ type: 'retry', threadId: 'thr_ok', at: null })
    assert.equal(!none.ok && none.code, 'already_resolved')
    assert.deepEqual(await t.run({ type: 'retry', threadId: 'thr_queued', at: null }), { ok: true, flash: 'ok.retrying' })
    assert.deepEqual(await t.run({ type: 'retry', threadId: 'thr_fail', at: null }), { ok: true, flash: 'ok.retrying' })
    const at = new Date(NOW + 3_600_000).toISOString()
    const later = await t.run({ type: 'retry', threadId: 'thr_fail', at })
    assert.equal(later.ok && later.flash, 'ok.retryAt')
    assert.match(later.ok ? (later.args?.time ?? '') : '', /^\d\d:\d\d$/)
    assert.deepEqual(callsTo(t.fake.state, 'threads.retry'), [{ threadId: 'thr_fail' }, { threadId: 'thr_fail', sendAt: NOW + 3_600_000 }])
  })
})

describe('mark read / archive + ⌘Z (P0-19)', () => {
  it('markRead marks only unread threads, returns an undo token; undo → markUnread on exactly those', async () => {
    const unread = (id: string) => makeRow(id, { lastReadAt: null })
    const t = await setup({ rows: [unread('a'), makeRow('b'), unread('c')] })
    const r = await t.run({ type: 'markRead', threadIds: ['a', 'b', 'c', 'a'] })
    assert.ok(r.ok && r.undoToken !== undefined)
    assert.equal(r.ok && r.affected, 2)
    assert.equal(r.ok && r.flash, 'ok.read')
    assert.deepEqual(callsTo(t.fake.state, 'threads.markRead'), [{ threadId: 'a' }, { threadId: 'c' }])
    const undone = await t.run({ type: 'undo', token: r.ok ? (r.undoToken ?? '') : '' })
    assert.deepEqual(undone, { ok: true, flash: 'ok.restored', affected: 2 })
    assert.deepEqual(callsTo(t.fake.state, 'threads.markUnread'), [{ threadId: 'a' }, { threadId: 'c' }])
    const again = await t.run({ type: 'undo', token: r.ok ? (r.undoToken ?? '') : '' })
    assert.equal(!again.ok && again.code, 'not_found', 'tokens are single-use')
  })

  it('archive previews the cascade, archives the root, reports the count; undo within 8 s unarchives every id, root first', async () => {
    const t = await setup({ rows: [makeRow('root')] })
    t.fake.state.cascade.set('root', ['c1', 'c2'])
    t.fake.state.archived.set('root', ['c2', 'root', 'c1'])
    const r = await t.run({ type: 'archive', rootId: 'root' })
    assert.ok(r.ok)
    assert.equal(r.flash, 'ok.archived')
    assert.deepEqual(r.args, { n: '3' })
    assert.equal(r.affected, 3)
    assert.deepEqual(callsTo(t.fake.state, 'threads.experimental_listCascade'), [{ threadIds: ['root'], action: 'archive' }])
    assert.deepEqual(callsTo(t.fake.state, 'threads.archive'), [{ threadId: 'root' }])
    t.timers.advance(7_900)
    assert.deepEqual(await t.run({ type: 'undo', token: r.undoToken ?? '' }), { ok: true, flash: 'ok.restored', affected: 3 })
    assert.deepEqual(callsTo(t.fake.state, 'threads.unarchive'), [{ threadId: 'root' }, { threadId: 'c2' }, { threadId: 'c1' }])
  })

  it('undo after 8 s → expired, and nothing is restored', async () => {
    const t = await setup({ rows: [makeRow('root')] })
    const r = await t.run({ type: 'archive', rootId: 'root' })
    t.timers.advance(8_001)
    const late = await t.run({ type: 'undo', token: r.ok ? (r.undoToken ?? '') : '' })
    assert.equal(!late.ok && late.code, 'expired')
    assert.equal(callsTo(t.fake.state, 'threads.unarchive').length, 0)
  })
})

describe('open (§10.8)', () => {
  it('opens without marking read; delivered 0 → three retries 1.5 s apart, stopping once delivered', async () => {
    const t = await setup()
    t.fake.state.openDelivered = [0, 0, 1]
    assert.deepEqual(await t.run({ type: 'open', threadId: 'thr_a' }), { ok: true, flash: null, delivered: 0 })
    assert.equal(callsTo(t.fake.state, 'threads.markRead').length, 0, 'open never marks read')
    t.timers.advance(1_500)
    await new Promise((resolve) => setImmediate(resolve))
    t.timers.advance(1_500)
    await new Promise((resolve) => setImmediate(resolve))
    t.timers.advance(5_000)
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(callsTo(t.fake.state, 'threads.open').length, 3)
  })
})

describe('runtime state (quiet, presenting, pin)', () => {
  it('writes kv and reports the flash', async () => {
    const t = await setup()
    const quiet = await t.run({ type: 'quiet', until: '1h' })
    assert.equal(quiet.ok && quiet.flash, 'quiet.until')
    assert.equal(t.kv.data.get('quietUntil'), new Date(NOW + 3_600_000).toISOString())
    assert.deepEqual(await t.run({ type: 'quiet', until: 'off' }), { ok: true, flash: 'quiet.off' })
    assert.equal(t.kv.data.get('quietUntil'), null)
    assert.deepEqual(await t.run({ type: 'presenting', on: true }), { ok: true, flash: 'present.on' })
    assert.equal(t.kv.data.get('presenting'), true)
    assert.deepEqual(await t.run({ type: 'pin', on: true }), { ok: true, flash: 'menu.pin' })
    assert.deepEqual(t.session.get(), { quietUntil: null, presenting: true, pinned: true })
    const search = await t.run({ type: 'search', query: 'x' })
    assert.equal(!search.ok && search.code, 'unsupported')
  })
})
