// Thread classification (SPEC §6.1) and the family state / lane rules (SPEC §6.2). Pure. Owned by WP-1.
import type { FamilyState, Lane } from '../contract/v1.ts'
import type { ListRow } from '../shared/sdk-types.ts'

export type ThreadState = FamilyState

/** Urgency order of family states (SPEC §6.2): needs > failed > stalled > running > queued > done > idle. */
export const STATE_ORDER: readonly ThreadState[] = ['needs', 'failed', 'stalled', 'running', 'queued', 'done', 'idle']

export const QUEUED_DISPLAY: ReadonlySet<string> = new Set(['pending', 'provisioning', 'waiting-for-host'])
export const RUNNING_DISPLAY: ReadonlySet<string> = new Set(['active', 'starting', 'stopping'])

export type ClassifyRow = Pick<ListRow, 'status' | 'runtime' | 'activity' | 'queuedWork' | 'lastReadAt' | 'latestAttentionAt'>

/** bb's own rule: read means `lastReadAt >= latestAttentionAt` (SPEC §6.1 «Unread»). */
export function isUnread(row: Pick<ListRow, 'lastReadAt' | 'latestAttentionAt'>): boolean {
  return row.lastReadAt === null || row.lastReadAt < row.latestAttentionAt
}

/** Any of the four `activity.*` counters is above zero (work that continues while the thread is idle). */
export function hasActivity(row: Pick<ListRow, 'activity'>): boolean {
  const a = row.activity
  return (
    a.activeBackgroundAgentCount > 0 ||
    a.activeBackgroundCommandCount > 0 ||
    a.activePlanModeCount > 0 ||
    a.activeWorkflowCount > 0
  )
}

/** Background work outlives the foreground turn, but waiting in the queue does not start a run. */
export function hasRunningWork(row: Pick<ClassifyRow, 'runtime' | 'activity'>): boolean {
  const display = row.runtime.displayStatus
  return RUNNING_DISPLAY.has(display) || (display === 'idle' && hasActivity(row))
}

export interface ClassifyInput {
  row: ClassifyRow
  /** normalised pending requests of this thread */
  requests: number
  /** the last settle the plugin saw for this thread (experimental_thread.settled / thread.idle / thread.failed) */
  lastSettle: 'completed' | 'failed' | null
  /** threads.get → failedTurn.retryQueued */
  retryQueued: boolean
  /** last `item/started` / `item/completed` seen (plugin memory), epoch ms */
  lastItemAt: number
  now: number
  stallMs: number
}

/** Stalled (SPEC §6.5): active, silent for `stallMinutes`, and no background activity at all. */
export function isStalled(input: Pick<ClassifyInput, 'row' | 'lastItemAt' | 'now' | 'stallMs'>): boolean {
  return input.row.runtime.displayStatus === 'active' && input.now - input.lastItemAt >= input.stallMs && !hasActivity(input.row)
}

/** A thread that ran into an error: bb's error status or the last settle the plugin saw. */
export function isErrored(row: Pick<ListRow, 'status' | 'runtime'>, lastSettle: ClassifyInput['lastSettle']): boolean {
  return row.runtime.displayStatus === 'error' || row.status === 'error' || (lastSettle === 'failed' && row.runtime.displayStatus === 'idle')
}

/**
 * Per-thread state, first match wins (SPEC §6.1). The root-only "any running descendant" rule is applied by
 * `familyState`, so this function only looks at the thread itself.
 */
export function classifyThread(input: ClassifyInput): ThreadState {
  const { row } = input
  const display = row.runtime.displayStatus
  if (input.requests > 0) return 'needs'
  if (isErrored(row, input.lastSettle) && !input.retryQueued && isUnread(row)) return 'failed'
  if (QUEUED_DISPLAY.has(display)) return 'queued'
  if (isStalled(input)) return 'stalled'
  if (hasRunningWork(row) || row.queuedWork === 'waiting') {
    return 'running'
  }
  if (display === 'idle' && isUnread(row)) return 'done'
  return 'idle'
}

/** Live member states: running work and silent work. Queued work is "live" for lanes but not for the stall rule. */
export const isLive = (state: ThreadState): boolean => state === 'running' || state === 'stalled'
export const isBusy = (state: ThreadState): boolean => isLive(state) || state === 'queued' || state === 'needs'

export interface FamilyStateInput {
  /** the root's own classification */
  root: ThreadState
  /** classifications of every descendant, any depth */
  descendants: readonly ThreadState[]
  /** classifications of the direct children only */
  children: readonly ThreadState[]
}

/**
 * Family state = the most urgent member state, with the family rules of SPEC §6.2:
 * - `failed` only if the root failed, or every child failed while the root is idle (a partial child failure shows
 *   in the ladder and the Итог instead);
 * - `stalled` only if every running member is stalled;
 * - `done` requires the root done and nothing below it busy.
 */
export function familyState(input: FamilyStateInput): FamilyState {
  const all = [input.root, ...input.descendants]
  if (all.includes('needs')) return 'needs'
  const rootIdle = input.root === 'idle' || input.root === 'done'
  if (input.root === 'failed') return 'failed'
  if (rootIdle && input.children.length > 0 && input.children.every((s) => s === 'failed')) return 'failed'
  const live = all.filter(isLive)
  if (live.length > 0) return live.every((s) => s === 'stalled') ? 'stalled' : 'running'
  if (all.includes('queued')) return 'queued'
  if (input.root === 'done') return 'done'
  return 'idle'
}

/**
 * Panel lane (SPEC §6.2, contract `Family.lane`): failed families wait for you; anything with a live member works
 * (even when a descendant's request is hoisted into «Ждут вас»); a request-only family waits; done is done.
 */
export function familyLane(state: FamilyState, members: readonly ThreadState[]): Lane {
  if (state === 'failed') return 'needs'
  if (members.some((s) => isLive(s) || s === 'queued')) return 'working'
  if (state === 'needs') return 'needs'
  if (state === 'done') return 'done'
  return 'idle'
}

/** Live (running or stalled) members exist and every one of them is silent: the family counts as stalled. */
export function allLiveStalled(members: readonly ThreadState[]): boolean {
  const live = members.filter(isLive)
  return live.length > 0 && live.every((s) => s === 'stalled')
}
