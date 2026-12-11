// The whole plugin in the SDK's fake host: registrations, settings, bridge auth,
// /snapshot, /command, the /events WebSocket and the CLI. The helper service is
// never started here (it would build and launch the real notch app).
import assert from 'node:assert/strict'
import { after, before, describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../server.ts'
import { CLI_NAME, PLUGIN_ID } from '../src/brand.ts'
import type { ServerMessage, Snapshot } from '../src/contract.ts'
import type { ThreadChangedMessage } from '../src/sdk-types.ts'
import { callsTo, fakeSdk, interactions, makeRow, until } from './fixtures.ts'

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
  host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { helperEnabled: false }, sdk: sdk as never })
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
  it('declares settings with Russian labels for every client setting', () => {
    const descriptors = host.harness.inspection.registrations.settingsDescriptors
    for (const key of [
      'helperEnabled',
      'language',
      'appearance',
      'sounds',
      'volume',
      'showCompanion',
      'hoverToOpen',
      'openDoneOnHover',
      'hotkey',
      'maxRows',
      'quietHoursEnabled',
      'quietHoursFrom',
      'quietHoursTo',
      'display',
      'idleWindowHours',
    ]) {
      const descriptor = descriptors[key]
      assert.ok(descriptor, key)
      assert.match(descriptor.label, /[а-яё]/i, `${key} label is Russian`)
    }
  })

  it('protects every bridge route with the plugin token', () => {
    const { httpRoutes, websocketRoutes, services, cli } = host.harness.inspection.registrations
    assert.deepEqual(
      httpRoutes.map((route) => `${route.method} ${route.path} ${route.auth}`).sort(),
      ['GET /snapshot token', 'POST /command token'],
    )
    assert.deepEqual(websocketRoutes.map((route) => `${route.path} ${route.auth}`), ['/events token'])
    assert.deepEqual(services.map((service) => service.name).sort(), ['helper', 'model'])
    assert.equal(cli?.name, CLI_NAME)
    assert.deepEqual(cli?.commands.map((command) => command.name).sort(), ['doctor', 'rebuild', 'restart', 'snapshot', 'status'])
  })

  it('rejects invalid settings values', async () => {
    await assert.rejects(host.harness.behavior.setSettings({ maxRows: 500 }))
    await assert.rejects(host.harness.behavior.setSettings({ hotkey: 'space' }))
    await assert.rejects(host.harness.behavior.setSettings({ quietHoursFrom: '7pm' }))
  })
})

describe('bridge auth', () => {
  it('answers 401 without a token or with a wrong one', async () => {
    const none = await host.harness.behavior.fetchHttp('GET', '/snapshot')
    assert.equal(none.status, 401)
    const wrong = await host.harness.behavior.fetchHttp('GET', '/snapshot', { headers: { 'x-bb-plugin-token': 'nope' } })
    assert.equal(wrong.status, 401)
    const command = await host.harness.behavior.fetchHttp('POST', '/command', {
      body: JSON.stringify({ type: 'pong', at: 1 }),
      headers: { 'content-type': 'application/json' },
    })
    assert.equal(command.status, 401)
  })

  it('closes an unauthenticated WebSocket without sending anything', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/events')
    await until(() => socket.closeCalls.length > 0, 2_000, 'close')
    assert.equal(socket.closeCalls[0]?.code, 1008)
    assert.equal(socket.sent.length, 0)
  })
})

describe('GET /snapshot', () => {
  it('returns the snapshot with threads, interactions, counts and settings', async () => {
    const response = await host.harness.behavior.fetchHttp('GET', '/snapshot', auth)
    assert.equal(response.status, 200)
    const snapshot = (await response.json()) as Snapshot
    assert.equal(snapshot.protocol, 1)
    assert.deepEqual(snapshot.threads.map((t) => [t.id, t.state]), [
      ['thr_ask', 'needs'],
      ['thr_run', 'running'],
    ])
    assert.equal(snapshot.threads[1]?.tag, 'feat')
    assert.equal(snapshot.interactions[0]?.kind, 'question')
    assert.deepEqual(snapshot.counts, { needs: 1, error: 0, done: 0, running: 1, queued: 0 })
    assert.equal(snapshot.settings.language, 'ru')
    assert.equal(snapshot.settings.hotkey, 'ctrl+opt+space')
    assert.equal(snapshot.live, true)
  })
})

describe('POST /command', () => {
  it('validates the body', async () => {
    const bad = await host.harness.behavior.fetchHttp('POST', '/command', {
      ...auth,
      body: JSON.stringify({ type: 'reply', threadId: 'thr_run', text: '' }),
    })
    assert.equal(bad.status, 400)
    const notJson = await host.harness.behavior.fetchHttp('POST', '/command', { ...auth, body: '{' })
    assert.equal(notJson.status, 400)
  })

  it('executes a valid command', async () => {
    const response = await host.harness.behavior.fetchHttp('POST', '/command', {
      ...auth,
      body: JSON.stringify({ type: 'open', threadId: 'thr_run' }),
    })
    assert.equal(response.status, 200)
    assert.deepEqual(await response.json(), { ok: true, message: 'delivered=1' })
    assert.deepEqual(callsTo(fake.state, 'threads.open').at(-1), { threadId: 'thr_run', file: null })
  })

  it('stores set-settings through bb settings', async () => {
    const response = await host.harness.behavior.fetchHttp('POST', '/command', {
      ...auth,
      body: JSON.stringify({ type: 'set-settings', patch: { maxRows: 12 } }),
    })
    assert.equal(response.status, 200)
    const snapshot = (await (await host.harness.behavior.fetchHttp('GET', '/snapshot', auth)).json()) as Snapshot
    assert.equal(snapshot.settings.maxRows, 12)
  })
})

describe('WS /events', () => {
  it('sends the snapshot first, then deltas, settings and pings stay JSON', async () => {
    const socket = await host.harness.behavior.experimental_openWebSocket('/events', auth)
    await until(() => socket.sent.length > 0, 3_000, 'snapshot')
    const messages = () => socket.sent.map((data) => JSON.parse(String(data)) as ServerMessage)
    assert.equal(messages()[0]?.type, 'snapshot')

    // A realtime status change turns the running thread idle + unread → done.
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
      () => messages().some((m) => m.type === 'thread' && m.thread.id === 'thr_run' && m.thread.state === 'done'),
      3_000,
      'thread delta',
    )
    await until(() => messages().some((m) => m.type === 'counts' && m.counts.done === 1), 3_000, 'counts delta')

    await host.harness.behavior.setSettings({ language: 'en' })
    await until(
      () => messages().some((m) => m.type === 'settings' && m.settings.language === 'en'),
      3_000,
      'settings push',
    )
    await until(() => messages().some((m) => m.type === 'alert' && m.alert.kind === 'done'), 5_000, 'done alert')
    await socket.close()
  })
})

describe('CLI', () => {
  it('status --json reports helper, bridge and model', async () => {
    const result = await host.harness.behavior.runCli(['status', '--json'])
    assert.equal(result.exitCode, 0)
    const status = JSON.parse(result.stdout ?? '{}') as {
      helper: { enabled: boolean; phase: string }
      model: { rows: number; ready: boolean }
      bridge: { unauthorized: number }
    }
    assert.equal(status.helper.enabled, false)
    assert.equal(status.model.ready, true)
    assert.equal(status.model.rows, 2)
    assert.ok(status.bridge.unauthorized >= 3)
  })

  it('status, snapshot and restart answer at once in text form', async () => {
    const status = await host.harness.behavior.runCli(['status'])
    assert.match(status.stdout ?? '', /disabled/)
    const snapshot = await host.harness.behavior.runCli(['snapshot', '--limit', '1'])
    assert.equal(snapshot.exitCode, 0)
    assert.match(snapshot.stdout ?? '', /thread\(s\) shown/)
    const json = await host.harness.behavior.runCli(['snapshot', '--json', '--limit', '1'])
    assert.equal((JSON.parse(json.stdout ?? '{}') as Snapshot).threads.length, 1)
    const restart = await host.harness.behavior.runCli(['restart'])
    assert.match(restart.stdout ?? '', /restart requested/)
    const rebuild = await host.harness.behavior.runCli(['rebuild'])
    assert.match(rebuild.stdout ?? '', /rebuild requested/)
    const typo = await host.harness.behavior.runCli(['snapshot', '--limt', '1'])
    assert.notEqual(typo.exitCode, 0)
  })

  it('doctor checks the toolchain without building or launching anything', async () => {
    const result = await host.harness.behavior.runCli(['doctor'])
    assert.match(result.stdout ?? '', /Swift toolchain/)
    assert.match(result.stdout ?? '', /plugin token/)
    assert.match(result.stdout ?? '', /selftest/)
  })
})
