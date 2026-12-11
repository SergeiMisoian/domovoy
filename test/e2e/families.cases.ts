// P0-09 families and P0-10 fan-out density, end to end (fake bb → real plugin → fake helper over /v1/stream).
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { findScenario } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'
import type { Family, Snapshot } from '../../src/contract/v1.ts'

const criterion = evidenceFile(import.meta.filename)

describe('P0-09 a 6-child fan-out is one family', () => {
  let e2e: E2E
  const captures = new Map<string, Snapshot>()
  const scenario = findScenario('fan-out-6')!

  before(async () => {
    e2e = await E2E.boot()
    await e2e.play(scenario, (step) => {
      if (step.capture !== undefined && e2e.helper?.snapshot) captures.set(step.capture, structuredClone(e2e.helper.snapshot))
    })
  })
  after(async () => {
    await e2e.close()
  })

  const ocr = (name: string): Family => {
    const snap = captures.get(name)
    assert.ok(snap, `capture ${name}`)
    const family = snap.families.find((f) => f.id === 'thr_ocr')
    assert.ok(family, `the root is a family in ${name}`)
    return family
  }

  criterion('P0-09', 'one row with a 6-segment ladder; no child is a top-level row', async ({ note }) => {
    for (const name of ['six', 'hoisted', 'child-failed']) {
      const top = captures.get(name)!.families.filter((f) => f.id.startsWith('thr_ocr'))
      assert.deepEqual(top.map((f) => f.id), ['thr_ocr'], `${name}: one top-level row`)
    }
    const family = ocr('six')
    note(`ladder with 6 children: ${family.ladder?.join(' ')}`)
    assert.equal(family.ladder?.length, 6, 'one ladder segment per child')
    assert.equal(family.rollup?.total, 6)
    const later = ocr('hoisted')
    assert.equal(later.ladder?.length, later.rollup?.total, 'ladder and roll-up agree once a grandchild exists')
  })

  criterion('P0-09', 'a grandchild question is hoisted with a breadcrumb; the family points at it', async ({ note }) => {
    const snap = captures.get('hoisted')!
    const request = snap.requests.find((r) => r.id === 'int_license')
    assert.ok(request, 'the grandchild request is in «Ждут вас»')
    note(`breadcrumb: ${request.breadcrumb.map((c) => c.title.text).join(' › ')}`)
    assert.ok(request.breadcrumb.length >= 2, 'breadcrumb root › child')
    assert.equal(request.breadcrumb[0]?.threadId, 'thr_ocr')
    assert.equal(request.familyId, 'thr_ocr')
    assert.ok(ocr('hoisted').requestIds.includes('int_license'), '↩ on the family opens that child card (requestIds)')
    assert.equal(snap.ears.left.kind, 'needs')
    const alerts = e2e.helper!.transientsOf('alert').filter((t) => t.value.requestIds.includes('int_license'))
    assert.equal(alerts.length, 1, 'a child request blocks work: exactly one alert')
    assert.equal(alerts[0]?.value.cue, 'knock')
    assert.equal(alerts[0]?.value.nod, true)
  })

  criterion('P0-09', 'a single child failure is silent (coral segment only)', async ({ note }) => {
    const family = ocr('child-failed')
    note(`ladder after the failure: ${family.ladder?.join(' ')}`)
    assert.ok(family.ladder?.includes('failed'), 'a failed segment')
    assert.notEqual(family.state, 'failed', 'a partial child failure does not fail the family')
    const failures = e2e.helper!.transientsOf('failure')
    assert.equal(failures.length, 0, `no failure transient (got ${failures.map((f) => f.value.familyId).join(', ')})`)
  })

  criterion('P0-09', 'finishing the family gives one toast and one «Готово» cue; children never chime', async ({ note }) => {
    const toasts = e2e.helper!.transientsOf('toast')
    const items = toasts.flatMap((t) => t.value.items.map((i) => i.familyId))
    note(`toasts: ${toasts.length}, items: ${items.join(', ')}`)
    assert.equal(items.filter((id) => id === 'thr_ocr').length, 1, 'one toast item for the family')
    assert.deepEqual(items.filter((id) => id.startsWith('thr_ocr_')), [], 'no toast for a child')
    assert.equal(toasts.filter((t) => t.value.cue === 'done').length, 1, 'one «Готово» cue')
    const done = ocr('done')
    assert.equal(done.state, 'done')
    assert.equal(done.lane, 'done')
    assert.ok(done.result !== null && done.result.line.length > 0 && done.result.line.length <= 160, 'Итог line ≤ 160')
  })
})

describe('P0-10 10 running families including a 24-child fan-out', () => {
  let e2e: E2E
  let snap: Snapshot | null = null
  const scenario = findScenario('fanout-24')!

  before(async () => {
    e2e = await E2E.boot({ seed: scenario.seed })
    await e2e.play(scenario, (step) => {
      if (step.capture === 'busy' && e2e.helper?.snapshot) snap = structuredClone(e2e.helper.snapshot)
    })
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-10', '«В работе» has ≤ 10 rows; no child appears as a top-level row', async ({ note }) => {
    assert.ok(snap)
    const working = snap.families.filter((f) => f.lane === 'working')
    note(`«В работе»: ${working.length} rows; all families: ${snap.families.length}`)
    assert.ok(working.length <= 10, `${working.length} rows`)
    assert.ok(working.some((f) => f.id === 'thr_judge'), 'the fan-out root is a row')
    const children = snap.families.filter((f) => f.id.startsWith('thr_judge_'))
    assert.deepEqual(children.map((f) => f.id), [], 'children stay inside their family')
    const judge = snap.families.find((f) => f.id === 'thr_judge')!
    assert.equal(judge.ladder?.length, 24, '24 segments')
    assert.equal(judge.rollup?.total, 24)
    assert.equal(judge.rollup?.done, 18)
    assert.equal(judge.rollup?.failed, 1)
    assert.ok(judge.members.length <= 8, '≤ 8 notable members')
    assert.ok(JSON.stringify(snap).length < 200_000, 'snapshot < 200 KB')
  })
})
