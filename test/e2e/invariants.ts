// Semantic invariants of a domovoy.v1 snapshot beyond its schema (SPEC §4.2, §6.2, §6.6, §10.4, §10.6).
// Owned by WP-7. Used on the contract fixtures (test/contract.test.ts) and on every snapshot the real plugin
// produced in the demo recordings (test/e2e/demo.test.ts), so the views can rely on them.
import type { Snapshot, Transient } from '../../src/contract/v1.ts'

const LADDER_ORDER = { done: 0, live: 1, queued: 2, needs: 3, failed: 4 } as const

export function snapshotInvariants(s: Snapshot): string[] {
  const out: string[] = []
  const familyIds = new Set<string>()
  for (const [i, f] of s.families.entries()) {
    if (familyIds.has(f.id)) out.push(`family ${f.id} twice`)
    familyIds.add(f.id)
    if (f.rank !== i) out.push(`family ${f.id} rank ${f.rank} at position ${i}`)
    if ((f.ladder === null) !== (f.rollup === null)) out.push(`family ${f.id}: ladder and rollup must both be set or both null`)
    if (f.ladder !== null) {
      if (f.ladder.length > 24) out.push(`family ${f.id}: ladder > 24`)
      const ranks = f.ladder.map((seg) => LADDER_ORDER[seg])
      if (ranks.some((r, k) => k > 0 && r < ranks[k - 1]!)) out.push(`family ${f.id}: ladder not sorted done → live → queued → needs → failed`)
    }
    if (f.rollup !== null) {
      const parts = f.rollup.done + f.rollup.live + f.rollup.needs + f.rollup.failed + f.rollup.queued
      if (parts > f.rollup.total) out.push(`family ${f.id}: roll-up parts ${parts} > total ${f.rollup.total}`)
    }
    if (f.members.length > 8) out.push(`family ${f.id}: ${f.members.length} members > 8`)
    if ((f.lane === 'done') !== (f.state === 'done')) out.push(`family ${f.id}: lane ${f.lane} vs state ${f.state}`)
    if ((f.lane === 'idle') !== (f.state === 'idle')) out.push(`family ${f.id}: lane ${f.lane} vs state ${f.state}`)
    if (f.state === 'failed' && f.lane !== 'needs') out.push(`family ${f.id}: a failed family belongs in «Ждут»`)
  }
  const firstIdle = s.families.findIndex((f) => f.lane === 'idle')
  if (firstIdle >= 0) {
    const tail = s.families.slice(firstIdle)
    if (tail.some((f) => f.lane !== 'idle')) out.push('idle roots must come after the ranked families')
    if (tail.length > 10) out.push(`${tail.length} idle roots > 10`)
  }

  const requestIds = new Set<string>()
  for (const [i, r] of s.requests.entries()) {
    if (requestIds.has(r.id)) out.push(`request ${r.id} twice`)
    requestIds.add(r.id)
    if (i > 0 && Date.parse(r.createdAt) < Date.parse(s.requests[i - 1]!.createdAt)) out.push(`requests not oldest first at ${r.id}`)
    if (!familyIds.has(r.familyId)) out.push(`request ${r.id}: family ${r.familyId} not in the snapshot`)
  }
  for (const f of s.families) {
    const mine = s.requests.filter((r) => r.familyId === f.id).map((r) => r.id).sort()
    const listed = [...f.requestIds].sort()
    if (JSON.stringify(mine) !== JSON.stringify(listed)) out.push(`family ${f.id}: requestIds ${listed.join(',')} ≠ its requests ${mine.join(',')}`)
  }

  if (s.counts.requests !== s.requests.length) out.push(`counts.requests ${s.counts.requests} ≠ ${s.requests.length}`)
  const oldest = s.requests[0]
  if (oldest !== undefined) {
    if (s.ears.left.kind !== 'needs') out.push(`left ear ${s.ears.left.kind} with ${s.requests.length} pending requests`)
    else {
      if (s.ears.left.count !== s.requests.length) out.push(`left ear count ${s.ears.left.count} ≠ ${s.requests.length} requests`)
      if (s.ears.left.glyph !== oldest.kind) out.push(`left ear glyph ${s.ears.left.glyph} ≠ oldest request kind ${oldest.kind}`)
    }
  } else if (s.ears.left.kind === 'needs') out.push('left ear needs without requests')
  if (s.state.settings.showWork === 'always') {
    const working = s.families.filter((f) => f.lane === 'working').length
    if (working === 0 && s.ears.right.kind !== 'none') out.push(`right ear ${s.ears.right.kind} with nothing working`)
    if (working > 0 && s.ears.right.kind === 'none') out.push(`right ear empty with ${working} working families`)
    if (s.ears.right.kind !== 'none' && s.ears.right.count !== working) out.push(`right ear count ${s.ears.right.count} ≠ ${working} working families`)
  }
  const quietActive = s.state.quietUntil !== null && Date.parse(s.state.quietUntil) > Date.parse(s.now)
  if (quietActive !== s.ears.quiet) out.push(`ears.quiet ${s.ears.quiet} but quietUntil ${s.state.quietUntil}`)
  return out
}

/** A transient must reference only what the helper already has (else it cannot render it). */
export function transientRefs(t: Transient, s: Snapshot | null): string[] {
  if (s === null) return [`${t.kind} ${t.id} before any snapshot`]
  if (t.kind === 'alert') {
    const missing = t.requestIds.filter((id) => !s.requests.some((r) => r.id === id))
    return missing.length === 0 ? [] : [`alert ${t.id} names requests the helper does not have: ${missing.join(', ')}`]
  }
  if (t.kind === 'failure' && !s.families.some((f) => f.id === t.familyId)) return [`failure ${t.id}: family ${t.familyId} unknown to the helper`]
  return []
}
