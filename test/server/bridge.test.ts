// Bridge in isolation against a stub DomovoyModel (the WP-1 ↔ WP-2 seam): token check incl. rotation, hello →
// snapshot, patch / transient fan-out, client messages (viewport, presence, ping, resync, log rate limit, contract
// mismatch), intent validation and size limit.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { Bridge, TokenCheck } from '../../src/bridge/http.ts'
import { snapshotBusy, transientAlert } from '../../src/contract/fixtures.ts'
import type { DomovoyModel } from '../../src/contract/seams.ts'
import { ServerMessage, type Intent, type Patch, type Presence, type Transient, type Viewport } from '../../src/contract/v1.ts'
import { until } from '../support/fixtures.ts'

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

function stubModel() {
  const patchListeners = new Set<(p: Patch) => void>()
  const transientListeners = new Set<(t: Transient) => void>()
  const seen = { viewports: [] as Viewport[], presences: [] as Presence[] }
  const model: DomovoyModel = {
    ready: Promise.resolve(),
    rev: snapshotBusy.rev,
    snapshot: () => snapshotBusy,
    onPatch: (l) => (patchListeners.add(l), () => patchListeners.delete(l)),
    onTransient: (l) => (transientListeners.add(l), () => transientListeners.delete(l)),
    setViewport: (v) => seen.viewports.push(v),
    setPresence: (p) => seen.presences.push(p),
    configure: () => undefined,
    setSession: () => undefined,
    request: () => undefined,
    touched: () => undefined,
    connectEvents: () => undefined,
    run: async () => undefined,
    counters: () => {
      throw new Error('unused')
    },
    dispose: () => undefined,
  }
  return {
    model,
    seen,
    emitPatch: (p: Patch) => patchListeners.forEach((l) => l(p)),
    emitTransient: (t: Transient) => transientListeners.forEach((l) => l(t)),
  }
}

async function setup() {
  const stub = stubModel()
  const host = createFakePluginHost({ pluginId: 'domovoy' })
  const intents: Intent[] = []
  const logs: string[] = []
  const log = { debug() {}, info: (m: string) => logs.push(m), warn: (m: string) => logs.push(m), error() {} }
  const bridge = new Bridge({
    http: host.bb.http,
    model: stub.model,
    getToken: async () => 'tok',
    executeIntent: async (intent) => {
      intents.push(intent)
      return { ok: true, flash: 'ok.allowed' }
    },
    pluginVersion: '0.1.0',
    helperInfo: () => ({ pid: null, uptimeMs: null, contract: null }),
    log,
  })
  bridge.register()
  const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', { headers: { 'x-bb-plugin-token': 'tok' } })
  await until(() => socket.sent.length >= 2, 2_000, 'hello + snapshot')
  const messages = () => socket.sent.map((data) => ServerMessage.parse(JSON.parse(String(data))))
  const cleanup = async () => {
    bridge.dispose()
    await host.harness.lifecycle.dispose()
  }
  return { ...stub, host, bridge, socket, messages, intents, logs, cleanup }
}

describe('Bridge /v1/stream', () => {
  it('greets with hello and the snapshot, then forwards patches and transients in order', async () => {
    const t = await setup()
    assert.deepEqual(t.messages().map((m) => m.type), ['hello', 'snapshot'])
    const patch: Patch = { type: 'patch', rev: snapshotBusy.rev + 1, ops: [{ op: 'familyRemove', id: 'thr_readme' }] }
    t.emitPatch(patch)
    t.emitTransient(transientAlert)
    assert.deepEqual(t.messages().slice(2), [patch, transientAlert])
    await t.cleanup()
  })

  it('routes viewport and presence to the model, answers ping and resync', async () => {
    const t = await setup()
    const viewport: Viewport = { type: 'viewport', surface: 'peek', familyIds: ['thr_judge'], expanded: null, cardRequestId: null, resultFamilyId: null }
    await t.socket.receive(JSON.stringify(viewport))
    await t.socket.receive(JSON.stringify({ type: 'presence', away: true, bbFrontmost: false, fullscreen: null, reduceMotion: false }))
    await t.socket.receive(JSON.stringify({ type: 'ping', at: 7 }))
    await t.socket.receive(JSON.stringify({ type: 'resync', rev: 1 }))
    await t.socket.receive('{not json')
    await t.socket.receive(JSON.stringify({ type: 'viewport', surface: 'everywhere' }))
    assert.deepEqual(t.seen.viewports, [viewport])
    assert.equal(t.seen.presences[0]?.away, true)
    assert.deepEqual(t.messages().slice(2).map((m) => m.type), ['pong', 'snapshot'])
    await t.cleanup()
  })

  it('rate-limits helper log lines to 20 per second', async () => {
    const t = await setup()
    for (let i = 0; i < 30; i += 1) await t.socket.receive(JSON.stringify({ type: 'log', lvl: 'info', area: 'shell', msg: `line ${i}` }))
    assert.equal(t.logs.filter((l) => l.startsWith('[domovoy:helper] shell: line')).length, 20)
    assert.equal(t.bridge.stats().helperLogDropped, 10)
    await t.cleanup()
  })

  it('says bye on a contract major mismatch and drops the socket', async () => {
    const t = await setup()
    await t.socket.receive(JSON.stringify({ type: 'hello', contract: 'domovoy.v2', helper: 'h', geometry: null, hotkey: null }))
    assert.deepEqual(t.messages().at(-1), { type: 'bye', reason: 'contract' })
    assert.equal(t.bridge.stats().sockets, 0)
    assert.equal(t.bridge.stats().contractMismatches, 1)
    await t.cleanup()
  })

  it('closes with 1012 on dispose so the helper reconnects at once', async () => {
    const t = await setup()
    t.bridge.dispose()
    assert.equal(t.socket.closeCalls[0]?.code, 1012)
    await t.host.harness.lifecycle.dispose()
  })
})

describe('Bridge /v1/intent', () => {
  it('validates with zod, enforces 128 KB, and executes valid intents', async () => {
    const t = await setup()
    const post = (body: string) =>
      t.host.harness.behavior.fetchHttp('POST', '/v1/intent', { headers: { 'x-bb-plugin-token': 'tok' }, body })
    const bad = await post(JSON.stringify({ type: 'decide', requestId: 'r', decision: 'always' }))
    assert.equal(bad.status, 400)
    assert.equal(((await bad.json()) as { code: string }).code, 'invalid')
    const big = await post(JSON.stringify({ type: 'reply', threadId: 't', text: 'x'.repeat(130 * 1024), steer: false }))
    assert.equal(big.status, 400)
    const good = await post(JSON.stringify({ type: 'decide', requestId: 'req_files_ladder', decision: 'allow_once' }))
    assert.equal(good.status, 200)
    assert.deepEqual(await good.json(), { ok: true, flash: 'ok.allowed' })
    assert.deepEqual(t.intents, [{ type: 'decide', requestId: 'req_files_ladder', decision: 'allow_once' }])
    await t.cleanup()
  })
})
