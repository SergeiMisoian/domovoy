// Rank order (SPEC §6.2): ears, peek and panel all use it. Pure. Owned by WP-1.
//
//   class            order within the class
//   requests         oldest request first
//   failed families  newest failure first
//   stalled          longest silence first
//   running          latest activity first
//   queued           oldest first
//   done             newest first
//   idle             updatedAt descending
import type { FamilyState } from '../contract/v1.ts'
import { STATE_ORDER } from './classify.ts'

export const MAX_LIVE_FAMILIES = 60
export const MAX_IDLE_FAMILIES = 10

export interface RankFacts {
  id: string
  state: FamilyState
  /** oldest pending request in the family (needs) */
  oldestRequestAt: number | null
  /** when the root failed (failed) */
  failedAt: number
  /** newest item of the silent members (stalled): older = longer silence */
  lastItemAt: number
  /** newest activity of a live member (running) */
  lastActivityAt: number
  /** queued since (queued) / settled at (done) */
  since: number
  updatedAt: number
}

/** A single number that sorts ascending inside the family's class. */
export function sortKey(f: RankFacts): number {
  switch (f.state) {
    case 'needs':
      return f.oldestRequestAt ?? Number.MAX_SAFE_INTEGER
    case 'failed':
      return -f.failedAt
    case 'stalled':
      return f.lastItemAt
    case 'running':
      return -f.lastActivityAt
    case 'queued':
      return f.since
    case 'done':
      return -f.since
    default:
      return -f.updatedAt
  }
}

export function compareRank(a: RankFacts, b: RankFacts): number {
  return (
    STATE_ORDER.indexOf(a.state) - STATE_ORDER.indexOf(b.state) ||
    sortKey(a) - sortKey(b) ||
    (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
  )
}

/**
 * The snapshot's family list: ranked non-idle families (≤ 60), then the ≤ 10 most recent idle roots
 * («Спят · показать»). `isIdle` says which families belong to the «Спят» section.
 */
export function listFamilies<T extends RankFacts>(families: readonly T[], isIdle: (f: T) => boolean): T[] {
  const ranked = [...families].sort(compareRank)
  const live = ranked.filter((f) => !isIdle(f)).slice(0, MAX_LIVE_FAMILIES)
  const idle = ranked.filter(isIdle).slice(0, MAX_IDLE_FAMILIES)
  return [...live, ...idle]
}
