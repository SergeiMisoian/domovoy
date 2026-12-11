// The whole plugin in the SDK's fake host on contract domovoy.v1: registrations, settings (§9.1), bridge auth,
// GET /v1/snapshot, /v1/health, POST /v1/intent, the /v1/stream WebSocket (hello → snapshot → patches) and the CLI.
// The helper service is never started here (it would build and launch the real notch app).
import assert from 'node:assert/strict'
import { after, before, describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../../server.ts'
import { CONTRACT, Health, IntentResult, ServerMessage, Snapshot } from '../../src/contract/v1.ts'
import { CLI_NAME, PLUGIN_ID } from '../../src/shared/brand.ts'
import type { ThreadChangedMessage } from '../../src/shared/sdk-types.ts'
import { callsTo, fakeSdk, interactions, makeRow, until } from '../support/fixtures.ts'

const TOKEN = 'tok-123'
const auth = { headers: { 'x-bb-plugin-token': TOKEN } }

type Host = ReturnType<typeof createFakePluginHost>

let host: Host
let fake: ReturnType<typeof fakeSdk>
const subscribers: Record<string, (message: unknown) => void> = {}
let modelService: { controller: AbortController; done: Promise<void> }

before(async () => {
  const t = Date.now()
  const row = (id: string, extra: Parameters<typeof makeRow>[1] = {}) =>
    makeRow(id, { updatedAt: t - 60_000, latestAttentionAt: t - 60_000, statusChangedAt: t - 60_000, lastReadAt: t, ...extra })
  fake = fakeSdk({
    rows: [
      row('thr_run', { title: 'feat: Notch bridge', displayStatus: 'active', statusChangedAt: t - 120_000 }),
      row('thr_ask', { title: 'Нужен ответ', hasPendingInteraction: true }),
    ],
    interactions: [interactions.question('int_q', 'thr_ask')],
  })
  const sdk = fake.sdk as unknown as Record<string, unknown>
  sdk.subscribe = (args: { event: string; callback: (message: unknown) => void }) => {
    subscribers[args.event] = args.callback
    return () => {
      delete subscribers[args.event]
    }
  }
  host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: sdk as never })
  await plugin(host.bb)
  modelService = host.harness.behavior.runService('model')
  await until(() => 'thread:changed' in subscribers, 2_000, 'subscription')
})

after(async () => {
  modelService.controller.abort()
  await modelService.done
  await host.harness.lifecycle.dispose()
})

describe('registrations', () => {
  it('declares the 12 P0 settings with Russian labels (SPEC §9.1)', () => {
    const descriptors = host.harness.inspection.registrations.settingsDescriptors
    const keys = [
      'enabled', 'language', 'hotkey', 'showWork', 'signals', 'children',
      'sound', 'volume', 'doneDecayMin', 'stallMinutes', 'meters', 'debugLog',
    ]
    assert.deepEqual(Object.keys(descriptors).sort(), [...keys].sort())
    for (const key of keys) assert.match(descriptors[key]?.label ?? '', /[а-яё]/i, `${key} label is Russian`)
  })

  it('protects every bridge route with the plugin token', () => {
    const { httpRoutes, websocketRoutes, services, cli } = host.harness.inspection.registrations
    assert.deepEqual(
      httpRoutes.map((route) => `${route.method} ${route.path} ${route.auth}`).sort(),
      ['GET /v1/health token', 'GET /v1/snapshot token', 'POST /v1/intent token'],
    )
    assert.deepEqual(websocketRoutes.map((route) => `${route.path} ${route.auth}`), ['/v1/stream token'])
    assert.deepEqual(services.map((service) => service.name).sort(), ['helper', 'model'])
    assert.equal(cli?.name, CLI_NAME)
    assert.deepEqual(
      cli?.commands.map((command) => command.name).sort(),
      ['doctor', 'present', 'quiet', 'rebuild', 'restart', 'snapshot', 'status'],
    )
  })

  it('rejects invalid settings values, incl. reserved hotkeys with the RU message', async () => {
    await assert.rejects(host.harness.behavior.setSettings({ volume: 500 }))
    await assert.rejects(host.harness.behavior.setSettings({ stallMinutes: 1 }))
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'ctrl+option+space' }), /переключает раскладку/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'option+space' }), /занято/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'shift+k' }), /ctrl или cmd/)
  })
})

describe('bridge auth', () => {
  it('answers 401 without a token or with a wrong one', async () => {
    assert.equal((await host.harness.behavior.fetchHttp('GET', '/v1/snapshot')).status, 401)
    const wrong = await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', { headers: { 'x-bb-plugin-token': 'nope' } })
    assert.equal(wrong.status, 401)
    const intent = await host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      body: JSON.stringify({ type: 'open', threadId: 'thr_run' }),
      headers: { 'content-type': 'application/json' },
    })
    assert.equal(intent.status, 401)
  })

  it('closes an unauthenticated WebSocket without sending anything', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream')
    await until(() => socket.closeCalls.length > 0, 2_000, 'close')
    assert.equal(socket.closeCalls[0]?.code, 1008)
    assert.equal(socket.sent.length, 0)
  })
})

describe('GET /v1/snapshot and /v1/health', () => {
  it('returns a contract-valid snapshot built from the foundation model', async () => {
    const response = await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)
    assert.equal(response.status, 200)
    const snapshot = Snapshot.parse(await response.json())
    assert.deepEqual(snapshot.families.map((f) => [f.id, f.state, f.lane]), [
      ['thr_ask', 'needs', 'needs'],
      ['thr_run', 'running', 'working'],
    ])
    assert.deepEqual(snapshot.families[1]?.title, { tag: 'feat', text: 'Notch bridge' })
    assert.equal(snapshot.requests[0]?.kind, 'question')
    assert.equal(snapshot.requests[0]?.id, 'int_q')
    assert.deepEqual(snapshot.ears.left, { kind: 'needs', glyph: 'question', count: 1 })
    assert.deepEqual(snapshot.ears.right, { kind: 'work', count: 1, progress: null })
    assert.equal(snapshot.counts.lanes.needs, 1)
    assert.equal(snapshot.state.lang, 'ru')
    assert.equal(snapshot.state.settings.hotkey, 'ctrl+option+k')
  })

  it('reports health', async () => {
    const health = Health.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/health', auth)).json())
    assert.equal(health.ok, true)
    assert.equal(health.helper.pid, null)
  })
})

describe('POST /v1/intent', () => {
  it('validates the body', async () => {
    const bad = await host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      ...auth,
      body: JSON.stringify({ type: 'reply', threadId: 'thr_run', text: '', steer: false }),
    })
    assert.equal(bad.status, 400)
    assert.deepEqual(IntentResult.parse(await bad.json()).ok, false)
    const notJson = await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: '{' })
    assert.equal(notJson.status, 400)
    const v0 = await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify({ type: 'pong', at: 1 }) })
    assert.equal(v0.status, 400)
  })

  it('executes open and reports delivered', async () => {
    const response = await host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      ...auth,
      body: JSON.stringify({ type: 'open', threadId: 'thr_run' }),
    })
    assert.equal(response.status, 200)
    assert.deepEqual(IntentResult.parse(await response.json()), { ok: true, flash: null, delivered: 1 })
    assert.deepEqual(callsTo(fake.state, 'threads.open').at(-1), { threadId: 'thr_run', file: null })
  })

  it('answers a question through the guarded resolve', async () => {
    const response = await host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      ...auth,
      body: JSON.stringify({ type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } }),
    })
    const result = IntentResult.parse(await response.json())
    assert.deepEqual(result, { ok: true, flash: 'ok.answered' })
    const resolved = callsTo(fake.state, 'threads.interactions.resolve').at(-1) as { interactionId: string }
    assert.equal(resolved.interactionId, 'int_q')
  })

  it('unknown request → not_found; quiet → runtime state in kv', async () => {
    const missing = IntentResult.parse(
      await (await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify({ type: 'decide', requestId: 'nope', decision: 'deny' }) })).json(),
    )
    assert.equal(missing.ok ? 'ok' : missing.code, 'not_found')
    const quiet = IntentResult.parse(
      await (await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify({ type: 'quiet', until: '1h' }) })).json(),
    )
    assert.equal(quiet.ok && quiet.flash, 'quiet.until')
    await until(
      async () => Snapshot.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)).json()).ears.quiet,
      3_000,
      'quiet in snapshot',
    )
    await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify({ type: 'quiet', until: 'off' }) })
  })
})

describe('WS /v1/stream', () => {
  it('sends hello then the snapshot, then patches; answers ping, resync and a contract mismatch', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', auth)
    await until(() => socket.sent.length >= 2, 3_000, 'hello + snapshot')
    const messages = () => socket.sent.map((data) => ServerMessage.parse(JSON.parse(String(data))))
    const [hello, snapshot] = messages()
    assert.deepEqual(hello?.type === 'hello' && [hello.contract, hello.plugin], [CONTRACT, '0.1.0'])
    assert.equal(snapshot?.type, 'snapshot')

    await socket.receive(JSON.stringify({ type: 'ping', at: 4242 }))
    await until(() => messages().some((m) => m.type === 'pong' && m.at === 4242), 2_000, 'pong')
    await socket.receive(JSON.stringify({ type: 'resync', rev: 0 }))
    await until(() => messages().filter((m) => m.type === 'snapshot').length >= 2, 2_000, 'resync snapshot')
    await socket.receive(
      JSON.stringify({ type: 'hello', contract: CONTRACT, helper: 'abc', geometry: null, hotkey: { chord: 'ctrl+option+k', ok: false, error: 'taken' } }),
    )
    await until(async () => /NOT registered \(taken\)/.test((await host.harness.behavior.runCli(['status'])).stdout ?? ''), 2_000, 'hotkey in status')

    // A realtime status change turns the running thread idle + unread → done → a family patch.
    const t = Date.now()
    const runRow = fake.state.rows.get('thr_run')!
    fake.state.rows.set('thr_run', {
      ...runRow,
      status: 'idle',
      runtime: { displayStatus: 'idle', failure: null },
      statusChangedAt: t,
      latestAttentionAt: t,
      lastReadAt: null,
    })
    const message: ThreadChangedMessage = {
      id: 'thr_run',
      changes: ['status-changed'],
      metadata: {
        statusChange: {
          status: 'idle',
          runtime: { displayStatus: 'idle', failure: null },
          activity: runRow.activity,
          latestAttentionAt: t,
          statusChangedAt: t,
          updatedAt: t,
        },
      },
    }
    subscribers['thread:changed']?.(message)
    await until(
      () =>
        messages().some(
          (m) => m.type === 'patch' && m.ops.some((op) => op.op === 'family' && op.family.id === 'thr_run' && op.family.state === 'done'),
        ),
      3_000,
      'family patch',
    )
    const patches = messages().filter((m) => m.type === 'patch')
    const first = patches[0]
    assert.ok(first !== undefined && patches.every((p, i) => p.type === 'patch' && first.type === 'patch' && p.rev === first.rev + i), 'revs are consecutive')

    await host.harness.behavior.setSettings({ language: 'en' })
    await until(
      () => messages().some((m) => m.type === 'patch' && m.ops.some((op) => op.op === 'state' && op.state.lang === 'en')),
      3_000,
      'state patch',
    )
    await host.harness.behavior.setSettings({ language: 'ru' })
    await until(() => messages().some((m) => m.type === 'transient' && m.kind === 'toast'), 6_000, 'done toast')

    await socket.receive(JSON.stringify({ type: 'hello', contract: 'domovoy.v2', helper: 'x', geometry: null, hotkey: null }))
    await until(() => messages().some((m) => m.type === 'bye' && m.reason === 'contract'), 2_000, 'bye')
    await socket.close()
  })
})

describe('CLI', () => {
  it('status --json reports contract, helper, bridge and model', async () => {
    const result = await host.harness.behavior.runCli(['status', '--json'])
    assert.equal(result.exitCode, 0)
    const status = JSON.parse(result.stdout ?? '{}') as {
      contract: string
      helper: { enabled: boolean; phase: string }
      model: { threads: number; ready: boolean }
      bridge: { unauthorized: number }
    }
    assert.equal(status.contract, CONTRACT)
    assert.equal(status.helper.enabled, false)
    assert.equal(status.model.ready, true)
    assert.equal(status.model.threads, 2)
    assert.ok(status.bridge.unauthorized >= 3)
  })

  it('status, snapshot, quiet, present, restart and rebuild answer at once', async () => {
    const status = await host.harness.behavior.runCli(['status'])
    assert.match(status.stdout ?? '', /disabled/)
    const snapshot = await host.harness.behavior.runCli(['snapshot', '--limit', '1'])
    assert.equal(snapshot.exitCode, 0)
    assert.match(snapshot.stdout ?? '', /families \(ranked\)/)
    const json = await host.harness.behavior.runCli(['snapshot', '--json', '--limit', '1'])
    assert.equal(Snapshot.parse(JSON.parse(json.stdout ?? '{}')).families.length, 1)
    assert.match((await host.harness.behavior.runCli(['quiet', 'morning'])).stdout ?? '', /Тишина до/)
    assert.match((await host.harness.behavior.runCli(['quiet', 'off'])).stdout ?? '', /выключена/)
    assert.notEqual((await host.harness.behavior.runCli(['quiet', 'forever'])).exitCode, 0)
    assert.match((await host.harness.behavior.runCli(['present', 'on'])).stdout ?? '', /скрыты/)
    await host.harness.behavior.runCli(['present', 'off'])
    assert.match((await host.harness.behavior.runCli(['restart'])).stdout ?? '', /Перезапускаю/)
    assert.match((await host.harness.behavior.runCli(['rebuild'])).stdout ?? '', /Собираю/)
    const typo = await host.harness.behavior.runCli(['snapshot', '--limt', '1'])
    assert.notEqual(typo.exitCode, 0)
  })

  it('doctor checks the toolchain without building or launching anything', async () => {
    const result = await host.harness.behavior.runCli(['doctor'])
    assert.match(result.stdout ?? '', /Swift toolchain/)
    assert.match(result.stdout ?? '', /plugin token/)
    assert.match(result.stdout ?? '', /contract: domovoy\.v1/)
    assert.match(result.stdout ?? '', /selftest/)
  })
})
