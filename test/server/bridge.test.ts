// The bridge in isolation against a stub DomovoyModel (the WP-1 ↔ WP-2 seam): token check incl. rotation, hello →
// snapshot, patch / transient fan-out, client messages (viewport, presence, ping, resync, log rate limit, contract
// mismatch), intent validation and size limit, health, bye.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { RequestMemory } from '../../src/actions/requests.ts'
import { Bridge, TokenCheck } from '../../src/bridge/http.ts'
import { snapshotBusy, transientAlert } from '../../src/contract/fixtures.ts'
import { Health, ServerMessage, type Intent, type Patch, type Viewport } from '../../src/contract/v1.ts'
import type { HelperLine } from '../../src/helper/logs.ts'
import { until } from '../support/fixtures.ts'
import { quietLog, stubModel } from './support.ts'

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

async function setup(opts: { open?: boolean } = {}) {
  const model = stubModel()
  const host = createFakePluginHost({ pluginId: 'domovoy' })
  const intents: Intent[] = []
  const helperLines: HelperLine[] = []
  const viewports: Viewport[] = []
  const requests = new RequestMemory()
  const bridge = new Bridge({
    http: host.bb.http,
    model,
    getToken: async () => 'tok',
    executeIntent: async (intent) => {
      intents.push(intent)
      return { ok: true, flash: 'ok.allowed' }
    },
    pluginVersion: '0.1.0',
    helperInfo: () => ({ pid: 4242, uptimeMs: 1_000 }),
    requests,
    helperLog: (line) => helperLines.push(line),
    onViewport: (v) => viewports.push(v),
    log: quietLog,
  })
  bridge.register()
  const headers = { 'x-bb-plugin-token': 'tok' }
  const socket = opts.open === false ? null : await host.harness.behavior.experimental_openWebSocket('/v1/stream', { headers })
  if (socket !== null) await until(() => socket.sent.length >= 2, 2_000, 'hello + snapshot')
  const messages = () => (socket?.sent ?? []).map((data) => ServerMessage.parse(JSON.parse(String(data))))
  const cleanup = async () => {
    bridge.dispose()
    await host.harness.lifecycle.dispose()
  }
  return { model, host, bridge, socket, messages, intents, helperLines, viewports, requests, headers, cleanup }
}

describe('Bridge /v1/stream', () => {
  it('greets with hello and the snapshot, then forwards patches and transients in order', async () => {
    const t = await setup()
    assert.deepEqual(t.messages().map((m) => m.type), ['hello', 'snapshot'])
    const hello = t.messages()[0]
    assert.deepEqual(hello, { type: 'hello', contract: 'domovoy.v1', plugin: '0.1.0', rev: snapshotBusy.rev })
    const patch: Patch = { type: 'patch', rev: snapshotBusy.rev + 1, ops: [{ op: 'familyRemove', id: 'thr_readme' }] }
    t.model.emitPatch(patch)
    t.model.emitTransient(transientAlert)
    assert.deepEqual(t.messages().slice(2), [patch, transientAlert])
    // The wire memory knows every request it carried (answer races).
    assert.equal(t.requests.get(snapshotBusy.requests[0]?.id ?? '')?.threadId, snapshotBusy.requests[0]?.threadId)
    await t.cleanup()
  })

  it('routes viewport and presence to the model, answers ping and resync, ignores junk', async () => {
    const t = await setup()
    const socket = t.socket!
    const viewport: Viewport = { type: 'viewport', surface: 'peek', familyIds: ['thr_judge'], expanded: null, cardRequestId: null, resultFamilyId: null }
    await socket.receive(JSON.stringify(viewport))
    await socket.receive(JSON.stringify({ type: 'presence', away: true, bbFrontmost: false, fullscreen: null, reduceMotion: false }))
    await socket.receive(JSON.stringify({ type: 'ping', at: 7 }))
    await socket.receive(JSON.stringify({ type: 'resync', rev: 1 }))
    await socket.receive('{not json')
    await socket.receive(JSON.stringify({ type: 'viewport', surface: 'everywhere' }))
    assert.deepEqual(t.model.seen.viewports, [viewport])
    assert.deepEqual(t.viewports, [viewport])
    assert.equal(t.model.seen.presences[0]?.away, true)
    assert.deepEqual(t.messages().slice(2).map((m) => m.type), ['pong', 'snapshot'])
    assert.equal(t.bridge.stats().presence?.away, true)
    await t.cleanup()
  })

  it('records the helper hello (contract, geometry, hotkey) and a later hotkey report', async () => {
    const t = await setup()
    const geometry = { mode: 'notch', screen: { w: 1512, h: 982, scale: 2 }, notch: { w: 166, h: 29 }, menuBar: 30, gap: null, ear: 28 }
    await t.socket!.receive(JSON.stringify({ type: 'hello', contract: 'domovoy.v1', helper: 'abc', geometry, hotkey: { chord: 'ctrl+option+k', ok: true, error: null } }))
    await t.socket!.receive(
      JSON.stringify({ type: 'presence', away: false, bbFrontmost: true, fullscreen: null, reduceMotion: false, hotkey: { chord: 'ctrl+option+k', ok: false, error: 'taken' } }),
    )
    const stats = t.bridge.stats()
    assert.equal(stats.hello?.helper, 'abc')
    assert.deepEqual(stats.hello?.geometry, geometry)
    assert.deepEqual(stats.hotkey, { chord: 'ctrl+option+k', ok: false, error: 'taken' })
    const health = Health.parse(await (await t.host.harness.behavior.fetchHttp('GET', '/v1/health', { headers: t.headers })).json())
    assert.deepEqual(health, { ok: true, rev: snapshotBusy.rev, helper: { pid: 4242, uptimeMs: 1_000, contract: 'domovoy.v1' } })
    await t.cleanup()
  })

  it('rate-limits helper log lines to 20 per second', async () => {
    const t = await setup()
    for (let i = 0; i < 30; i += 1) await t.socket!.receive(JSON.stringify({ type: 'log', lvl: 'info', area: 'shell', msg: `line ${i}` }))
    assert.equal(t.helperLines.length, 20)
    assert.deepEqual(t.helperLines[0], { level: 'info', area: 'shell', msg: 'line 0' })
    assert.equal(t.bridge.stats().helperLogDropped, 10)
    await t.cleanup()
  })

  it('says bye on a contract major mismatch and drops the socket', async () => {
    const t = await setup()
    await t.socket!.receive(JSON.stringify({ type: 'hello', contract: 'domovoy.v2', helper: 'h', geometry: null, hotkey: null }))
    assert.deepEqual(t.messages().at(-1), { type: 'bye', reason: 'contract' })
    assert.equal(t.bridge.stats().sockets, 0)
    assert.equal(t.bridge.stats().contractMismatches, 1)
    await t.cleanup()
  })

  it('closes an unauthenticated socket with 1008 before sending anything', async () => {
    const t = await setup({ open: false })
    const socket = await t.host.harness.behavior.experimental_openWebSocket('/v1/stream', { headers: { 'x-bb-plugin-token': 'nope' } })
    await until(() => socket.closeCalls.length > 0, 2_000, 'close')
    assert.equal(socket.closeCalls[0]?.code, 1008)
    assert.equal(socket.sent.length, 0)
    const noHeader = await t.host.harness.behavior.experimental_openWebSocket('/v1/stream')
    await until(() => noHeader.closeCalls.length > 0, 2_000, 'close')
    assert.equal(noHeader.sent.length, 0)
    await t.cleanup()
  })

  it('closes with 1012 on dispose so the helper reconnects at once', async () => {
    const t = await setup()
    t.bridge.dispose()
    assert.equal(t.socket!.closeCalls[0]?.code, 1012)
    await t.host.harness.lifecycle.dispose()
  })

  it('gives every connection a fresh snapshot on resnapshotAll (source switch) and says bye on request', async () => {
    const t = await setup()
    t.bridge.resnapshotAll()
    t.bridge.bye('disabled')
    assert.deepEqual(t.messages().map((m) => m.type), ['hello', 'snapshot', 'snapshot', 'bye'])
    assert.deepEqual(t.messages().at(-1), { type: 'bye', reason: 'disabled' })
    await t.cleanup()
  })
})

describe('Bridge /v1/intent', () => {
  it('validates with zod, enforces 128 KB and the token, and executes valid intents', async () => {
    const t = await setup({ open: false })
    const post = (body: string, headers: Record<string, string> = t.headers) =>
      t.host.harness.behavior.fetchHttp('POST', '/v1/intent', { headers, body })
    assert.equal((await post(JSON.stringify({ type: 'open', threadId: 't' }), {})).status, 401)
    const bad = await post(JSON.stringify({ type: 'decide', requestId: 'r', decision: 'always' }))
    assert.equal(bad.status, 400)
    assert.equal(((await bad.json()) as { code: string }).code, 'invalid')
    assert.equal((await post('{')).status, 400)
    const big = await post(JSON.stringify({ type: 'reply', threadId: 't', text: 'x'.repeat(130 * 1024), steer: false }))
    assert.equal(big.status, 400)
    const good = await post(JSON.stringify({ type: 'decide', requestId: 'req_files_ladder', decision: 'allow_once' }))
    assert.equal(good.status, 200)
    assert.deepEqual(await good.json(), { ok: true, flash: 'ok.allowed' })
    assert.deepEqual(t.intents, [{ type: 'decide', requestId: 'req_files_ladder', decision: 'allow_once' }])
    assert.equal(t.bridge.stats().intents, 1)
    assert.equal(t.bridge.stats().unauthorized, 1)
    await t.cleanup()
  })
})
