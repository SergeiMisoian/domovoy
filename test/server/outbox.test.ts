// The per-connection outbox (SPEC §10.4 "Patches", §10.6 "Revisions"): ≤ 4 Hz on the wire, merged patches with a
// consecutive wire rev, stale model patches dropped after a snapshot, transients after the patch that carries their
// request, one send per transient id, the 200-op cap.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { snapshotCalm, transientAlert, transientToastSingle } from '../../src/contract/fixtures.ts'
import { MAX_PATCH_OPS, Outbox, PATCH_INTERVAL_MS } from '../../src/bridge/outbox.ts'
import type { Patch, PatchOp, ServerMessage, Snapshot } from '../../src/contract/v1.ts'
import { manualTimers } from './support.ts'

const op = (id: string): PatchOp => ({ op: 'familyRemove', id })
const patch = (rev: number, ...ids: string[]): Patch => ({ type: 'patch', rev, ops: ids.map(op) })

function setup(snapshot: Snapshot = snapshotCalm) {
  const timers = manualTimers()
  const sent: Array<ServerMessage & { at: number }> = []
  let current = snapshot
  const outbox = new Outbox({
    send: (m) => {
      sent.push({ ...m, at: timers.now() } as ServerMessage & { at: number })
      return true
    },
    snapshot: () => current,
    timers,
  })
  return { timers, sent, outbox, setSnapshot: (s: Snapshot) => (current = s) }
}

describe('Outbox', () => {
  it('passes single patches through with the model rev when they are ≥ 250 ms apart', () => {
    const t = setup()
    t.outbox.sendSnapshot()
    const r = snapshotCalm.rev
    t.outbox.pushPatch(patch(r + 1, 'a'))
    t.timers.advance(300)
    t.outbox.pushPatch(patch(r + 2, 'b'))
    assert.deepEqual(t.sent.map((m) => [m.type, 'rev' in m ? m.rev : null]), [['snapshot', r], ['patch', r + 1], ['patch', r + 2]])
  })

  it('merges a burst into one patch per 250 ms with consecutive wire revs (≤ 4 Hz)', () => {
    const t = setup()
    t.outbox.sendSnapshot()
    const r = snapshotCalm.rev
    for (let i = 1; i <= 20; i += 1) {
      t.outbox.pushPatch(patch(r + i, `f${i}`))
      t.timers.advance(50)
    }
    t.timers.advance(1_000)
    const patches = t.sent.filter((m): m is Extract<ServerMessage, { type: 'patch' }> & { at: number } => m.type === 'patch')
    assert.ok(patches.length <= 6, `${patches.length} patches for 1 s of 20 Hz input`)
    patches.forEach((p, i) => assert.equal(p.rev, r + 1 + i, 'wire revs are consecutive'))
    for (let i = 1; i < patches.length; i += 1) assert.ok((patches[i]?.at ?? 0) - (patches[i - 1]?.at ?? 0) >= PATCH_INTERVAL_MS)
    // Nothing lost, order kept.
    assert.deepEqual(patches.flatMap((p) => p.ops.map((o) => (o.op === 'familyRemove' ? o.id : ''))), Array.from({ length: 20 }, (_, i) => `f${i + 1}`))
    assert.ok(t.outbox.stats.patchesMerged > 0)
  })

  it('drops model patches already contained in the last snapshot; a resync resets the wire rev', () => {
    const t = setup()
    t.outbox.sendSnapshot()
    const r = snapshotCalm.rev
    t.outbox.pushPatch(patch(r, 'old'))
    assert.equal(t.outbox.stats.stalePatchesDropped, 1)
    t.outbox.pushPatch(patch(r + 1, 'a'))
    t.outbox.pushPatch(patch(r + 2, 'b'))
    t.setSnapshot({ ...snapshotCalm, rev: r + 5 })
    t.outbox.sendSnapshot()
    t.outbox.pushPatch(patch(r + 4, 'stale'))
    t.outbox.pushPatch(patch(r + 6, 'c'))
    t.timers.advance(1_000)
    const tail = t.sent.slice(-2)
    assert.deepEqual(tail.map((m) => [m.type, 'rev' in m ? m.rev : null]), [['snapshot', r + 5], ['patch', r + 6]])
  })

  it('holds a transient behind a held patch so the alert never precedes its request; one send per id', () => {
    const t = setup()
    t.outbox.sendSnapshot()
    const r = snapshotCalm.rev
    t.outbox.pushPatch(patch(r + 1, 'a'))
    t.outbox.pushPatch(patch(r + 2, 'b'))
    t.outbox.pushTransient(transientAlert)
    assert.deepEqual(t.sent.map((m) => m.type), ['snapshot', 'patch'])
    t.timers.advance(PATCH_INTERVAL_MS)
    assert.deepEqual(t.sent.map((m) => m.type), ['snapshot', 'patch', 'patch', 'transient'])
    t.outbox.pushTransient(transientAlert)
    t.outbox.pushTransient(transientToastSingle)
    assert.deepEqual(t.sent.map((m) => m.type), ['snapshot', 'patch', 'patch', 'transient', 'transient'])
    assert.equal(t.outbox.stats.transientRepeatsDropped, 1)
  })

  it('sends a snapshot instead of a patch over the 200-op cap', () => {
    const t = setup()
    t.outbox.sendSnapshot()
    const r = snapshotCalm.rev
    t.outbox.pushPatch(patch(r + 1, 'x'))
    for (let i = 0; i < 3; i += 1) t.outbox.pushPatch(patch(r + 2 + i, ...Array.from({ length: 80 }, (_, j) => `f${i}-${j}`)))
    t.timers.advance(PATCH_INTERVAL_MS)
    assert.deepEqual(t.sent.map((m) => m.type), ['snapshot', 'patch', 'snapshot'])
    assert.ok(MAX_PATCH_OPS === 200)
  })

  it('sends nothing before the first snapshot or after close', () => {
    const t = setup()
    t.outbox.pushPatch(patch(999, 'a'))
    t.outbox.pushTransient(transientAlert)
    assert.equal(t.sent.length, 0)
    t.outbox.sendSnapshot()
    t.outbox.close()
    t.outbox.pushPatch(patch(snapshotCalm.rev + 1, 'a'))
    assert.equal(t.sent.length, 1)
  })
})
