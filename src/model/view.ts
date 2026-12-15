// The derivation (SPEC §10.4): store → classify → families → rank → requests → ears / counts / hygiene. Pure: the
// same inputs give the same snapshot parts. Re-run at most 4× per second by the model; ~315 rows take well under a
// millisecond. Owned by WP-1.
import type { ModelConfig } from '../contract/seams.ts'
import type {
  Counts,
  Ears,
  Family,
  FamilyState,
  Hygiene,
  Lane,
  Member,
  Meter,
  NowLine,
  Request,
  Result,
  TurnError,
} from '../contract/v1.ts'
import type { ListRow } from '../shared/sdk-types.ts'
import {
  allLiveStalled,
  classifyThread,
  familyLane,
  familyState,
  hasActivity,
  isBusy,
  isErrored,
  isLive,
  isUnread,
  type ThreadState,
} from './classify.ts'
import { computeCounts, computeEars, computeHygiene, type EarsFamily } from './ears.ts'
import { buildTree, ladderOf, pickMembers, rollupOf, type Tree } from './families.ts'
import { silentLine, waitLine } from './now.ts'
import { listFamilies, type RankFacts } from './rank.ts'
import { normaliseRequest } from './requests.ts'
import { extractResult } from './result.ts'
import type { ThreadStore } from './store.ts'
import { clip, iso, parseTitle, projectRef, providerLabel } from './text.ts'

export interface DeriveInput {
  store: ThreadStore
  config: ModelConfig
  now: number
  /** when the model started: the stall clock of threads with no item seen since starts here */
  startedAt: number
  /** family run start (root id → ms), kept by the model across derivations */
  runStart: ReadonlyMap<string, number>
  usage: Meter[] | null
  quiet: boolean
  pinned: boolean
  presenting: boolean
  quietUntil: string | null
}

export interface FamilyInfo {
  id: string
  state: FamilyState
  lane: Lane
  /** has a live member (running, stalled or queued) */
  live: boolean
  liveStalled: boolean
  /** start of the uninterrupted family run, or queue time when nobody is running */
  liveSince: number
  /** settle time: newest statusChangedAt of the family */
  settledAt: number
  memberIds: string[]
  notableIds: string[]
  family: Family
}

export interface Derived {
  /** listed families (≤ 60 ranked + ≤ 10 idle), `rank` set */
  families: Family[]
  /** every family by root id */
  info: Map<string, FamilyInfo>
  requests: Request[]
  requestsById: Map<string, Request>
  ears: Ears
  counts: Counts
  hygiene: Hygiene
  states: Map<string, ThreadState>
  tree: Tree
  dominantProvider: string
}

const BACKGROUND_WORDS: Record<ModelConfig['lang'], { workflow: string; command: string; agent: string; plan: string }> = {
  ru: { workflow: 'workflow', command: 'команда', agent: 'субагент', plan: 'план' },
  en: { workflow: 'workflow', command: 'command', agent: 'subagent', plan: 'plan' },
}

/** Effective last-item time for the stall rule: the newest item seen, the turn start, or the model start. */
export function lastItemOf(store: ThreadStore, row: ListRow, startedAt: number): number {
  return Math.max(store.lastItemAt.get(row.id) ?? 0, startedAt, row.statusChangedAt)
}

export function derive(input: DeriveInput): Derived {
  const { store, config, now } = input
  const lang = config.lang
  const stallMs = config.stallMinutes * 60_000
  const rows = store.rows
  const tree = buildTree([...rows.values()].map((row) => ({ id: row.id, parentId: row.parentThreadId })))

  // Pending interactions per visible thread
  const pendingByThread = new Map<string, number>()
  for (const { raw } of store.interactions.values()) {
    if (raw.status === 'pending' && rows.has(raw.threadId)) {
      pendingByThread.set(raw.threadId, (pendingByThread.get(raw.threadId) ?? 0) + 1)
    }
  }

  // Classification (own state of every thread)
  const states = new Map<string, ThreadState>()
  for (const row of rows.values()) {
    states.set(
      row.id,
      classifyThread({
        row,
        requests: pendingByThread.get(row.id) ?? 0,
        lastSettle: store.lastSettle.get(row.id)?.outcome ?? null,
        retryQueued: store.retryQueued.get(row.id) === true,
        lastItemAt: lastItemOf(store, row, input.startedAt),
        now,
        stallMs,
      }),
    )
  }
  const stateOf = (id: string): ThreadState => states.get(id) ?? 'idle'
  /**
   * A member's state for the ladder, roll-up and expansion: a child whose turn died stays a failure (coral) after
   * someone opened it in bb, so «24/24 (2 ✕)» does not turn into «24/24» on a read. Family state and alerts keep the
   * read-gated classification (SPEC §6.1 `failed` requires unread).
   */
  const memberStateOf = (id: string): ThreadState => {
    const s = stateOf(id)
    if (s !== 'idle' && s !== 'done') return s
    const row = rows.get(id)
    if (row === undefined || store.retryQueued.get(id) === true) return s
    return isErrored(row, store.lastSettle.get(id)?.outcome ?? null) ? 'failed' : s
  }

  // Dominant provider among live threads (fallback: all threads)
  const dominantProvider = dominant(rows, states)
  const providerName = (row: ListRow) => providerLabel(row.providerId, store.providers)
  const badge = (row: ListRow) => (row.providerId === dominantProvider ? null : providerName(row))
  const titleOf = (row: ListRow) => parseTitle(row.title, row.titleFallback, lang)

  // Requests (oldest first), with breadcrumbs (hoisting)
  const requests: Request[] = []
  for (const entry of [...store.interactions.values()].sort((a, b) => a.raw.createdAt - b.raw.createdAt || (a.raw.id < b.raw.id ? -1 : 1))) {
    const row = rows.get(entry.raw.threadId)
    if (row === undefined) continue
    const request = normaliseRequest(entry.raw, {
      familyId: tree.rootOf.get(row.id) ?? row.id,
      title: titleOf(row),
      breadcrumb: tree.ancestorsOf(row.id).flatMap((id) => {
        const ancestor = rows.get(id)
        return ancestor === undefined ? [] : [{ threadId: id, title: titleOf(ancestor) }]
      }).slice(-16),
      project: projectRef(row.projectId, store.projects),
      provider: badge(row),
      providerName: providerName(row),
      model: store.models.get(row.id) ?? null,
      files: entry.files,
    })
    if (request !== null) requests.push(request)
  }
  const requestsById = new Map(requests.map((r) => [r.id, r]))
  const requestsByFamily = new Map<string, Request[]>()
  const oldestRequestOfThread = new Map<string, number>()
  for (const r of requests) {
    const list = requestsByFamily.get(r.familyId)
    if (list === undefined) requestsByFamily.set(r.familyId, [r])
    else list.push(r)
    const at = Date.parse(r.createdAt)
    if (!oldestRequestOfThread.has(r.threadId)) oldestRequestOfThread.set(r.threadId, at)
  }

  // «Сейчас» / wait phrase of one thread
  const busyChildren = (id: string) => (tree.childrenOf.get(id) ?? []).filter((c) => isBusy(stateOf(c))).length
  const nowOf = (row: ListRow, state: ThreadState): NowLine | null => {
    const shown = store.now.get(row.id)
    if (state === 'stalled') {
      const minutes = (now - lastItemOf(store, row, input.startedAt)) / 60_000
      return silentLine(minutes, shown?.last === null || shown?.last === undefined ? null : shown.last)
    }
    if (state === 'needs' || state === 'failed' || state === 'done') return null
    const display = row.runtime.displayStatus
    if (display === 'active') return shown?.line ?? null
    return waitLine({
      row,
      busyChildren: busyChildren(row.id),
      workflow: store.workflowName.get(row.id) ?? null,
      background: store.backgroundText.get(row.id) ?? null,
    })
  }
  const errorOf = (id: string): TurnError => {
    const info = store.failures.get(id)
    return { text: clip(info?.text ?? '', 4_000), rateLimit: info?.rateLimit ?? null }
  }
  const backgroundOf = (row: ListRow): string | null => {
    const a = row.activity
    const words = BACKGROUND_WORDS[lang]
    if (a.activeWorkflowCount > 0) return store.workflowName.get(row.id) ?? words.workflow
    if (a.activeBackgroundCommandCount > 0) return words.command
    if (a.activeBackgroundAgentCount > 0) return words.agent
    if (a.activePlanModeCount > 0) return words.plan
    return null
  }

  // Families
  const info = new Map<string, FamilyInfo>()
  const rankFacts: Array<RankFacts & { lane: Lane }> = []
  for (const rootId of tree.roots) {
    const root = rows.get(rootId)
    if (root === undefined) continue
    const memberIds = tree.membersOf.get(rootId) ?? []
    const rootState = stateOf(rootId)
    const descStates = memberIds.map(stateOf)
    const childStates = (tree.childrenOf.get(rootId) ?? []).map(stateOf)
    const state = familyState({ root: rootState, descendants: descStates, children: childStates })
    const allStates = [rootState, ...descStates]
    const lane = familyLane(state, allStates)
    const live = allStates.some((s) => isLive(s) || s === 'queued')
    const liveStalled = allLiveStalled(allStates)
    const familyRequests = requestsByFamily.get(rootId) ?? []
    const familyThreads = [rootId, ...memberIds].map((id) => rows.get(id)).filter((r): r is ListRow => r !== undefined)
    const running = familyThreads.filter((r) => isLive(stateOf(r.id)))
    const liveRows = running.length ? running : familyThreads.filter((r) => stateOf(r.id) === 'queued')
    const continued = running.some((r) => store.continuingWork.has(r.id))
    const previousStart = continued ? input.runStart.get(rootId) : undefined
    const liveSince = previousStart ?? (liveRows.length ? Math.min(...liveRows.map((r) => r.statusChangedAt)) : root.statusChangedAt)
    const settledAt = Math.max(...familyThreads.map((r) => r.statusChangedAt))
    const failedAt = store.failures.get(rootId)?.at ?? root.statusChangedAt
    const oldestRequestAt = familyRequests.length > 0 ? Math.min(...familyRequests.map((r) => Date.parse(r.createdAt))) : null
    const silentRows = familyThreads.filter((r) => stateOf(r.id) === 'stalled')
    const lastItem = silentRows.length > 0 ? Math.max(...silentRows.map((r) => lastItemOf(store, r, input.startedAt))) : now

    // The same anchor drives age and running order. Item timestamps only measure silence.
    let since: number
    if (lane === 'working') since = liveSince
    else if (state === 'needs') since = oldestRequestAt ?? root.statusChangedAt
    else if (state === 'failed') since = failedAt
    else if (state === 'done') since = settledAt
    else since = root.updatedAt

    // roll-up, ladder, notable members
    const rollup = memberIds.length > 0 ? rollupOf(memberIds.map(memberStateOf)) : null
    const { members: picked, more } = pickMembers(
      memberIds.map((id) => {
        const s = memberStateOf(id)
        const row = rows.get(id)
        const sortKey =
          s === 'needs'
            ? (oldestRequestOfThread.get(id) ?? 0)
            : s === 'failed'
              ? -(store.failures.get(id)?.at ?? row?.statusChangedAt ?? 0)
              : s === 'stalled'
                ? row === undefined ? 0 : lastItemOf(store, row, input.startedAt)
                : s === 'running'
                  ? -(row?.statusChangedAt ?? 0)
                  : (row?.statusChangedAt ?? 0)
        return { id, state: s, sortKey }
      }),
    )
    const members: Member[] = picked.flatMap(({ id, state: s }) => {
      const row = rows.get(id)
      if (row === undefined) return []
      const member: Member = {
        id,
        depth: Math.max(1, Math.min(64, tree.depthOf.get(id) ?? 1)),
        title: titleOf(row),
        state: s,
        now: nowOf(row, s),
        since: iso(s === 'needs' ? (oldestRequestOfThread.get(id) ?? row.statusChangedAt) : s === 'failed' ? (store.failures.get(id)?.at ?? row.statusChangedAt) : row.statusChangedAt),
        error: s === 'failed' ? errorOf(id) : null,
      }
      if (row.projectId !== root.projectId) member.project = projectRef(row.projectId, store.projects)
      return [member]
    })

    // root line: the root's own «Сейчас» / wait phrase while the family works
    let nowLine: NowLine | null = null
    if (lane === 'working') {
      const rootDisplayRuns = root.runtime.displayStatus === 'active'
      const own: ThreadState =
        rootState === 'needs' ? (rootDisplayRuns ? 'running' : 'idle') : rootState === 'done' || rootState === 'failed' ? 'idle' : rootState
      nowLine = nowOf(root, own)
    }

    // Итог for a done family; the error for a failed one
    let result: Result | null = null
    if (state === 'done') {
      const text = store.assistant.get(rootId)
      const runStart = input.runStart.get(rootId)
      result = extractResult(text !== undefined && text.key === root.latestAttentionAt ? text.text : null, {
        durationMs: runStart !== undefined && settledAt >= runStart ? settledAt - runStart : null,
        children: rollup === null ? null : { done: rollup.done, total: rollup.total, failed: rollup.failed },
      })
    }
    let error: TurnError | null = null
    if (state === 'failed') {
      if (rootState === 'failed') error = errorOf(rootId)
      else {
        const firstFailed = memberIds.find((id) => stateOf(id) === 'failed')
        error = firstFailed === undefined ? errorOf(rootId) : errorOf(firstFailed)
      }
    }

    const family: Family = {
      id: rootId,
      rank: 0,
      state,
      ...(rootState !== state && { rootState }),
      ...(rootState === 'running' && root.statusChangedAt !== since && { rootSince: iso(root.statusChangedAt) }),
      lane,
      title: titleOf(root),
      project: projectRef(root.projectId, store.projects),
      provider: badge(root),
      providerName: providerName(root),
      model: store.models.get(rootId) ?? null,
      since: iso(since),
      unread: isUnread(root),
      pinned: root.pinnedAt !== null,
      now: nowLine,
      result,
      error,
      rollup,
      ladder: rollup === null ? null : ladderOf(rollup),
      members,
      more,
      context: store.context.get(rootId) ?? null,
      queued: Math.max(store.queuedMessages.get(rootId) ?? 0, root.queuedWork === 'waiting' ? 1 : 0),
      background: backgroundOf(root),
      requestIds: familyRequests.slice(0, 100).map((r) => r.id),
    }
    info.set(rootId, {
      id: rootId,
      state,
      lane,
      live,
      liveStalled,
      liveSince,
      settledAt,
      memberIds,
      notableIds: picked.map((m) => m.id),
      family,
    })
    rankFacts.push({
      id: rootId,
      state,
      lane,
      oldestRequestAt,
      failedAt,
      lastItemAt: lastItem,
      since,
      updatedAt: root.updatedAt,
    })
  }

  const listed = listFamilies(rankFacts, (f) => f.lane === 'idle').flatMap((facts, rank) => {
    const family = info.get(facts.id)?.family
    return family === undefined ? [] : [{ ...family, rank }]
  })
  for (const family of listed) {
    const entry = info.get(family.id)
    if (entry !== undefined) entry.family = family
  }

  const earsFamilies: EarsFamily[] = [...info.values()].map((f) => ({
    state: f.state,
    lane: f.lane,
    rollup: f.family.rollup,
    since: f.family.since,
    liveStalled: f.liveStalled,
  }))
  const usage = config.meters ? input.usage : null
  const ears = computeEars({
    families: earsFamilies,
    requests,
    now,
    doneDecayMin: config.doneDecayMin,
    usage,
    quiet: input.quiet,
  })
  const counts = computeCounts(earsFamilies, requests.length)
  const hygiene = computeHygiene(
    [...rows.values()].map((row) => ({ updatedAt: row.updatedAt, busy: isBusy(stateOf(row.id)) || hasActivity(row) })),
    now,
  )
  return { families: listed, info, requests, requestsById, ears, counts, hygiene, states, tree, dominantProvider }
}

function dominant(rows: ReadonlyMap<string, ListRow>, states: ReadonlyMap<string, ThreadState>): string {
  const live = new Map<string, number>()
  const all = new Map<string, number>()
  for (const row of rows.values()) {
    all.set(row.providerId, (all.get(row.providerId) ?? 0) + 1)
    const s = states.get(row.id)
    if (s !== undefined && s !== 'idle' && s !== 'done') live.set(row.providerId, (live.get(row.providerId) ?? 0) + 1)
  }
  const pick = (counts: Map<string, number>) =>
    [...counts.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))[0]?.[0]
  return pick(live) ?? pick(all) ?? 'codex'
}
