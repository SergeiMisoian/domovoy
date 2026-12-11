// P0-19 undo, P0-32 answer races, and the server halves of P0-06 / P0-07 — intents through POST /v1/intent into the
// fake bb, checking the exact SDK calls.
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { ask, results } from '../../src/demo/payloads.ts'
import { S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

type Args = Record<string, unknown>

describe('P0-19 undo', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot()
    await e2e.fake.spawn({ id: 'thr_done', title: 'feat: Готовая фича', status: 'active' })
    await e2e.fake.finish('thr_done', results.pr)
    await e2e.fake.spawn({ id: 'thr_tree', title: 'research: Дерево', status: 'active' })
    for (const kid of ['thr_tree_c1', 'thr_tree_c2', 'thr_tree_c3']) {
      await e2e.fake.spawn({ id: kid, title: kid, parent: 'thr_tree', status: 'active', createdAgoMs: 0 })
      await e2e.fake.finish(kid, results.short)
    }
    await e2e.fake.finish('thr_tree', results.research)
    await e2e.advance(30 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-19', '`e` (markRead) is undone with ⌘Z within 8 s → markUnread', async ({ note }) => {
    const result = await e2e.intent({ type: 'markRead', threadIds: ['thr_done'] })
    note(`markRead → ${JSON.stringify(result)}`)
    assert.ok(result.ok, 'mark read ok')
    assert.equal(result.flash, 'ok.read')
    assert.ok(result.undoToken, 'an undo token')
    assert.deepEqual(e2e.fake.callsTo('threads.markRead').map((a) => (a as Args).threadId), ['thr_done'])
    await e2e.advance(3 * S)
    const undone = await e2e.intent({ type: 'undo', token: result.undoToken! })
    note(`undo after 3 s → ${JSON.stringify(undone)}`)
    assert.ok(undone.ok, 'undo ok')
    assert.deepEqual(e2e.fake.callsTo('threads.markUnread').map((a) => (a as Args).threadId), ['thr_done'])
  })

  criterion('P0-19', '`⇧E` archives the cascade (count shown) and ⌘Z unarchives every archived id', async ({ note }) => {
    const result = await e2e.intent({ type: 'archive', rootId: 'thr_tree' })
    note(`archive → ${JSON.stringify(result)}`)
    assert.ok(result.ok, 'archive ok')
    assert.equal(result.flash, 'ok.archived')
    assert.equal(result.args?.n ?? String(result.affected), '4', 'the cascade count (root + 3 children)')
    assert.ok(e2e.fake.callsTo('threads.experimental_listCascade').length >= 1, 'cascade preview before archiving')
    assert.ok(result.undoToken)
    await e2e.advance(5 * S)
    const undone = await e2e.intent({ type: 'undo', token: result.undoToken! })
    assert.ok(undone.ok)
    const restored = e2e.fake.callsTo('threads.unarchive').map((a) => (a as Args).threadId).sort()
    note(`unarchived: ${restored.join(', ')}`)
    assert.deepEqual(restored, ['thr_tree', 'thr_tree_c1', 'thr_tree_c2', 'thr_tree_c3'])
  })

  criterion('P0-19', 'an undo token expires after 8 s', async ({ note }) => {
    await e2e.fake.spawn({ id: 'thr_late', title: 'fix: Поздно', status: 'active' })
    await e2e.fake.finish('thr_late', results.short)
    await e2e.advance(5 * S)
    const result = await e2e.intent({ type: 'markRead', threadIds: ['thr_late'] })
    assert.ok(result.ok && result.undoToken)
    const before = e2e.fake.callsTo('threads.markUnread').length
    await e2e.advance(9 * S)
    const late = await e2e.intent({ type: 'undo', token: result.undoToken })
    note(`undo after 9 s → ${JSON.stringify(late)}`)
    assert.equal(late.ok, false)
    assert.equal(e2e.fake.callsTo('threads.markUnread').length, before, 'nothing undone')
  })
})

describe('P0-32 answer races; P0-06 / P0-07 server half', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot()
    for (const id of ['thr_race', 'thr_twice', 'thr_cmd', 'thr_push', 'thr_plan', 'thr_reason', 'thr_old']) {
      await e2e.fake.spawn({ id, title: `ops: ${id}`, status: 'active' })
    }
    await e2e.fake.ask('thr_race', ask.question(), { id: 'int_race' })
    await e2e.fake.ask('thr_twice', ask.question(), { id: 'int_twice' })
    await e2e.fake.ask('thr_cmd', ask.command('npm test', undefined, ['allow_once', 'deny']), { id: 'int_cmd' })
    await e2e.fake.ask('thr_push', ask.command('git push --force origin main'), { id: 'int_push' })
    await e2e.fake.ask('thr_plan', ask.plan(7), { id: 'int_plan' })
    await e2e.fake.ask('thr_reason', ask.command('rm -rf build'), { id: 'int_reason' })
    await e2e.fake.ask('thr_old', ask.question(), { id: 'int_old', expiresInMs: 2 * S })
    await e2e.advance(5 * S)
  })
  after(async () => {
    await e2e.close()
  })

  const resolvesOf = (id: string) => e2e.fake.callsTo('threads.interactions.resolve').filter((a) => (a as Args).interactionId === id)

  criterion('P0-32', 'answered in bb while the card is open → «Запрос уже решён в bb», no resolve', async ({ note }) => {
    await e2e.fake.resolveInBb('int_race', { kind: 'user_answer', answers: { q1: { selected: ['prod'] } } })
    const result = await e2e.intent({ type: 'answer', requestId: 'int_race', answers: { q1: { selected: ['staging'] } } })
    note(`answer after bb resolved it → ${JSON.stringify(result)}`)
    assert.deepEqual(result.ok ? 'ok' : result.code, 'already_resolved')
    assert.equal(resolvesOf('int_race').length, 0, 'no resolve call')
  })

  criterion('P0-32', 'two submits at once → one resolve, the other already_resolved', async ({ note }) => {
    const answer = { type: 'answer' as const, requestId: 'int_twice', answers: { q1: { selected: ['staging'] } } }
    const [a, b] = await Promise.all([e2e.intent(answer), e2e.intent(answer)])
    note(`results: ${JSON.stringify(a)} / ${JSON.stringify(b)}; resolve calls: ${resolvesOf('int_twice').length}`)
    assert.equal([a, b].filter((r) => r.ok).length, 1, 'exactly one succeeds')
    assert.equal([a, b].filter((r) => !r.ok && r.code === 'already_resolved').length, 1)
    assert.equal(resolvesOf('int_twice').length, 1, 'no double resolve')
  })

  criterion('P0-32', 'an expired request → «Запрос истёк»', async () => {
    const result = await e2e.intent({ type: 'answer', requestId: 'int_old', answers: { q1: { selected: ['staging'] } } })
    assert.deepEqual(result.ok ? 'ok' : result.code, 'expired')
    assert.equal(resolvesOf('int_old').length, 0)
  })

  criterion('P0-06', 'only offered decisions; allow once sends no grants for a command', async ({ note }) => {
    const session = await e2e.intent({ type: 'decide', requestId: 'int_cmd', decision: 'allow_for_session' })
    note(`allow_for_session when not offered → ${JSON.stringify(session)}`)
    assert.equal(session.ok, false, 'a decision bb did not offer is refused')
    assert.equal(resolvesOf('int_cmd').length, 0)
    const once = await e2e.intent({ type: 'decide', requestId: 'int_cmd', decision: 'allow_once' })
    assert.ok(once.ok)
    assert.equal(once.flash, 'ok.allowed')
    const call = resolvesOf('int_cmd')[0] as { resolution: Args }
    assert.deepEqual(call.resolution, { decision: 'allow_once', grantedPermissions: null })
  })

  criterion('P0-06', 'the force push is flagged dangerous for the helper (hold, no inline Allow)', async ({ note }) => {
    const snap = await e2e.snapshotNow()
    const push = snap.requests.find((r) => r.id === 'int_push')
    assert.ok(push && push.kind === 'approval')
    note(`danger: ${push.approval.danger}`)
    assert.equal(push.approval.danger, 'forcePush')
    const rm = snap.requests.find((r) => r.id === 'int_reason')
    assert.ok(rm && rm.kind === 'approval' && rm.approval.danger === 'rm')
  })

  criterion('P0-06', 'deny with a reason = deny + send', async ({ note }) => {
    const result = await e2e.intent({ type: 'denyWithReason', requestId: 'int_reason', text: 'Не удаляй build, он нужен' })
    note(`→ ${JSON.stringify(result)}`)
    assert.ok(result.ok)
    assert.deepEqual((resolvesOf('int_reason')[0] as { resolution: Args }).resolution, { decision: 'deny' })
    const send = e2e.fake.callsTo('threads.send').find((a) => (a as Args).threadId === 'thr_reason') as Args | undefined
    assert.ok(send, 'the reason is sent')
    assert.equal(send.mode, 'auto')
    assert.deepEqual(send.input, [{ type: 'text', text: 'Не удаляй build, он нужен', mentions: [] }])
  })

  criterion('P0-07', 'plan: y approves (allow_once); ⇧N + text → deny + send', async ({ note }) => {
    await e2e.fake.spawn({ id: 'thr_plan2', title: 'feat: План 2', status: 'active' })
    await e2e.fake.ask('thr_plan2', ask.plan(3), { id: 'int_plan2' })
    await e2e.advance(3 * S)
    const approved = await e2e.intent({ type: 'decide', requestId: 'int_plan', decision: 'allow_once' })
    assert.ok(approved.ok)
    assert.equal(approved.flash, 'ok.planApproved')
    const revised = await e2e.intent({ type: 'revisePlan', requestId: 'int_plan2', text: 'Сначала тесты' })
    note(`revise → ${JSON.stringify(revised)}`)
    assert.ok(revised.ok)
    assert.equal(revised.flash, 'ok.planRevised')
    assert.deepEqual((resolvesOf('int_plan2')[0] as { resolution: Args }).resolution, { decision: 'deny' })
    assert.ok(e2e.fake.callsTo('threads.send').some((a) => (a as Args).threadId === 'thr_plan2' && (a as Args).mode === 'auto'))
  })
})
