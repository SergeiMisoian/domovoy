// The whole plugin in the SDK's fake host, wired to a stub model behind the WP-1 seam (deterministic): registrations,
// settings (§9.1), token routes, intents → SDK, the stream, the usage service, the helper service with the helper
// off (it never builds or launches the real notch app here), the CLI (every handler < 2 s) and teardown.
import assert from 'node:assert/strict'
import { after, before, describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { createDomovoyPlugin } from '../../server.ts'
import { CONTRACT, Health, IntentResult, ServerMessage, Snapshot } from '../../src/contract/v1.ts'
import { CLI_NAME, PLUGIN_ID } from '../../src/shared/brand.ts'
import { callsTo, interactions, makeRow, until } from '../support/fixtures.ts'
import { extendedSdk, stubModel, type StubModel } from './support.ts'

const TOKEN = 'tok-123'
const auth = { headers: { 'x-bb-plugin-token': TOKEN } }
type Host = ReturnType<typeof createFakePluginHost>

let host: Host
let fake: ReturnType<typeof extendedSdk>
let model: StubModel
const services: Array<{ controller: AbortController; done: Promise<void> }> = []

before(async () => {
  fake = extendedSdk({ rows: [makeRow('thr_a', { lastReadAt: null })], interactions: [interactions.question('int_q', 'thr_a')] })
  fake.state.usage = {
    machines: [
      {
        id: 'm',
        displayName: 'Mac',
        status: 'connected',
        error: null,
        providers: [
          {
            providerId: 'codex',
            displayName: 'Codex',
            usage: { status: 'ok', windows: [{ label: 'Weekly limit', usedPercent: 87, resetsAt: null, cost: null }], observedAt: 1 },
          },
        ],
      },
    ],
  }
  fake.state.plugins = [
    { id: 'domovoy', enabled: true },
    { id: 'island', enabled: true },
    { id: 'push-notifications', enabled: true },
  ]
  model = stubModel()
  model.requests.set('int_q', { ...model.snapshot().requests[0]!, id: 'int_q', threadId: 'thr_a' })
  host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: fake.sdk as never })
  await createDomovoyPlugin({ createModel: () => model })(host.bb)
})

after(async () => {
  for (const s of services) s.controller.abort()
  await Promise.all(services.map((s) => s.done))
  await host.harness.lifecycle.dispose()
})

describe('registrations', () => {
  it('declares the 12 P0 settings with Russian labels and English descriptions (SPEC §9.1)', () => {
    const descriptors = host.harness.inspection.registrations.settingsDescriptors
    const keys = ['enabled', 'language', 'hotkey', 'showWork', 'signals', 'children', 'sound', 'volume', 'doneDecayMin', 'stallMinutes', 'meters', 'debugLog']
    assert.deepEqual(Object.keys(descriptors).sort(), [...keys].sort())
    for (const key of keys) {
      assert.match(descriptors[key]?.label ?? '', /[а-яё]/i, `${key} label is Russian`)
      assert.match(descriptors[key]?.description ?? '', /[A-Za-z]/, `${key} carries the EN label`)
    }
    assert.equal(descriptors.enabled?.label, 'Показывать Домового в чёлке')
    assert.equal(descriptors.hotkey?.default, 'ctrl+option+k')
  })

  it('protects every bridge route with the plugin token; three services; the CLI', () => {
    const { httpRoutes, websocketRoutes, services: registered, cli } = host.harness.inspection.registrations
    assert.deepEqual(
      httpRoutes.map((route) => `${route.method} ${route.path} ${route.auth}`).sort(),
      ['GET /v1/health token', 'GET /v1/snapshot token', 'POST /v1/conversation token', 'POST /v1/hand token', 'POST /v1/intent token'],
    )
    assert.deepEqual(websocketRoutes.map((route) => `${route.path} ${route.auth}`), ['/v1/stream token'])
    assert.deepEqual(registered.map((service) => service.name).sort(), ['helper', 'model', 'usage'])
    assert.equal(cli?.name, CLI_NAME)
    assert.deepEqual(
      cli?.commands.map((command) => command.name).sort(),
      ['demo', 'doctor', 'logs', 'present', 'quiet', 'rebuild', 'restart', 'snapshot', 'status'],
    )
  })

  it('rejects invalid settings, incl. reserved hotkeys with the RU message (P0-25)', async () => {
    await assert.rejects(host.harness.behavior.setSettings({ volume: 500 }))
    await assert.rejects(host.harness.behavior.setSettings({ stallMinutes: 1 }))
    await assert.rejects(host.harness.behavior.setSettings({ doneDecayMin: 241 }))
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'ctrl+option+space' }), /ctrl\+option\+space переключает раскладку — выберите другое/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'ctrl+space' }), /переключает раскладку/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'option+space' }), /option\+space занято — выберите другое/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'shift+k' }), /ctrl или cmd/)
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'ctrl+option+kk' }), /Формат/)
    await host.harness.behavior.setSettings({ hotkey: 'cmd+shift+j' })
    assert.equal(model.seen.configs.at(-1)?.helper.hotkey, 'shift+cmd+j')
    await host.harness.behavior.setSettings({ hotkey: null })
  })
})

describe('token routes', () => {
  it('answers 401 without a token or with a wrong one', async () => {
    assert.equal((await host.harness.behavior.fetchHttp('GET', '/v1/snapshot')).status, 401)
    assert.equal((await host.harness.behavior.fetchHttp('GET', '/v1/health', { headers: { 'x-bb-plugin-token': 'nope' } })).status, 401)
    const intent = await host.harness.behavior.fetchHttp('POST', '/v1/intent', { body: JSON.stringify({ type: 'open', threadId: 'thr_a' }) })
    assert.equal(intent.status, 401)
    assert.equal((await host.harness.behavior.fetchHttp('POST', '/v1/hand', { body: '{}' })).status, 401)
    assert.equal((await host.harness.behavior.fetchHttp('POST', '/v1/conversation', { body: '{}' })).status, 401)
  })

  it('protects the conversation route when disconnected, without echoing or caching content', async () => {
    const post = (body: string) => host.harness.behavior.fetchHttp('POST', '/v1/conversation', { ...auth, body })
    assert.equal((await post('{}')).status, 400)
    assert.equal((await post(' '.repeat(8193) + '{"threadId":"t"}')).status, 400)
    const disabled = await post('{"threadId":"t"}')
    assert.equal(disabled.headers.get('cache-control'), 'no-store')
    assert.deepEqual(await disabled.json(), { ok: false, threadId: 't', messages: [] })
    const reply = await host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      ...auth, body: JSON.stringify({ type: 'reply', threadId: 't', text: 'private', steer: false }),
    })
    assert.deepEqual(await reply.json(), { ok: false, code: 'offline' })
  })

  it('protects the hand independently of snapshot traffic and rejects invalid input without echoing it', async () => {
    const post = (body: string) => host.harness.behavior.fetchHttp('POST', '/v1/hand', { ...auth, body })
    const malformed = await post('{"op": "start", "private": ')
    assert.equal(malformed.status, 400)
    assert.deepEqual(await malformed.json(), { ok: false, code: 'invalid' })
    const disabled = await post('{"op":"projects"}')
    assert.equal(disabled.headers.get('cache-control'), 'no-store')
    assert.deepEqual(await disabled.json(), { ok: false, code: 'disabled' })
  })

  it('serves the snapshot and health', async () => {
    const snapshot = Snapshot.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/snapshot', auth)).json())
    assert.equal(snapshot.rev, model.rev)
    const health = Health.parse(await (await host.harness.behavior.fetchHttp('GET', '/v1/health', auth)).json())
    assert.deepEqual(health, { ok: true, rev: model.rev, helper: { pid: null, uptimeMs: null, contract: null } })
  })

  it('executes intents against bb: answer through the guarded resolve; quiet into kv and the model', async () => {
    const post = async (body: unknown) =>
      IntentResult.parse(await (await host.harness.behavior.fetchHttp('POST', '/v1/intent', { ...auth, body: JSON.stringify(body) })).json())
    assert.deepEqual(await post({ type: 'answer', requestId: 'int_q', answers: { q1: { selected: ['prod'] } } }), { ok: true, flash: 'ok.answered' })
    assert.deepEqual(callsTo(fake.state, 'threads.interactions.get').at(-1), { threadId: 'thr_a', interactionId: 'int_q' })
    const quiet = await post({ type: 'quiet', until: '1h' })
    assert.equal(quiet.ok && quiet.flash, 'quiet.until')
    assert.notEqual(model.seen.sessions.at(-1)?.quietUntil, null)
    await post({ type: 'quiet', until: 'off' })
    assert.equal(model.seen.sessions.at(-1)?.quietUntil, null)
    const read = await post({ type: 'markRead', threadIds: ['thr_a'] })
    assert.ok(read.ok && read.undoToken)
    assert.deepEqual(await post({ type: 'undo', token: read.ok ? read.undoToken : '' }), { ok: true, flash: 'ok.restored', affected: 1 })
    const hotkey = await post({ type: 'setSetting', key: 'hotkey', value: 'ctrl+space' })
    assert.equal(!hotkey.ok && hotkey.message, 'ctrl+space переключает раскладку — выберите другое')
  })
})

describe('stream + services', () => {
  it('hello → snapshot → model patches; the usage service hands meters to the model; turn.failed with limits polls again', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', auth)
    await until(() => socket.sent.length >= 2, 3_000, 'hello + snapshot')
    const messages = () => socket.sent.map((data) => ServerMessage.parse(JSON.parse(String(data))))
    const [hello, snapshot] = messages()
    assert.deepEqual(hello?.type === 'hello' && [hello.contract, hello.plugin], [CONTRACT, '0.1.0'])
    assert.equal(snapshot?.type, 'snapshot')
    model.emitPatch({ type: 'patch', rev: model.rev + 1, ops: [{ op: 'familyRemove', id: 'x' }] })
    assert.equal(messages().at(-1)?.type, 'patch')

    services.push(host.harness.behavior.runService('usage'))
    await until(() => model.seen.usage.some((u) => u?.[0]?.usedPercent === 87), 3_000, 'meters reach the model')
    assert.deepEqual(model.seen.usage.at(-1)?.[0], {
      provider: 'codex',
      providerName: 'Codex',
      window: 'Weekly limit',
      windowKey: 'week',
      usedPercent: 87,
      resetsAt: null,
      observedAt: 1,
    })
    const polls = callsTo(fake.state, 'plugins.callRpc').length
    await host.harness.behavior.emitThreadEvent('turn.failed', {
      threadId: 'thr_a',
      requestId: 'r',
      turnId: null,
      errorInfo: null,
      inputAccepted: false,
      rateLimits: { limits: [] } as never,
      attemptNumber: 1,
      originPluginId: null,
    })
    assert.equal(callsTo(fake.state, 'plugins.callRpc').length, polls, 'a rate-limit poll waits a minute after the last one')
    assert.ok(
      (callsTo(fake.state, 'plugins.callRpc') as Array<{ input: { force: boolean } }>).every((c) => c.input.force === false),
      'never force:true',
    )

    await host.harness.behavior.setSettings({ meters: false })
    await until(() => model.seen.usage.at(-1) === null, 2_000, 'meters hidden')
    assert.equal(model.seen.configs.at(-1)?.meters, false)
    await host.harness.behavior.setSettings({ meters: true })
  })

  it('the helper service with the helper off parks without building and stops within the 5 s budget', async () => {
    const service = host.harness.behavior.runService('helper')
    await until(async () => JSON.parse((await host.harness.behavior.runCli(['status', '--json'])).stdout ?? '{}').helper?.phase === 'disabled', 3_000, 'disabled')
    const started = Date.now()
    service.controller.abort()
    await service.done
    assert.ok(Date.now() - started < 5_000)
  })
})

describe('CLI (every handler < 2 s, P0-22)', () => {
  const timed = async (argv: string[]) => {
    const started = Date.now()
    const result = await host.harness.behavior.runCli(argv)
    const ms = Date.now() - started
    assert.ok(ms < 2_000, `bb ${CLI_NAME} ${argv.join(' ')} took ${ms} ms`)
    return result
  }

  it('status (text and JSON with P0-24 counters)', async () => {
    const text = await timed(['status'])
    assert.equal(text.exitCode, 0)
    assert.match(text.stdout ?? '', /выключен/)
    assert.match(text.stdout ?? '', /контракт: domovoy\.v1/)
    const json = JSON.parse((await timed(['status', '--json'])).stdout ?? '{}') as Record<string, Record<string, unknown>>
    assert.equal(json.contract as unknown as string, CONTRACT)
    assert.equal(json.helper?.enabled, false)
    for (const key of ['eventsPerSec', 'detailReadsPerSec', 'detailReadsQueued', 'detailReadsDropped', 'patchesPerSec']) assert.ok(key in (json.model ?? {}), key)
    for (const key of ['sockets', 'wirePatchesPerSec', 'intents', 'unauthorized']) assert.ok(key in (json.bridge ?? {}), key)
    assert.ok('availability' in (json.usage ?? {}))
  })

  it('snapshot, quiet, present, restart, rebuild, logs, demo answer at once', async () => {
    const snapshot = await timed(['snapshot', '--limit', '1'])
    assert.match(snapshot.stdout ?? '', /families \(ranked\)/)
    assert.equal(Snapshot.parse(JSON.parse((await timed(['snapshot', '--json', '--limit', '1'])).stdout ?? '{}')).families.length, 1)
    assert.match((await timed(['quiet', 'morning'])).stdout ?? '', /^Тишина до 09:00$/)
    assert.match((await timed(['quiet', 'off'])).stdout ?? '', /Тишина выключена/)
    assert.notEqual((await timed(['quiet', 'forever'])).exitCode, 0)
    assert.match((await timed(['present', 'on'])).stdout ?? '', /Режим показа: тексты скрыты/)
    assert.equal(model.seen.sessions.at(-1)?.presenting, true)
    await timed(['present', 'off'])
    assert.match((await timed(['restart'])).stdout ?? '', /Перезапускаю помощника/)
    assert.match((await timed(['rebuild'])).stdout ?? '', /^Собираю помощника… журнал: .*build-.*\.log$/)
    assert.match((await timed(['logs', '-n', '5'])).stdout ?? '', /Строк помощника пока нет|lifecycle|\w/)
    assert.notEqual((await timed(['logs', '--build'])).exitCode, 0)
    assert.match((await timed(['demo', 'question'])).stdout ?? '', /не подключены/)
    assert.notEqual((await timed(['snapshot', '--limt', '1'])).exitCode, 0)
  })

  it('doctor checks without building or launching anything, recommends island / banner changes, changes nothing', async () => {
    const before = fake.state.calls.length
    const result = await timed(['doctor'])
    const out = result.stdout ?? ''
    assert.match(out, /Command Line Tools \/ Swift/)
    assert.match(out, /токен плагина/)
    assert.match(out, /контракт: domovoy\.v1/)
    assert.match(out, /provider-usage-local/)
    assert.match(out, /island тоже рисует в чёлке.*bb plugin disable island/)
    assert.match(out, /Уведомления bb дублируют Домового/)
    assert.match(out, /Доктор только советует/)
    const writes = fake.state.calls.slice(before).filter((c) => !/list|get|version|token|callRpc/.test(c.path))
    assert.deepEqual(writes, [])
  })

  it('speaks English when the language setting is en', async () => {
    await host.harness.behavior.setSettings({ language: 'en' })
    assert.match((await timed(['restart'])).stdout ?? '', /Restarting the helper/)
    assert.match((await timed(['status'])).stdout ?? '', /contract: domovoy\.v1/)
    await host.harness.behavior.setSettings({ language: 'ru' })
  })
})

describe('teardown', () => {
  it('dispose closes the stream with 1012 and disposes the model', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', auth)
    await until(() => socket.sent.length >= 2, 2_000, 'hello + snapshot')
    for (const s of services.splice(0)) s.controller.abort()
    await host.harness.lifecycle.dispose()
    assert.equal(socket.closeCalls.at(-1)?.code, 1012)
    assert.equal(model.disposed, true)
  })
})
