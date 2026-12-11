// P0-24 load: ≥ 10 active threads for 10 min (virtual) with a steady stream of item events → detail reads ≤ 8/s,
// never threads.timeline / experimental_headState, no full re-list more often than every 5 min, counters in status.
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { FakeBb } from '../../src/demo/fake-bb.ts'
import { item } from '../../src/demo/payloads.ts'
import { M, S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

const DETAIL = [
  'threads.events.list',
  'threads.context',
  'threads.get',
  'threads.output',
  'threads.experimental_backgroundTasks.list',
  'threads.defaultExecutionOptions',
  'threads.interactions.list',
  'threads.experimental_listDescendants',
]

describe('P0-24 load', () => {
  let e2e: E2E
  let from = 0
  let to = 0
  let statusJson: Record<string, unknown> = {}
  const ids = Array.from({ length: 12 }, (_, i) => `thr_load_${String(i).padStart(2, '0')}`)

  before(async () => {
    e2e = await E2E.boot({
      seed: (bb) => bb.seed(Array.from({ length: 300 }, (_, i) => ({ id: `thr_old_${i}`, title: `Старый тред ${i}`, createdAgoMs: (i + 2) * 3_600_000 }))),
    })
    for (const id of ids) await e2e.fake.spawn({ id, title: `feat: Агент ${id.slice(-2)}`, status: 'active', projectId: 'proj_hub' })
    await e2e.helper!.viewport({ surface: 'panel', familyIds: ids.slice(0, 6) })
    await e2e.advance(5 * S)
    from = Date.now()
    const kinds = [() => item.command('npm test'), () => item.edit('a.ts', 'b.ts'), () => item.mcp('asana', 'search_tasks', { query: 'счета' }), () => item.read('README.md')]
    // 12 threads × one item every 2 s for 10 min = 3 600 item events (+ thread:changed + experimental_thread.events).
    for (let tick = 0; tick < (10 * M) / (2 * S); tick += 1) {
      for (const [i, id] of ids.entries()) await e2e.fake.work(id, kinds[(tick + i) % kinds.length]!())
      await e2e.advance(2 * S, 250)
    }
    to = Date.now()
    const status = await e2e.cli(['status', '--json'])
    statusJson = JSON.parse(status.stdout || '{}') as Record<string, unknown>
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-24', 'detail reads stay ≤ 8 per second', async ({ note }) => {
    const reads = e2e.fake.callsBetween(from, to).filter((c) => DETAIL.includes(c.path))
    const perSecond = new Map<number, number>()
    for (const c of reads) perSecond.set(Math.floor(c.at / 1000), (perSecond.get(Math.floor(c.at / 1000)) ?? 0) + 1)
    const peak = Math.max(0, ...perSecond.values())
    note(`${reads.length} detail reads over ${(to - from) / 1000} s; peak ${peak}/s; mean ${(reads.length / ((to - from) / 1000)).toFixed(2)}/s`)
    assert.ok(peak <= 8, `peak ${peak} reads/s`)
  })

  criterion('P0-24', 'threads.timeline and experimental_headState are never called', async () => {
    const heavy = e2e.fake.calls.filter((c) => FakeBb.isHeavyRead(c.path))
    assert.deepEqual(heavy.map((c) => c.path), [])
  })

  criterion('P0-24', 'no full re-list more often than every 5 min', async ({ note }) => {
    // A full sweep = threads.list without a threadIds filter, offset 0.
    const sweeps = e2e.fake.calls.filter((c) => c.path === 'threads.list' && (c.args as { threadIds?: unknown; offset?: number }).threadIds === undefined && ((c.args as { offset?: number }).offset ?? 0) === 0)
    const times = sweeps.map((c) => c.at)
    const gaps = times.slice(1).map((t, i) => t - times[i]!)
    note(`full sweeps at +${times.map((t) => Math.round((t - (times[0] ?? t)) / 1000)).join(' s, +')} s`)
    assert.ok(gaps.every((g) => g >= 5 * M - 1_000), `sweep gaps ${gaps.map((g) => Math.round(g / 1000)).join(', ')} s`)
  })

  criterion('P0-24', 'reads outside the viewport cost nothing', async ({ note }) => {
    const outside = new Set(ids.slice(6))
    const reads = e2e.fake.callsBetween(from, to).filter((c) => DETAIL.includes(c.path) && outside.has((c.args as { threadId?: string }).threadId ?? ''))
    note(`detail reads for the 6 threads outside the viewport (incl. the warm top 3): ${reads.length}`)
    // The top 3 ranked running families stay warm for the peek (SPEC §10.5), so allow them.
    const threads = new Set(reads.map((c) => (c.args as { threadId: string }).threadId))
    assert.ok(threads.size <= 3, `${threads.size} threads outside the viewport were read: ${[...threads].join(', ')}`)
  })

  criterion('P0-24', '`status --json` exposes the counters', async ({ note }) => {
    const model = statusJson.model as Record<string, unknown> | undefined
    note(`status.model = ${JSON.stringify(model)}`)
    assert.ok(model, 'model counters')
    for (const key of ['eventsPerSec', 'detailReadsPerSec', 'detailReadsQueued', 'detailReadsDropped', 'patchesPerSec']) {
      assert.equal(typeof model[key], 'number', key)
    }
    assert.ok((model.detailReadsPerSec as number) <= 8)
  })
})
