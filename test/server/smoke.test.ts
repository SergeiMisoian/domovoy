// Integration smoke: the DEFAULT plugin export (WP-1's real model behind the seam) in the fake host. Assertions stay
// at the seam level — the model's own rules are tested in test/model/**.
import assert from 'node:assert/strict'
import { after, before, describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../../server.ts'
import { CONTRACT, IntentResult, ServerMessage, Snapshot } from '../../src/contract/v1.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { callsTo, interactions, makeRow, until } from '../support/fixtures.ts'
import { extendedSdk } from './support.ts'

const auth = { headers: { 'x-bb-plugin-token': 'tok-123' } }
let host: ReturnType<typeof createFakePluginHost>
let modelService: { controller: AbortController; done: Promise<void> }
let fake: ReturnType<typeof extendedSdk>

before(async () => {
  const t = Date.now()
  fake = extendedSdk({
    rows: [
      makeRow('thr_run', { title: 'feat: Notch bridge', displayStatus: 'active', updatedAt: t - 60_000, statusChangedAt: t - 120_000, latestAttentionAt: t - 60_000, lastReadAt: t }),
      makeRow('thr_ask', { title: 'Нужен ответ', hasPendingInteraction: true, updatedAt: t - 60_000, latestAttentionAt: t - 60_000, lastReadAt: t }),
    ],
    interactions: [interactions.question('int_q', 'thr_ask'), interactions.codexQuestion('int_async', 'thr_ask')],
  })
  const sdk = fake.sdk as unknown as Record<string, unknown>
  sdk.subscribe = () => () => undefined
  host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: sdk as never })
  await plugin(host.bb)
  modelService = host.harness.behavior.runService('model')
})

after(async () => {
  modelService.controller.abort()
  await modelService.done
  await host.harness.lifecycle.dispose()
})

describe('default export (real model)', () => {
  it('serves a contract-valid snapshot and streams hello → snapshot', async () => {
    const snapshot = Snapshot.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)).json())
    assert.equal(snapshot.state.settings.hotkey, 'ctrl+option+k')
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', auth)
    await until(() => socket.sent.length >= 2, 6_000, 'hello + snapshot')
    const [hello, snap] = socket.sent.map((data) => ServerMessage.parse(JSON.parse(String(data))))
    assert.equal(hello?.type === 'hello' && hello.contract, CONTRACT)
    assert.equal(snap?.type, 'snapshot')
    await socket.close()
  })

  it('answers a real request end to end: snapshot request → POST /v1/intent → guarded resolve in bb', async () => {
    await until(async () => {
      const snap = Snapshot.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)).json())
      return snap.requests.some((r) => r.id === 'int_q')
    }, 6_000, 'the model lists the pending question')
    const post = async (body: unknown) =>
      IntentResult.parse(await (await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify(body) })).json())
    assert.deepEqual(await post({ type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } }), { ok: true, flash: 'ok.answered' })
    assert.deepEqual(callsTo(fake.state, 'threads.interactions.resolve').at(-1), {
      threadId: 'thr_ask',
      interactionId: 'int_q',
      resolution: { kind: 'user_answer', answers: { q1: { selected: ['prod'] } } },
    })
    const again = await post({ type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } })
    assert.equal(!again.ok && again.code, 'already_resolved', 'no double resolve (P0-32)')
  })

  it('shows all three Codex choices and sends the clicked option to the provider exactly once', async () => {
    const snapshot = async () => Snapshot.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)).json())
    await until(async () => (await snapshot()).requests.some((r) => r.id === 'int_async'), 6_000, 'pending Codex question')
    const request = (await snapshot()).requests.find((r) => r.id === 'int_async')
    assert.equal(request?.kind, 'question')
    const [question] = request.question.questions
    assert.ok(question)
    assert.equal(question.prompt, 'Что видно под островком?')
    assert.equal(question.multiSelect, false)
    assert.equal(question.allowFreeText, true)
    assert.deepEqual(question.options.map((o) => o.label), ['3 кнопки', 'Ответить', 'Ничего'])
    const answers = { [question.id]: { selected: [question.options[1]?.value] } }
    const body = JSON.stringify({ type: 'answer', requestId: request.id, answers })
    const click = async () => IntentResult.parse(await (await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body })).json())
    assert.deepEqual(await click(), { ok: true, flash: 'ok.answered' })
    const again = await click()
    assert.equal(!again.ok && again.code, 'already_resolved')
    assert.deepEqual(callsTo(fake.state, 'threads.interactions.respond'), [{
      threadId: 'thr_ask', interactionId: 'int_async', value: { answers: { 'question-1': { selected: ['option-2'] } } },
    }])
  })

  it('the installed entry point can show a demo and return to the primary model', async () => {
    const { behavior } = host.harness
    const snapshot = async () => Snapshot.parse(await (await behavior.fetchHttp('GET', '/v1/snapshot', auth)).json())
    const demo = await behavior.runCli(['demo', 'question'])
    assert.equal(demo.exitCode, 0)
    await until(async () => (await snapshot()).families.some((f) => /^thr_demo_.+_thr_deploy$/.test(f.id)), 6_000, 'demo question')
    assert.equal((await behavior.runCli(['demo', 'off'])).exitCode, 0)
    const restored = await snapshot()
    assert.ok(restored.families.some((f) => f.id === 'thr_run'))
    assert.ok(!restored.families.some((f) => /^thr_demo_.+_thr_deploy$/.test(f.id)))
  })
})
