// Families (SPEC §6.2, §6.6): the tree of visible threads, roll-up, the ladder, notable members and `more`. Pure.
// Owned by WP-1.
import type { MoreMembers, Rollup, Seg } from '../contract/v1.ts'
import { STATE_ORDER, type ThreadState } from './classify.ts'

export const MAX_LADDER = 24
export const MAX_MEMBERS = 8
const MAX_DEPTH = 64

export interface TreeNode {
  id: string
  parentId: string | null
}

export interface Tree {
  /** root id of every thread (a thread whose parent is unknown — archived, hidden, deleted — is a root) */
  rootOf: Map<string, string>
  /** depth below its root: 0 for a root, 1 for a child, … */
  depthOf: Map<string, number>
  /** direct children per thread, in input order */
  childrenOf: Map<string, string[]>
  /** every descendant of a root (any depth), depth-first */
  membersOf: Map<string, string[]>
  /** ancestors of a thread, root first (the breadcrumb) */
  ancestorsOf(id: string): string[]
  roots: string[]
}

/** Builds families from `parentThreadId` chains; orphans become roots; a parent cycle is cut at its smallest id. */
export function buildTree(nodes: Iterable<TreeNode>): Tree {
  const parent = new Map<string, string | null>()
  const order: string[] = []
  for (const node of nodes) {
    order.push(node.id)
    parent.set(node.id, node.parentId)
  }
  for (const id of order) {
    const p = parent.get(id) ?? null
    if (p === null || p === id || !parent.has(p)) parent.set(id, null)
  }
  // cut cycles (should never happen in bb; a bad row must not hang the model)
  for (const id of order) {
    const path: string[] = []
    const onPath = new Set<string>()
    let current: string | null = id
    while (current !== null && !onPath.has(current) && path.length <= MAX_DEPTH) {
      path.push(current)
      onPath.add(current)
      current = parent.get(current) ?? null
    }
    if (current !== null && onPath.has(current)) {
      const cycle = path.slice(path.indexOf(current))
      const cut = [...cycle].sort()[0]
      if (cut !== undefined) parent.set(cut, null)
    }
  }
  const rootOf = new Map<string, string>()
  const depthOf = new Map<string, number>()
  for (const id of order) {
    let current = id
    let depth = 0
    for (let p = parent.get(current) ?? null; p !== null && depth < MAX_DEPTH; p = parent.get(current) ?? null) {
      current = p
      depth += 1
    }
    rootOf.set(id, current)
    depthOf.set(id, depth)
  }
  const childrenOf = new Map<string, string[]>()
  for (const id of order) {
    const p = parent.get(id) ?? null
    if (p === null) continue
    const list = childrenOf.get(p)
    if (list === undefined) childrenOf.set(p, [id])
    else list.push(id)
  }
  const roots = order.filter((id) => parent.get(id) === null)
  const membersOf = new Map<string, string[]>()
  for (const root of roots) {
    const out: string[] = []
    const walk = (id: string, guard: number) => {
      if (guard > MAX_DEPTH) return
      for (const child of childrenOf.get(id) ?? []) {
        out.push(child)
        walk(child, guard + 1)
      }
    }
    walk(root, 0)
    membersOf.set(root, out)
  }
  const ancestorsOf = (id: string): string[] => {
    const out: string[] = []
    for (let p = parent.get(id) ?? null; p !== null && out.length < MAX_DEPTH; p = parent.get(p) ?? null) out.unshift(p)
    return out
  }
  return { rootOf, depthOf, childrenOf, membersOf, ancestorsOf, roots }
}

/** The ladder segment of a member state (SPEC §6.6): idle and done read as done; stalled reads as live. */
export function segmentOf(state: ThreadState): Seg {
  switch (state) {
    case 'needs':
      return 'needs'
    case 'failed':
      return 'failed'
    case 'running':
    case 'stalled':
      return 'live'
    case 'queued':
      return 'queued'
    default:
      return 'done'
  }
}

/** Roll-up over every descendant (the root itself is not a segment). */
export function rollupOf(states: readonly ThreadState[]): Rollup {
  const r: Rollup = { total: 0, done: 0, live: 0, needs: 0, failed: 0, queued: 0 }
  for (const state of states) {
    r.total += 1
    r[segmentOf(state)] += 1
  }
  return r
}

const SEG_ORDER: readonly Seg[] = ['done', 'live', 'queued', 'needs', 'failed']

/**
 * One segment per child, sorted done → live → queued → needs → failed. With more than 24 children the segments
 * become proportional groups (largest remainder, every non-empty group keeps at least one segment), 24 in total.
 */
export function ladderOf(r: Rollup): Seg[] {
  const counts = SEG_ORDER.map((seg) => r[seg])
  const total = counts.reduce((a, b) => a + b, 0)
  if (total === 0) return []
  let sizes: number[]
  if (total <= MAX_LADDER) sizes = counts
  else {
    const nonEmpty = counts.filter((n) => n > 0).length
    const exact = counts.map((n) => (n * MAX_LADDER) / total)
    sizes = exact.map((x, i) => ((counts[i] ?? 0) > 0 ? Math.max(1, Math.floor(x)) : 0))
    let sum = sizes.reduce((a, b) => a + b, 0)
    // hand out the remaining segments by largest remainder; take back from the largest group when over
    const order = exact
      .map((x, i) => ({ i, rem: x - Math.floor(x) }))
      .filter(({ i }) => (counts[i] ?? 0) > 0)
      .sort((a, b) => b.rem - a.rem || a.i - b.i)
    for (let k = 0; sum < MAX_LADDER && k < order.length * 4; k += 1) {
      const pick = order[k % order.length]
      if (pick === undefined) break
      sizes[pick.i] = (sizes[pick.i] ?? 0) + 1
      sum += 1
    }
    while (sum > MAX_LADDER && nonEmpty > 0) {
      const largest = sizes.indexOf(Math.max(...sizes))
      if ((sizes[largest] ?? 0) <= 1) break
      sizes[largest] = (sizes[largest] ?? 0) - 1
      sum -= 1
    }
  }
  const out: Seg[] = []
  SEG_ORDER.forEach((seg, i) => {
    for (let k = 0; k < (sizes[i] ?? 0); k += 1) out.push(seg)
  })
  return out
}

/** Notable member order (SPEC §6.6 expansion): needs, failed, stalled, running, queued; done/idle never. */
const NOTABLE: readonly ThreadState[] = ['needs', 'failed', 'stalled', 'running', 'queued']

export interface MemberCandidate {
  id: string
  state: ThreadState
  /** tie-break within a state: needs → request time asc, failed → newest first, stalled → longest silence, … */
  sortKey: number
}

/** Picks ≤ 8 notable members (not done first) and summarises the rest as `more`. */
export function pickMembers(
  candidates: readonly MemberCandidate[],
  limit = MAX_MEMBERS,
): { members: MemberCandidate[]; more: MoreMembers | null } {
  const notable = candidates
    .filter((c) => NOTABLE.includes(c.state))
    .sort((a, b) => NOTABLE.indexOf(a.state) - NOTABLE.indexOf(b.state) || a.sortKey - b.sortKey || (a.id < b.id ? -1 : 1))
  const members = notable.slice(0, limit)
  const shown = new Set(members.map((m) => m.id))
  const rest = candidates.filter((c) => !shown.has(c.id))
  if (rest.length === 0) return { members, more: null }
  const more: MoreMembers = { n: rest.length, done: 0, live: 0, queued: 0, failed: 0 }
  for (const c of rest) {
    const seg = segmentOf(c.state)
    if (seg === 'needs') continue // a hoisted request is never hidden in «ещё N»; counted in n only
    more[seg] += 1
  }
  return { members, more }
}

/** Index of a state in the urgency order (lower = more urgent). */
export const urgency = (state: ThreadState): number => STATE_ORDER.indexOf(state)
