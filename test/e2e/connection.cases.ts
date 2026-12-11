// P0-26 reload → 1012 → reconnect without replays, P0-23 contract on the wire, P0-31 teardown of the plugin side.
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { CONTRACT } from '../../src/contract/v1.ts'
import { ask } from '../../src/demo/payloads.ts'
import { S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

describe('P0-26 reload and reconnect', () => {
  let e2e: E2E
  let firstHelperClose: { code: number | null; reason: string | null } | null = null
  before(async () => {
    e2e = await E2E.boot()
    await e2e.fake.spawn({ id: 'thr_wait', title: 'ops: Ждёт ответа', status: 'active' })
    await e2e.fake.ask('thr_wait', ask.question(), { id: 'int_wait' })
    await e2e.advance(6 * S)
    const first = e2e.helper!
    await e2e.reload()
    first.sync()
    firstHelperClose = first.closed
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-26', 'reload closes the helper socket with 1012 (reconnect at once)', async ({ note }) => {
    note(`close = ${JSON.stringify(firstHelperClose)}`)
    assert.equal(firstHelperClose?.code, 1012)
  })

  criterion('P0-26', 'a new socket gets hello + a fresh snapshot right away; no alert replay (quiet baseline)', async ({ note }) => {
    const alertsBefore = e2e.helper!.transientsOf('alert').length
    assert.equal(alertsBefore, 1, 'the request alerted once before the reload')
    const started = Date.now()
    const helper = await e2e.connect()
    const hello = helper.frames.find((f) => f.value.type === 'hello')
    const snapshot = helper.frames.find((f) => f.value.type === 'snapshot')
    note(`hello after ${(hello?.at ?? 0) - started} ms, snapshot after ${(snapshot?.at ?? 0) - started} ms (virtual)`)
    assert.ok(hello && snapshot, 'hello and snapshot')
    assert.ok((snapshot.at - started) <= 1_000, 'within 1 s of connecting')
    assert.ok(helper.snapshot!.requests.some((r) => r.id === 'int_wait'), 'the pending request is still there')
    await e2e.advance(15 * S)
    note(`transients on the new socket: ${helper.transients.map((t) => t.value.kind).join(', ') || 'none'}`)
    assert.deepEqual(helper.transients.map((t) => t.value.kind), [], 'no replay after a reconnect')
  })

  criterion('P0-26', 'the new instance still alerts on new requests', async () => {
    await e2e.fake.ask('thr_wait', ask.command('npm run deploy'), { id: 'int_after' })
    const ok = await e2e.until(() => e2e.helper!.transients.some((t) => t.value.kind === 'alert' && t.value.requestIds.includes('int_after')), 8 * S)
    assert.ok(ok)
  })
})

describe('P0-23 contract on the wire', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot({ helper: false })
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-23', 'the server hello names domovoy.v1; every server frame validates against the strict schema', async ({ note }) => {
    const helper = await e2e.connect()
    const hello = helper.frames[0]?.value
    note(`first frame: ${JSON.stringify(hello)}`)
    assert.ok(hello?.type === 'hello' && hello.contract === CONTRACT)
    await e2e.fake.spawn({ id: 'thr_x', title: 'feat: Проверка', status: 'active' })
    await e2e.advance(3 * S)
    assert.deepEqual(helper.violations, [], 'no contract violations')
  })

  criterion('P0-23', 'a helper of another major gets bye{contract} and the socket closes', async ({ note }) => {
    const helper = await e2e.connect({ hello: false })
    await helper.hello('domovoy.v2')
    await e2e.advance(500)
    const bye = helper.frames.find((f) => f.value.type === 'bye')
    note(`bye = ${JSON.stringify(bye?.value)}, close = ${JSON.stringify(helper.closed)}`)
    assert.ok(bye && bye.value.type === 'bye' && bye.value.reason === 'contract')
    assert.ok(helper.closed !== null, 'closed')
    const status = await e2e.cli(['status', '--json'])
    assert.match(status.stdout, /contractMismatches"?\s*:\s*[1-9]/, 'status counts the mismatch (doctor reports it)')
  })

  criterion('P0-23', 'a socket without the token is refused (1008) and gets nothing', async () => {
    const helper = await e2e.connect({ token: 'wrong', hello: false })
    await e2e.advance(300)
    assert.equal(helper.closed?.code, 1008)
    assert.equal(helper.frames.length, 0)
  })
})

describe('P0-31 teardown (plugin side)', () => {
  criterion('P0-31', 'disable / reload stops the plugin services within 5 s and closes the helper socket', async ({ note }) => {
    const e2e = await E2E.boot()
    try {
      const helper = e2e.helper!
      const ms = await e2e.dispose()
      helper.sync()
      note(`dispose took ${ms} ms (virtual); helper socket close ${JSON.stringify(helper.closed)}`)
      assert.ok(ms <= 5_000, `${ms} ms`)
      assert.equal(helper.closed?.code, 1012)
    } finally {
      await e2e.close()
    }
  })
})
