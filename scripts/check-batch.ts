import assert from 'node:assert/strict'
import { findScenario } from '../src/demo/scenario.ts'
import { E2E } from '../test/e2e/harness.ts'

const e2e = await E2E.boot()
try {
  await e2e.play(findScenario('toast-batch')!)
  const toasts = e2e.helper!.transientsOf('toast')
  const observed = toasts.map(({ at, value }) => ({ at, count: value.items.length, cue: value.cue }))
  console.log('P0-14', JSON.stringify(observed))
  assert.equal(toasts.length, 1, 'P0-14 one notification when the last running family finishes')
  assert.deepEqual(toasts[0]!.value.items.map((item) => item.familyId).sort(), ['thr_bridge', 'thr_landing', 'thr_overdue'])
  assert.equal(toasts[0]!.value.cue, 'done')
} finally {
  await e2e.close()
}
