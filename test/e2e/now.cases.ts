// P0-13 «Сейчас»: MCP service + verb + object, the outbound ↗, ≤ 1 change per 2 s per row, «Молчит N мин», hourglass.
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { item } from '../../src/demo/payloads.ts'
import { findScenario, M, S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'
import type { NowLine, Snapshot } from '../../src/contract/v1.ts'

const criterion = evidenceFile(import.meta.filename)

describe('P0-13 «Сейчас» lines', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot()
    await e2e.fake.spawn({ id: 'thr_asana', title: 'ops: Перенести просроченные задачи Asana', status: 'active', providerId: 'claude-code' })
    await e2e.fake.spawn({ id: 'thr_slack', title: 'ops: Сводка в #ops', status: 'active' })
    await e2e.fake.spawn({ id: 'thr_busy', title: 'feat: Много шагов', status: 'active' })
    await e2e.advance(2 * S)
    // The helper shows these rows (panel), so the plugin may read their detail (SPEC §10.5).
    await e2e.helper!.viewport({ surface: 'panel', familyIds: ['thr_asana', 'thr_slack', 'thr_busy'] })
    await e2e.fake.work('thr_asana', item.mcp('asana', 'move_task', { name: 'Счёт Kalinka', due_on: '2026-12-12' }))
    await e2e.fake.work('thr_slack', item.mcp('slack', 'chat_postMessage', { channel: '#ops', text: 'Сводка за день' }))
    await e2e.advance(5 * S)
  })
  after(async () => {
    await e2e.close()
  })

  const now = (id: string): NowLine | null | undefined => e2e.helper!.family(id)?.now

  criterion('P0-13', 'an Asana MCP call reads «Asana: переносит «Счёт Kalinka»»', async ({ note }) => {
    const line = now('thr_asana')
    note(`thr_asana now = ${JSON.stringify(line)}`)
    assert.equal(line?.verb, 'tool')
    assert.equal(line?.service, 'Asana')
    assert.equal(line?.toolVerb, 'move')
    assert.match(line?.arg ?? '', /Счёт Kalinka/)
  })

  criterion('P0-13', 'a Slack send reads «Slack: отправляет ↗» (outbound)', async ({ note }) => {
    const line = now('thr_slack')
    note(`thr_slack now = ${JSON.stringify(line)}`)
    assert.equal(line?.verb, 'tool')
    assert.equal(line?.service, 'Slack')
    assert.equal(line?.toolVerb, 'send')
    assert.equal(line?.outbound, true)
  })

  criterion('P0-13', 'a row changes its line at most once per 2 s', async ({ note }) => {
    const started = Date.now()
    const items = [item.read('a.ts'), item.edit('b.ts'), item.command('npm test'), item.search('timeout'), item.fetch('example.com'), item.think()]
    for (let i = 0; i < 40; i += 1) {
      await e2e.fake.work('thr_busy', items[i % items.length]!)
      await e2e.advance(250)
    }
    await e2e.advance(3 * S)
    const changes: number[] = []
    let last = ''
    for (const p of e2e.helper!.patches.filter((x) => x.at >= started)) {
      for (const op of p.value.ops) {
        if (op.op !== 'family' || op.family.id !== 'thr_busy') continue
        const text = JSON.stringify(op.family.now)
        if (text !== last) {
          changes.push(p.at)
          last = text
        }
      }
    }
    const gaps = changes.slice(1).map((t, i) => t - changes[i]!)
    note(`${changes.length} line changes in ${(Date.now() - started) / 1000} s; min gap ${gaps.length ? Math.min(...gaps) : '—'} ms`)
    assert.ok(changes.length >= 2, 'the line does change')
    assert.ok(gaps.every((g) => g >= 1_750), `gaps ${gaps.join(', ')} ms (≥ 2 s minus one 250 ms flush)`)
  })
})

describe('P0-13 silence', () => {
  let e2e: E2E
  const captures = new Map<string, Snapshot>()
  before(async () => {
    e2e = await E2E.boot()
    await e2e.play(findScenario('stall')!, (step) => {
      if (step.capture !== undefined && e2e.helper?.snapshot) captures.set(step.capture, structuredClone(e2e.helper.snapshot))
    })
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-13', 'after stallMinutes a row says «Молчит N мин · последнее: …»', async ({ note }) => {
    const snap = captures.get('stalled')!
    const rows = ['thr_s1', 'thr_s2', 'thr_s3'].map((id) => snap.families.find((f) => f.id === id))
    for (const f of rows) note(`${f?.id}: state ${f?.state}, now ${JSON.stringify(f?.now)}`)
    for (const f of rows) {
      assert.ok(f, 'family present')
      assert.equal(f.state, 'stalled')
      assert.equal(f.now?.verb, 'silent')
      assert.ok((f.now?.minutes ?? 0) >= 8, `minutes ${f.now?.minutes}`)
      assert.ok(f.now?.last !== undefined, '«последнее: …»')
    }
    const working = captures.get('working')!
    assert.ok(working.families.every((f) => f.state !== 'stalled'), 'not stalled after 2 min')
  })

  criterion('P0-13', 'when every running family is silent the right ear shows the hourglass', async ({ note }) => {
    const snap = captures.get('stalled')!
    note(`right ear: ${JSON.stringify(snap.ears.right)}`)
    assert.deepEqual(snap.ears.right, { kind: 'stalled', count: 3 })
    assert.equal(captures.get('working')!.ears.right.kind, 'work')
  })

  criterion('P0-13', 'a new item ends the silence', async () => {
    await e2e.fake.work('thr_s1', item.edit('crawler.ts'))
    await e2e.advance(4 * S)
    assert.notEqual(e2e.helper!.family('thr_s1')?.state, 'stalled')
    assert.equal(e2e.helper!.snapshot!.ears.right.kind, 'work', 'one family moves → the ring is back')
    await e2e.advance(1 * M)
  })
})
