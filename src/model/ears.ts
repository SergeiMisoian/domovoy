// Ears, counts and hygiene (SPEC §4.2, §6.10, §10.4 «Ears»). Pure. Owned by WP-1.
import type { Counts, Ears, Family, Hygiene, Meter, Request } from '../contract/v1.ts'

export const FUEL_AMBER = 85
export const FUEL_CORAL = 95
export const STALE_DAYS = 14

export interface EarsFamily extends Pick<Family, 'state' | 'lane' | 'rollup' | 'since'> {
  /** every live member (running or stalled) is silent */
  liveStalled: boolean
}

export interface EarsInput {
  /** every family, not only the listed ones */
  families: readonly EarsFamily[]
  /** every pending request, oldest first */
  requests: readonly Pick<Request, 'kind'>[]
  now: number
  doneDecayMin: number
  usage: readonly Pick<Meter, 'usedPercent'>[] | null
  quiet: boolean
}

/**
 * Left ear «вам»: L1 requests (kind of the oldest, total count) > L2 failed roots > L3 unread done families younger
 * than `doneDecayMin` > none (the helper draws the dozing mark when the right ear has content).
 * Right ear «работа»: R1 working families with the static ring (Σdone/Σtotal over working families with children;
 * null = plain circle) > R2 hourglass when every working family is silent > none.
 */
export function computeEars(input: EarsInput): Ears {
  const failed = input.families.filter((f) => f.state === 'failed').length
  const decayMs = input.doneDecayMin * 60_000
  const freshDone = input.families.filter((f) => f.lane === 'done' && input.now - Date.parse(f.since) < decayMs).length
  const oldest = input.requests[0]
  const left: Ears['left'] =
    oldest !== undefined
      ? { kind: 'needs', glyph: oldest.kind, count: input.requests.length }
      : failed > 0
        ? { kind: 'failed', count: failed }
        : freshDone > 0
          ? { kind: 'done', count: freshDone }
          : { kind: 'none' }
  const working = input.families.filter((f) => f.lane === 'working')
  let right: Ears['right'] = { kind: 'none' }
  if (working.length > 0) {
    if (working.every((f) => f.liveStalled)) right = { kind: 'stalled', count: working.length }
    else {
      let total = 0
      let done = 0
      for (const f of working) {
        if (f.rollup === null || f.rollup.total === 0) continue
        total += f.rollup.total
        done += f.rollup.done
      }
      right = { kind: 'work', count: working.length, progress: total > 0 ? round3(done / total) : null }
    }
  }
  return { left, right, fuel: fuelOf(input.usage), quiet: input.quiet }
}

const round3 = (x: number) => Math.round(x * 1000) / 1000

/** Fuel line: any usage window ≥ 85 % (amber) / ≥ 95 % (coral). */
export function fuelOf(usage: readonly Pick<Meter, 'usedPercent'>[] | null): Ears['fuel'] {
  if (usage === null || usage.length === 0) return null
  const top = Math.max(...usage.map((m) => m.usedPercent))
  return top >= FUEL_CORAL ? 'coral' : top >= FUEL_AMBER ? 'amber' : null
}

export function computeCounts(families: readonly EarsFamily[], requests: number): Counts {
  const failed = families.filter((f) => f.state === 'failed').length
  const done = families.filter((f) => f.lane === 'done').length
  const workingFamilies = families.filter((f) => f.lane === 'working')
  const working = workingFamilies.length
  const stalled = workingFamilies.filter((f) => f.liveStalled).length
  const idle = families.filter((f) => f.lane === 'idle').length
  const needs = requests + failed
  return { requests, failed, done, working, stalled, idle, lanes: { all: needs + working + done, needs, working, done } }
}

/** «315 живых · 41 без движения 14+ дн» (SPEC §6.10): live = non-archived visible threads; stale = untouched 14 d, not running. */
export function computeHygiene(threads: Iterable<{ updatedAt: number; busy: boolean }>, now: number): Hygiene {
  let live = 0
  let stale = 0
  const cutoff = now - STALE_DAYS * 86_400_000
  for (const t of threads) {
    live += 1
    if (t.updatedAt < cutoff && !t.busy) stale += 1
  }
  return { live, stale, staleDays: STALE_DAYS }
}
