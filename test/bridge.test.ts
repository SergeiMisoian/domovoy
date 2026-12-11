// Bridge in isolation: token check (incl. rotation), per-thread coalescing on the socket,
// pings, and alert ordering.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { Bridge, TokenCheck } from '../src/bridge.ts'
import type { NotchThread, ServerMessage } from '../src/contract.ts'
import { NotchModel } from '../src/model.ts'
import { toClientSettings, type SettingsValues } from '../src/settings.ts'
import { delay, fakeSdk, makeRow, until } from './fixtures.ts'

const values: SettingsValues = {
  helperEnabled: false,
  language: 'ru',
  appearance: 'black',
  display: 'notch',
  showCompanion: true,
  hoverToOpen: true,
  openDoneOnHover: false,
  hotkey: 'ctrl+opt+space',
  maxRows: 8,
  sounds: 'soft',
  volume: 35,
  quietHoursEnabled: false,
  quietHoursFrom: '22:00',
  quietHoursTo: '08:00',
  idleWindowHours: 24,
}

describe('TokenCheck', () => {
  it('accepts the current token, rejects others, and follows a rotation', async () => {
    let token = 'one'
    let now = 0
    const check = new TokenCheck(async () => token, () => now)
    assert.equal(await check.verify('one'), true)
    assert.equal(await check.verify(''), false)
    assert.equal(await check.verify(undefined), false)
    assert.equal(await check.verify('two'), false)
    token = 'two'
    assert.equal(await check.verify('two'), false, 're-read is rate limited')
    now = 10_000
    assert.equal(await check.verify('two'), true)
    assert.equal(await check.verify('one'), false)
  })
})

async function setup() {
  const { sdk } = fakeSdk({ rows: [makeRow('thr_a', { updatedAt: Date.now(), latestAttentionAt: Date.now() })] })
  const host = createFakePluginHost({ pluginId: 'notchwip', sdk: sdk as never })
  const model = new NotchModel({ sdk, log: { debug() {}, info() {}, warn() {} }, config: () => ({ lang: 'ru', idleWindowHours: 24 }) })
  await model.sweep('test')
  const bridge = new Bridge({
    http: host.bb.http,
    model,
    getToken: async () => 'tok',
    clientSettings: async () => toClientSettings(values),
    commandDeps: { sdk, setSettings: async () => undefined, onPong: () => undefined },
    log: { debug() {}, info() {}, warn() {} },
    pingIntervalMs: 50,
    coalesceMs: 100,
  })
  bridge.register()
  const socket = await host.harness.behavior.experimental_openWebSocket('/events', { headers: { 'x-bb-plugin-token': 'tok' } })
  await until(() => socket.sent.length > 0, 2_000, 'snapshot')
  const messages = () => socket.sent.map((data) => JSON.parse(String(data)) as ServerMessage)
  const cleanup = async () => {
    bridge.dispose()
    model.dispose()
    await host.harness.lifecycle.dispose()
  }
  return { bridge, socket, messages, cleanup, model }
}

describe('Bridge socket', () => {
  it('coalesces bursts to ≤ 10 messages per second per thread, newest last', async () => {
    const { bridge, messages, cleanup, model } = await setup()
    const base = model.thread('thr_a') as NotchThread
    for (let i = 0; i < 40; i += 1) {
      bridge.publish({ type: 'thread', thread: { ...base, title: `v${i}` } })
      bridge.publish({ type: 'thread', thread: { ...base, id: 'thr_b', title: `b${i}` } })
      await delay(10)
    }
    await delay(250)
    const forA = messages().filter((m) => m.type === 'thread' && m.thread.id === 'thr_a')
    const forB = messages().filter((m) => m.type === 'thread' && m.thread.id === 'thr_b')
    // ~0.5 s of updates at 100/s → about 5–6 messages per key, never more than one per 100 ms.
    assert.ok(forA.length >= 2 && forA.length <= 8, `thr_a sent ${forA.length}`)
    assert.ok(forB.length >= 2 && forB.length <= 8, `thr_b sent ${forB.length}`)
    assert.equal((forA.at(-1) as { thread: NotchThread }).thread.title, 'v39')
    await cleanup()
  })

  it('pings and flushes a pending row update before an alert', async () => {
    const { bridge, messages, cleanup, model } = await setup()
    await until(() => messages().some((m) => m.type === 'ping'), 2_000, 'ping')
    const base = model.thread('thr_a') as NotchThread
    bridge.publish({ type: 'thread', thread: { ...base, title: 'first' } })
    bridge.publish({ type: 'thread', thread: { ...base, title: 'second', state: 'done' } })
    bridge.publish({ type: 'alert', alert: { kind: 'done', threadId: 'thr_a', interactionId: null, title: 'x', body: null, at: 1 } })
    const tail = messages().filter((m) => m.type === 'thread' || m.type === 'alert').slice(-2)
    assert.deepEqual(
      tail.map((m) => (m.type === 'thread' ? `thread:${m.thread.title}` : m.type)),
      ['thread:second', 'alert'],
    )
    await cleanup()
  })
})
