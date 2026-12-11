// Command validation (zod) and execution against a fake SDK.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { executeCommand, parseCommand, type CommandDeps } from '../src/commands.ts'
import type { Command } from '../src/contract.ts'
import type { SettingsValues } from '../src/settings.ts'
import { callsTo, fakeSdk, interactions, makeRow } from './fixtures.ts'

const valid: Command[] = [
  { type: 'open', threadId: 'thr_a' },
  { type: 'approve', threadId: 'thr_a', interactionId: 'int_cmd', decision: 'allow_once' },
  { type: 'answer', threadId: 'thr_a', interactionId: 'int_q', answers: { q1: { selected: ['prod'] } } },
  { type: 'deny-with-message', threadId: 'thr_a', interactionId: 'int_plan', message: 'Keep it smaller' },
  { type: 'reply', threadId: 'thr_a', text: 'go on', mode: 'auto' },
  { type: 'stop', threadId: 'thr_a' },
  { type: 'mark-read', threadId: 'thr_a' },
  { type: 'archive', threadId: 'thr_a' },
  { type: 'retry', threadId: 'thr_a' },
  { type: 'set-settings', patch: { language: 'en', quietHours: { enabled: true, from: '23:00', to: '07:30' } } },
  { type: 'pong', at: 123 },
]

describe('parseCommand', () => {
  it('accepts every contract command', () => {
    for (const command of valid) assert.equal(parseCommand(command).ok, true, command.type)
  })
  it('rejects malformed commands with a reason', () => {
    const bad: unknown[] = [
      null,
      'open',
      { type: 'nope' },
      { type: 'open' },
      { type: 'open', threadId: '' },
      { type: 'open', threadId: 'thr_a', extra: 1 },
      { type: 'approve', threadId: 'thr_a', interactionId: 'i', decision: 'always' },
      { type: 'reply', threadId: 'thr_a', text: '   ', mode: 'auto' },
      { type: 'reply', threadId: 'thr_a', text: 'x', mode: 'shout' },
      { type: 'answer', threadId: 'thr_a', interactionId: 'i', answers: { q1: { selected: 'prod' } } },
      { type: 'set-settings', patch: { volume: 101 } },
      { type: 'set-settings', patch: { hotkey: 'space' } },
      { type: 'set-settings', patch: { quietHours: { from: '25:00' } } },
      { type: 'set-settings', patch: { helperEnabled: false } },
      { type: 'pong', at: 'now' },
    ]
    for (const body of bad) {
      const result = parseCommand(body)
      assert.equal(result.ok, false, JSON.stringify(body))
      assert.match(!result.ok ? result.error : '', /^invalid command/)
    }
  })
})

function setup() {
  const { sdk, state } = fakeSdk({
    rows: [makeRow('thr_a')],
    interactions: [interactions.command(), interactions.question(), interactions.plan(), interactions.permission()],
  })
  const saved: Array<Partial<SettingsValues>> = []
  const pongs: number[] = []
  const deps: CommandDeps = {
    sdk,
    setSettings: async (values) => {
      saved.push(values)
    },
    onPong: (at) => pongs.push(at),
  }
  const run = async (command: Command) => {
    const parsed = parseCommand(command)
    assert.ok(parsed.ok)
    return executeCommand(parsed.command, deps)
  }
  return { state, saved, pongs, run }
}

describe('executeCommand', () => {
  it('open navigates bb and marks the thread read', async () => {
    const { state, run } = setup()
    const outcome = await run({ type: 'open', threadId: 'thr_a' })
    assert.deepEqual(outcome, { status: 200, result: { ok: true, message: 'delivered=1' } })
    assert.deepEqual(callsTo(state, 'threads.open'), [{ threadId: 'thr_a', file: null }])
    assert.deepEqual(callsTo(state, 'threads.markRead'), [{ threadId: 'thr_a' }])
  })

  it('approve resolves with the right grant', async () => {
    const { state, run } = setup()
    assert.equal((await run({ type: 'approve', threadId: 'thr_a', interactionId: 'int_cmd', decision: 'allow_for_session' })).status, 200)
    const [call] = callsTo(state, 'threads.interactions.resolve') as Array<{ resolution: { decision: string; grantedPermissions: unknown } }>
    assert.equal(call?.resolution.decision, 'allow_for_session')
    assert.ok(call?.resolution.grantedPermissions)
  })

  it('approve refuses a decision bb does not offer', async () => {
    const { run } = setup()
    const outcome = await run({ type: 'approve', threadId: 'thr_a', interactionId: 'int_plan', decision: 'allow_for_session' })
    assert.equal(outcome.status, 400)
  })

  it('approve on a missing or foreign interaction fails', async () => {
    const { run } = setup()
    assert.equal((await run({ type: 'approve', threadId: 'thr_a', interactionId: 'int_missing', decision: 'deny' })).status, 404)
    assert.equal((await run({ type: 'approve', threadId: 'thr_b', interactionId: 'int_cmd', decision: 'deny' })).status, 404)
  })

  it('answer validates against the questions and resolves user_answer', async () => {
    const { state, run } = setup()
    const bad = await run({ type: 'answer', threadId: 'thr_a', interactionId: 'int_q', answers: { q1: { selected: ['qa'] } } })
    assert.equal(bad.status, 400)
    const good = await run({
      type: 'answer',
      threadId: 'thr_a',
      interactionId: 'int_q',
      answers: { q1: { selected: [], freeText: ' local ' } },
    })
    assert.equal(good.status, 200)
    const [call] = callsTo(state, 'threads.interactions.resolve') as Array<{ resolution: unknown }>
    assert.deepEqual(call?.resolution, { kind: 'user_answer', answers: { q1: { selected: [], freeText: 'local' } } })
    const notQuestion = await run({ type: 'answer', threadId: 'thr_a', interactionId: 'int_cmd', answers: {} })
    assert.equal(notQuestion.status, 400)
  })

  it('deny-with-message denies, then sends the text', async () => {
    const { state, run } = setup()
    const outcome = await run({ type: 'deny-with-message', threadId: 'thr_a', interactionId: 'int_plan', message: 'Smaller please' })
    assert.equal(outcome.status, 200)
    const order = state.calls.map((call) => call.path).filter((path) => path.endsWith('resolve') || path.endsWith('send'))
    assert.deepEqual(order, ['threads.interactions.resolve', 'threads.send'])
    assert.deepEqual(callsTo(state, 'threads.send'), [
      { threadId: 'thr_a', mode: 'auto', input: [{ type: 'text', text: 'Smaller please', mentions: [] }] },
    ])
  })

  it('reply maps modes onto bb send modes', async () => {
    const { state, run } = setup()
    await run({ type: 'reply', threadId: 'thr_a', text: 'a', mode: 'auto' })
    await run({ type: 'reply', threadId: 'thr_a', text: 'b', mode: 'steer' })
    await run({ type: 'reply', threadId: 'thr_a', text: 'c', mode: 'queue' })
    assert.deepEqual(
      (callsTo(state, 'threads.send') as Array<{ mode: string }>).map((call) => call.mode),
      ['auto', 'steer-if-active', 'queue-if-active'],
    )
  })

  it('stop, mark-read, archive and retry call bb', async () => {
    const { state, run } = setup()
    assert.equal((await run({ type: 'stop', threadId: 'thr_a' })).status, 200)
    assert.equal((await run({ type: 'mark-read', threadId: 'thr_a' })).status, 200)
    assert.equal((await run({ type: 'archive', threadId: 'thr_a' })).status, 200)
    assert.equal((await run({ type: 'retry', threadId: 'thr_a' })).status, 200)
    for (const path of ['threads.stop', 'threads.markRead', 'threads.archive', 'threads.retry']) {
      assert.deepEqual(callsTo(state, path), [{ threadId: 'thr_a' }], path)
    }
  })

  it('a bb refusal becomes ok:false with 409', async () => {
    const { sdk } = fakeSdk()
    ;(sdk.threads as unknown as { retry: () => Promise<never> }).retry = async () => {
      throw new Error('no failed turn to retry')
    }
    const parsed = parseCommand({ type: 'retry', threadId: 'thr_a' })
    assert.ok(parsed.ok)
    const outcome = await executeCommand(parsed.command, { sdk, setSettings: async () => undefined, onPong: () => undefined })
    assert.deepEqual(outcome, { status: 409, result: { ok: false, error: 'no failed turn to retry' } })
  })

  it('set-settings maps the patch onto flat bb settings', async () => {
    const { saved, run } = setup()
    await run({ type: 'set-settings', patch: { language: 'en', volume: 10, quietHours: { enabled: true, from: '23:00', to: '07:30' } } })
    assert.deepEqual(saved, [
      { language: 'en', volume: 10, quietHoursEnabled: true, quietHoursFrom: '23:00', quietHoursTo: '07:30' },
    ])
  })

  it('pong records the heartbeat', async () => {
    const { pongs, run } = setup()
    await run({ type: 'pong', at: 42 })
    assert.deepEqual(pongs, [42])
  })
})
