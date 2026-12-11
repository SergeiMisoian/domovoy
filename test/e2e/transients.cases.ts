// P0-14 Итог batching, P0-15 the 1.2 s read gate and bbFrontmost, P0-16 the away digest, P0-17 quiet — end to end,
// in virtual time (fake bb → real plugin → fake helper over /v1/stream).
import assert from 'node:assert/strict'
import { after, before, describe } from 'node:test'
import { ask, results } from '../../src/demo/payloads.ts'
import { findScenario, M, S } from '../../src/demo/scenario.ts'
import { evidenceFile } from './criteria.ts'
import { E2E } from './harness.ts'
import type { Snapshot } from '../../src/contract/v1.ts'

const criterion = evidenceFile(import.meta.filename)

criterion('P0-14', 'one toast including the last family even when no work remains', async ({ note }) => {
  const e2e = await E2E.boot()
  try {
    await e2e.play(findScenario('toast-batch')!)
    const toasts = e2e.helper!.transientsOf('toast')
    note(JSON.stringify(toasts.map(({ at, value }) => ({ at, count: value.items.length, cue: value.cue }))))
    assert.equal(toasts.length, 1)
    assert.equal(toasts[0]!.value.cue, 'done')
    assert.deepEqual(toasts[0]!.value.items.map((item) => item.familyId).sort(), ['thr_bridge', 'thr_landing', 'thr_overdue'])
  } finally {
    await e2e.close()
  }
})

describe('P0-14 three completions within 20 s while another family runs', () => {
  let e2e: E2E
  let toasted: Snapshot | null = null
  before(async () => {
    e2e = await E2E.boot({ seed: (bb) => bb.seed([{ id: 'thr_ongoing', title: 'В работе', status: 'active' }]) })
    await e2e.play(findScenario('toast-batch')!, (step) => {
      if (step.capture === 'toasted' && e2e.helper?.snapshot) toasted = structuredClone(e2e.helper.snapshot)
    })
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-14', 'one toast with 3 items and one cue', async ({ note }) => {
    const toasts = e2e.helper!.transientsOf('toast')
    note(`toasts: ${toasts.length}; items: ${toasts.map((t) => t.value.items.length).join(', ')}; cues: ${toasts.map((t) => t.value.cue).join(', ')}`)
    assert.equal(toasts.length, 1, 'one toast')
    assert.deepEqual(toasts[0]!.value.items.map((i) => i.familyId).sort(), ['thr_bridge', 'thr_landing', 'thr_overdue'])
    assert.equal(toasts[0]!.value.cue, 'done', 'one «Готово» cue')
  })

  criterion('P0-14', 'Итог lines ≤ 160 characters with facts (PR link, duration)', async ({ note }) => {
    const items = e2e.helper!.transientsOf('toast').flatMap((t) => t.value.items)
    for (const i of items) note(`${i.familyId}: «${i.result.line}» · ${JSON.stringify(i.result.facts)}`)
    assert.equal(items.length, 3)
    for (const i of items) {
      assert.ok(i.result.line.length > 0 && i.result.line.length <= 160, `${i.familyId} line length ${i.result.line.length}`)
      assert.ok(!/\*\*|`|^#|\[[^\]]*\]\(/.test(i.result.line), `${i.familyId}: Markdown stripped`)
    }
    const bridge = items.find((i) => i.familyId === 'thr_bridge')!
    assert.equal(bridge.result.facts.link?.label, 'PR #412')
    assert.match(bridge.result.facts.link?.url ?? '', /pull\/412$/)
    const landing = items.find((i) => i.familyId === 'thr_landing')!
    assert.equal(landing.result.facts.link?.label, 'MR !88')
    assert.ok(items.some((i) => i.result.facts.durationMs !== null), 'a duration fact')
  })

  criterion('P0-14', 'the toast folds into the left-ear ✓ count', async ({ note }) => {
    assert.ok(toasted)
    note(`left ear after the toast: ${JSON.stringify(toasted.ears.left)}`)
    assert.deepEqual(toasted.ears.left, { kind: 'done', count: 3 })
    assert.equal(toasted.counts.done, 3)
  })
})

describe('P0-15 the 1.2 s read gate and bb frontmost', () => {
  let e2e: E2E
  before(async () => {
    e2e = await E2E.boot()
    await e2e.fake.spawn({ id: 'thr_gate', title: 'ops: Выкатить лендинг', status: 'active' })
    await e2e.fake.spawn({ id: 'thr_open', title: 'fix: Таймзоны', status: 'active' })
    await e2e.fake.spawn({ id: 'thr_front', title: 'docs: README', status: 'active' })
    await e2e.advance(3 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-15', 'reading the thread within 1.2 s cancels the nod, alert and cue; the ears still count it', async ({ note }) => {
    const before = e2e.helper!.transients.length
    await e2e.fake.ask('thr_gate', ask.question(), { id: 'int_gated' })
    await e2e.advance(600)
    await e2e.fake.read('thr_gate')
    await e2e.advance(6 * S)
    const alerts = e2e.helper!.transients.slice(before).filter((t) => t.value.kind === 'alert')
    note(`alerts after a read at +0.6 s: ${alerts.length}`)
    assert.equal(alerts.length, 0, 'no alert, nod or knock')
    const snap = e2e.helper!.snapshot!
    assert.ok(snap.requests.some((r) => r.id === 'int_gated'), 'the request is still listed')
    assert.equal(snap.ears.left.kind, 'needs', 'the left ear counts it')
  })

  criterion('P0-15', 'without a read the alert arrives after the 1.2 s gate (≤ 1.2 s + 2 s batching)', async ({ note }) => {
    const asked = Date.now()
    await e2e.fake.ask('thr_open', ask.command('npm run migrate'), { id: 'int_open' })
    const arrived = await e2e.until(() => e2e.helper!.transients.some((t) => t.value.kind === 'alert' && t.value.requestIds.includes('int_open')), 8 * S)
    assert.ok(arrived, 'an alert arrives')
    const alert = e2e.helper!.transients.find((t) => t.value.kind === 'alert' && t.value.requestIds.includes('int_open'))!
    const latency = alert.at - asked
    note(`alert latency ${latency} ms (virtual); cue ${alert.value.kind === 'alert' ? alert.value.cue : ''}`)
    assert.ok(latency >= 1_200, `not before the gate (${latency} ms)`)
    assert.ok(latency <= 3_400, `within gate + batch window (${latency} ms)`)
  })

  criterion('P0-15', 'completion cues are silent while bb is frontmost', async ({ note }) => {
    await e2e.helper!.presence({ bbFrontmost: true })
    await e2e.advance(200)
    const before = e2e.helper!.transients.length
    await e2e.fake.finish('thr_front', results.short)
    await e2e.advance(40 * S)
    const toasts = e2e.helper!.transients.slice(before).filter((t) => t.value.kind === 'toast')
    note(`toasts while bb is frontmost: ${toasts.length}, cues: ${toasts.map((t) => (t.value.kind === 'toast' ? t.value.cue : '')).join(', ')}`)
    assert.ok(toasts.every((t) => t.value.kind === 'toast' && t.value.cue === null), 'no «Готово» cue')
    await e2e.helper!.presence({ bbFrontmost: false })
  })
})

describe('P0-16 away ≥ 60 s: one digest, ≤ 1 cue, no replays', () => {
  let e2e: E2E
  let unlockAt = 0
  let lockAt = 0
  let digestSnap: Snapshot | null = null
  before(async () => {
    e2e = await E2E.boot()
    await e2e.play(findScenario('away')!, (step) => {
      if (step.label === 'the screen locks') lockAt = Date.now()
      if (step.label === 'unlock') unlockAt = Date.now()
      if (step.capture === 'digest' && e2e.helper?.snapshot) digestSnap = structuredClone(e2e.helper.snapshot)
    })
    await e2e.advance(10 * S)
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-16', 'nothing individual while away', async ({ note }) => {
    const during = e2e.helper!.transients.filter((t) => t.at > lockAt && t.at < unlockAt)
    note(`transients while away: ${during.map((t) => t.value.kind).join(', ') || 'none'}`)
    assert.deepEqual(during.map((t) => t.value.kind), [])
    assert.ok(digestSnap)
    assert.equal(digestSnap.counts.requests, 2, 'the ears kept counting')
  })

  criterion('P0-16', 'one «Пока вас не было» digest with the counts, at most one cue, no replay', async ({ note }) => {
    const afterUnlock = e2e.helper!.transients.filter((t) => t.at >= unlockAt)
    note(`after unlock: ${afterUnlock.map((t) => `${t.value.kind}${t.value.kind === 'digest' ? ` ${JSON.stringify(t.value.counts)} awayMs=${t.value.awayMs} cue=${t.value.cue}` : ''}`).join('; ')}`)
    const digests = afterUnlock.filter((t) => t.value.kind === 'digest')
    assert.equal(digests.length, 1, 'one digest')
    const digest = digests[0]!.value
    assert.ok(digest.kind === 'digest')
    assert.deepEqual(digest.counts, { needs: 2, done: 3, failed: 0 })
    assert.ok(digest.awayMs >= 60_000 && digest.awayMs <= 4 * M, `awayMs ${digest.awayMs}`)
    assert.equal(digest.cue, 'knock')
    const cues = afterUnlock.filter((t) => 'cue' in t.value && t.value.cue !== null)
    assert.ok(cues.length <= 1, `≤ 1 cue (${cues.length})`)
    assert.deepEqual(afterUnlock.filter((t) => t.value.kind !== 'digest').map((t) => t.value.kind), [], 'no individual replays')
  })
})

describe('P0-17 quiet', () => {
  let e2e: E2E
  let quietSnap: Snapshot | null = null
  let offAt = 0
  before(async () => {
    e2e = await E2E.boot()
    await e2e.play(findScenario('quiet')!, (step) => {
      if (step.capture === 'quiet' && e2e.helper?.snapshot) quietSnap = structuredClone(e2e.helper.snapshot)
      if (step.label === 'quiet off') offAt = Date.now()
    })
  })
  after(async () => {
    await e2e.close()
  })

  criterion('P0-17', 'no sound, nod, alert or toast in quiet; the ears keep updating with the moon', async ({ note }) => {
    const during = e2e.helper!.transients.filter((t) => t.at < offAt)
    note(`transients in quiet: ${during.map((t) => t.value.kind).join(', ') || 'none'}`)
    assert.deepEqual(during.map((t) => t.value.kind), [])
    assert.ok(quietSnap)
    assert.equal(quietSnap.ears.quiet, true, 'the moon')
    assert.equal(quietSnap.ears.left.kind, 'needs', 'the request is counted')
    assert.ok(quietSnap.state.quietUntil !== null)
  })

  criterion('P0-17', 'ending quiet shows the digest', async ({ note }) => {
    const digests = e2e.helper!.transientsOf('digest').filter((t) => t.at >= offAt)
    note(`digests after quiet: ${digests.map((d) => JSON.stringify(d.value.counts)).join(', ')}`)
    assert.equal(digests.length, 1)
    assert.deepEqual(digests[0]!.value.counts, { needs: 1, done: 1, failed: 0 })
  })
})
