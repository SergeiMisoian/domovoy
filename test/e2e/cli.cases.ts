import assert from 'node:assert/strict'
import { setTimeout as sleep } from 'node:timers/promises'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { createDomovoyPlugin } from '../../server.ts'
import { Snapshot } from '../../src/contract/v1.ts'
import { FakeBb } from '../../src/demo/fake-bb.ts'
import { demoWiring } from '../../src/demo/wiring.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

criterion('P0-07', 'demo requests and delayed replies never reach the primary SDK', async ({ note }) => {
  const e2e = await E2E.boot()
  try {
    assert.equal((await e2e.cli(['demo', 'plan'])).exitCode, 0)
    await e2e.advance(5_000)
    const threadId = e2e.helper!.snapshot!.requests[0]!.threadId
    assert.match(threadId, /^thr_demo_.+_thr_plan$/)
    const requestId = e2e.helper!.snapshot!.requests[0]!.id
    assert.match(requestId, /^int_demo_.+_int_plan$/)
    assert.equal(e2e.helper!.snapshot!.requests[0]?.model, 'gpt-5.5 high')
    assert.ok((await e2e.intent({ type: 'open', threadId })).ok)
    const revision = await e2e.intent({ type: 'revisePlan', requestId, text: 'Сначала тесты' })
    note(JSON.stringify(revision))
    assert.ok(revision.ok && revision.flash !== 'ok.deniedReasonFailed')
    const status = (await e2e.cli(['status', '--json'])).stdout
    assert.deepEqual(JSON.parse(status).demoActions, ['threads.open', 'resolve/deny', 'send/auto', 'lastDelivery/queued'])
    assert.doesNotMatch(status, /Сначала тесты/)
    assert.equal((await e2e.cli(['demo', 'plan-claude'])).exitCode, 0)
    await e2e.advance(5_000)
    const claude = e2e.helper!.snapshot!.requests[0]!
    assert.equal(claude.providerName, 'Claude')
    const result = await e2e.intent({ type: 'revisePlan', requestId: claude.id, text: 'Тесты' })
    assert.deepEqual(result, { ok: true, flash: 'ok.planRevised', delivery: 'queued' })
    assert.equal((await e2e.cli(['demo', 'plan'])).exitCode, 0)
    await e2e.advance(5_000)
    const next = e2e.helper!.snapshot!.requests[0]!.id
    assert.notEqual(next, requestId)
    assert.deepEqual(await e2e.intent({ type: 'decide', requestId, decision: 'allow_once' }), { ok: false, code: 'expired' })
    assert.ok((await e2e.intent({ type: 'decide', requestId: next, decision: 'allow_once' })).ok)
    assert.ok((await e2e.intent({ type: 'presenting', on: true })).ok)
    await e2e.advance(500)
    assert.ok((await e2e.snapshotNow()).state.presenting)
    assert.equal((await e2e.cli(['demo', 'off'])).exitCode, 0)
    assert.equal((await e2e.snapshotNow()).state.presenting, false)
    await e2e.reload()
    const late = await e2e.intent({ type: 'reply', threadId, text: 'Запоздалый ответ', steer: false })
    assert.deepEqual(late, { ok: false, code: 'expired' })
    for (const method of ['threads.open', 'threads.interactions.resolve', 'threads.send']) {
      assert.equal(e2e.fake.callsTo(method).length, 0, method)
    }
  } finally {
    await e2e.close()
  }
})

criterion('P0-16', 'helper presence updates do not end a simulated absence early', async () => {
  const e2e = await E2E.boot()
  try {
    assert.equal((await e2e.cli(['demo', 'away'])).exitCode, 0)
    await e2e.advance(8_000)
    await e2e.helper!.presence({ away: false, bbFrontmost: false })
    await e2e.advance(75_000)
    assert.equal(e2e.helper!.transients.length, 0)
    await e2e.advance(107_000)
    assert.deepEqual(e2e.helper!.transients.map((event) => event.value.kind), ['digest'])
  } finally {
    await e2e.close()
  }
})

criterion('P0-18', 'changing the primary quiet period keeps demo presentation redacted', async () => {
  const e2e = await E2E.boot()
  try {
    assert.equal((await e2e.cli(['demo', 'presenting'])).exitCode, 0)
    await e2e.advance(5_000)
    assert.ok((await e2e.snapshotNow()).state.presenting)
    assert.equal((await e2e.cli(['quiet', '1h'])).exitCode, 0)
    await e2e.advance(300)
    const snapshot = await e2e.snapshotNow()
    assert.ok(snapshot.state.quietUntil)
    assert.ok(snapshot.state.presenting)
    assert.equal((await e2e.cli(['demo', 'off'])).exitCode, 0)
    assert.equal((await e2e.snapshotNow()).state.presenting, false)
  } finally {
    await e2e.close()
  }
})

criterion('P0-22', 'CLI schedules builds and swaps isolated scripted models without waiting for either', async ({ note }) => {
  const primary = new FakeBb()
  const host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: primary.sdk as never })
  await createDomovoyPlugin({ demo: demoWiring })(host.bb)
  const { behavior, lifecycle } = host.harness
  const service = behavior.runService('model')
  async function run(...args: string[]) {
    const start = performance.now()
    const result = await behavior.runCli(args)
    const elapsed = Math.ceil(performance.now() - start)
    note(args.join(' ') + ' ' + elapsed + ' ms')
    assert.equal(result.exitCode, 0)
    assert.ok(elapsed < (args[0] === 'rebuild' ? 1000 : 2000))
    return result.stdout ?? ''
  }
  async function snapshot() {
    return Snapshot.parse(JSON.parse(await run('snapshot', '--json')))
  }
  try {
    await run('status', '--json')
    assert.match(await run('rebuild'), /Собираю/)
    await run('demo', 'question')
    const deadline = performance.now() + 10_000
    let current = await snapshot()
    while (!current.families.length && performance.now() < deadline) {
      await sleep(50)
      current = await snapshot()
    }
    assert.match(current.families[0]!.id, /^thr_demo_.+_thr_deploy$/)
    assert.equal(primary.threads.size, 0)
    assert.notEqual((await behavior.runCli(['demo', 'missing'])).exitCode, 0)
    assert.match(await run('status'), /demo question/)
    await run('demo', 'meters')
    await run('demo', 'empty')
    const empty = await snapshot()
    assert.deepEqual(empty.families, [])
    assert.deepEqual(empty.requests, [])
    assert.equal(empty.ears.fuel, null)
    await run('demo', 'off')
    assert.deepEqual((await snapshot()).families, [])
  } finally {
    service.controller.abort()
    await service.done
    await lifecycle.dispose()
  }
})
