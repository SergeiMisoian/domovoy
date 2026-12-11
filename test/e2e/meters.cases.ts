// P0-27 meters from provider-usage-local (fuel line, never force:true, hidden when absent) and P0-28 hygiene
// («N живых · M без движения 14+ дн»).
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { M, S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

type RpcArgs = { pluginId: string; method: string; input: { force?: boolean } }

describe('P0-27 meters', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot({
      seed: (bb) => {
        bb.usage = [{ providerId: 'codex', displayName: 'Codex', windows: [{ label: 'Weekly limit', usedPercent: 91, resetsAt: '2026-12-17T09:00:00.000Z' }, { label: '5h', usedPercent: 40, resetsAt: null }] }]
      },
    })
    await e2e.fake.spawn({ id: 'thr_m', title: 'feat: Метры', status: 'active' })
    await e2e.advance(10 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-27', 'the footer meters carry % used and the reset from provider-usage-local', async ({ note }) => {
    const usage = e2e.helper!.snapshot!.usage
    note(`usage = ${JSON.stringify(usage)}`)
    assert.ok(usage && usage.length >= 1)
    const week = usage.find((m) => m.windowKey === 'week')
    assert.ok(week, 'the weekly window')
    assert.equal(week.usedPercent, 91)
    assert.equal(week.provider, 'codex')
    assert.equal(week.resetsAt, '2026-12-17T09:00:00.000Z')
    const calls = e2e.fake.callsTo('plugins.callRpc') as RpcArgs[]
    assert.ok(calls.some((c) => c.pluginId === 'provider-usage-local' && c.method === 'getUsage'), 'read through provider-usage-local')
  })

  criterion('P0-27', 'fuel line amber at ≥ 85 %, coral at ≥ 95 %', async ({ note }) => {
    assert.equal(e2e.helper!.snapshot!.ears.fuel, 'amber')
    for (const [usedPercent, expected] of [[84, null], [85, 'amber'], [94, 'amber'], [95, 'coral']] as const) {
      e2e.fake.usage = [{ providerId: 'codex', displayName: 'Codex', windows: [{ label: 'Weekly limit', usedPercent, resetsAt: null }] }]
      const observed = await e2e.until(() => e2e.helper!.snapshot!.usage?.[0]?.usedPercent === usedPercent, 6 * M, 1_000)
      assert.ok(observed, 'new usage within one poll')
      note(usedPercent + '% → ' + e2e.helper!.snapshot!.ears.fuel)
      assert.equal(e2e.helper!.snapshot!.ears.fuel, expected)
    }
  })

  criterion('P0-27', 'force:true is never used', async ({ note }) => {
    const calls = e2e.fake.callsTo('plugins.callRpc') as RpcArgs[]
    note(`${calls.length} getUsage calls`)
    assert.ok(calls.length >= 1)
    assert.ok(calls.every((c) => c.input?.force === false), 'force:false on every call')
  })
})

describe('P0-27 meters hidden when the usage plugin is absent', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot({ seed: (bb) => { bb.usage = null } })
    await e2e.fake.spawn({ id: 'thr_n', title: 'feat: Без метров', status: 'active' })
    await e2e.advance(10 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-27', 'no meters, no fuel line, everything else works', async () => {
    const snap = e2e.helper!.snapshot!
    assert.ok(snap.usage === null || snap.usage.length === 0, 'meters hidden')
    assert.equal(snap.ears.fuel, null)
    assert.ok(snap.families.some((f) => f.id === 'thr_n'), 'families still flow')
  })
})

describe('P0-28 hygiene', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot({
      seed: (bb) => {
        const day = 24 * 60 * M
        bb.seed(Array.from({ length: 40 }, (_, i) => ({
          id: `thr_h_${i}`,
          title: `Тред ${i}`,
          createdAgoMs: (i < 12 ? 20 : 2) * day + 1_000,
          updatedAgoMs: (i < 12 ? 15 + i : 1 + (i % 10)) * day,
        })))
        bb.seed([{ id: 'thr_hidden', title: 'worker', visibility: 'hidden', createdAgoMs: 30 * day }])
      },
    })
    await e2e.fake.spawn({ id: 'thr_live1', title: 'feat: Живой 1', status: 'active' })
    await e2e.fake.spawn({ id: 'thr_live2', title: 'feat: Живой 2', status: 'active', createdAgoMs: 40 * 24 * 60 * M, updatedAgoMs: 30 * 24 * 60 * M })
    await e2e.advance(10 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-28', '«Спят» counts match the thread list: 42 live, 12 untouched 14+ days', async ({ note }) => {
    const snap = e2e.helper!.snapshot!
    const listed = await e2e.fake.sdk.threads.list({ limit: 200 })
    note(`hygiene = ${JSON.stringify(snap.hygiene)}; bb thread list = ${listed.length} visible`)
    assert.equal(snap.hygiene.live, listed.length)
    assert.equal(snap.hygiene.live, 42)
    assert.equal(snap.hygiene.staleDays, 14)
    assert.equal(snap.hygiene.stale, 12, 'stale = updatedAt older than 14 days and not running')
    assert.ok(snap.families.filter((f) => f.lane === 'idle').length <= 10, '≤ 10 idle roots for «Спят · показать»')
  })
})
