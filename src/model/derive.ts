// Pure derivation rules: bb rows/events/interactions → contract objects.
// No I/O here; src/model.ts owns state and calls these. Tested in test/derive.test.ts.
import type {
  ActivityKind,
  ChildRollup,
  Counts,
  Decision,
  FileDiff,
  InteractionKind,
  NotchInteraction,
  NotchThread,
  NowDoing,
  PermissionGrantSummary,
  Question,
  RowState,
} from './v0-types.ts'
import { t, type Lang } from '../shared/i18n.ts'
import type { ListRow, PendingInteraction, Sdk } from '../shared/sdk-types.ts'

// ---------------------------------------------------------------------------
// Titles, unread, statuses

export const STATE_ORDER: readonly RowState[] = ['needs', 'error', 'done', 'running', 'queued', 'idle']

export function stateRank(state: RowState): number {
  return STATE_ORDER.indexOf(state)
}

const TAG_RE = /^\s*([\p{L}][\p{L}\p{N}_-]{0,23})\s*:\s+(\S[\s\S]*)$/u

/** "ops: Reschedule tasks" → { tag: "ops", title: "Reschedule tasks" }. Tags are lowercased. */
export function parseTitle(title: string | null | undefined, fallback?: string | null, lang: Lang = 'ru'): {
  tag: string | null
  title: string
} {
  const raw = (title ?? '').trim() || (fallback ?? '').trim()
  if (raw === '') return { tag: null, title: t(lang, 'untitled') }
  const match = TAG_RE.exec(raw)
  if (match === null) return { tag: null, title: raw }
  return { tag: (match[1] ?? '').toLowerCase(), title: (match[2] ?? '').trim() }
}

/** bb's own read rule: read means lastReadAt >= latestAttentionAt. */
export function isUnread(row: Pick<ListRow, 'lastReadAt' | 'latestAttentionAt'>): boolean {
  return row.lastReadAt === null || row.lastReadAt < row.latestAttentionAt
}

/** displayStatus values that mean the main run is in progress. */
export const RUNNING_STATUSES: ReadonlySet<string> = new Set(['active', 'starting', 'stopping', 'provisioning'])
/** displayStatus values that mean "waiting for a slot / host". */
export const QUEUED_STATUSES: ReadonlySet<string> = new Set(['pending', 'waiting-for-host'])

export type DeriveRow = Pick<
  ListRow,
  | 'id'
  | 'parentThreadId'
  | 'status'
  | 'runtime'
  | 'activity'
  | 'queuedWork'
  | 'hasPendingInteraction'
  | 'lastReadAt'
  | 'latestAttentionAt'
>

export function backgroundCounts(row: Pick<ListRow, 'activity'>): NotchThread['background'] {
  return {
    agents: row.activity.activeBackgroundAgentCount,
    commands: row.activity.activeBackgroundCommandCount,
    workflows: row.activity.activeWorkflowCount,
    planMode: row.activity.activePlanModeCount,
  }
}

function hasBackground(row: Pick<ListRow, 'activity'>): boolean {
  const a = row.activity
  return (
    a.activeBackgroundAgentCount > 0 ||
    a.activeBackgroundCommandCount > 0 ||
    a.activeWorkflowCount > 0 ||
    a.activePlanModeCount > 0
  )
}

export interface OwnFacts {
  needs: boolean
  ownRunning: boolean
  background: boolean
  queued: boolean
  failed: boolean
  unread: boolean
  idle: boolean
}

export function ownFacts(row: DeriveRow, pendingCount: number): OwnFacts {
  const display = row.runtime.displayStatus
  return {
    needs: pendingCount > 0 || row.hasPendingInteraction,
    ownRunning: RUNNING_STATUSES.has(display),
    background: hasBackground(row),
    queued: QUEUED_STATUSES.has(display) || row.queuedWork === 'waiting',
    failed: display === 'error' || row.status === 'error',
    unread: isUnread(row),
    idle: display === 'idle',
  }
}

/**
 * State ladder: needs > error(unread) > done(unread) > running > queued > idle.
 * "Quiet completion": a thread is never `done` while it, its background work, its queued
 * messages or any descendant is still busy — it reads as running (or queued) instead.
 */
export function stateFromFacts(f: OwnFacts, descendantsBusy: boolean): RowState {
  if (f.needs) return 'needs'
  if (f.failed && f.unread) return 'error'
  if (f.unread && f.idle && !f.background && !f.queued && !descendantsBusy) return 'done'
  if (f.ownRunning || f.background || descendantsBusy) return 'running'
  if (f.queued) return 'queued'
  return 'idle'
}

export interface FamilyInfo {
  state: RowState
  rootId: string
  depth: number
  /** This thread or anything below it still has work or a pending request. */
  busy: boolean
  children: ChildRollup
  /** Ids of all descendants present in the model (any depth). */
  descendantIds: string[]
}

const MAX_DEPTH = 64

/**
 * Derives state, tree position and descendant roll-ups for every row.
 * Parents that are not in `rows` (archived, hidden, deleted) end the walk:
 * such a child is treated as a root of its own family.
 */
export function deriveFamilies(
  rows: ReadonlyMap<string, DeriveRow>,
  pendingCounts: ReadonlyMap<string, number>,
): Map<string, FamilyInfo> {
  const childrenOf = new Map<string, string[]>()
  for (const row of rows.values()) {
    const parent = row.parentThreadId
    if (parent !== null && parent !== row.id && rows.has(parent)) {
      const list = childrenOf.get(parent)
      if (list === undefined) childrenOf.set(parent, [row.id])
      else list.push(row.id)
    }
  }

  const facts = new Map<string, OwnFacts>()
  for (const row of rows.values()) facts.set(row.id, ownFacts(row, pendingCounts.get(row.id) ?? 0))

  const result = new Map<string, FamilyInfo>()
  const visiting = new Set<string>()

  const visit = (id: string): FamilyInfo => {
    const done = result.get(id)
    if (done !== undefined) return done
    const f = facts.get(id)
    if (f === undefined || visiting.has(id)) {
      // Cycle guard (should not happen): treat as a finished leaf.
      return { state: 'idle', rootId: id, depth: 0, busy: false, children: emptyRollup(), descendantIds: [] }
    }
    visiting.add(id)
    let descendantsBusy = false
    const descendantIds: string[] = []
    const rollup = emptyRollup()
    for (const childId of childrenOf.get(id) ?? []) {
      const child = visit(childId)
      descendantsBusy ||= child.busy
      descendantIds.push(childId, ...child.descendantIds)
      addToRollup(rollup, child.state, facts.get(childId)?.failed ?? false)
      rollup.total += child.children.total
      rollup.running += child.children.running
      rollup.needs += child.children.needs
      rollup.error += child.children.error
      rollup.done += child.children.done
    }
    visiting.delete(id)
    const state = stateFromFacts(f, descendantsBusy)
    const busy = f.needs || f.ownRunning || f.background || f.queued || descendantsBusy
    const info: FamilyInfo = { state, rootId: id, depth: 0, busy, children: rollup, descendantIds }
    result.set(id, info)
    return info
  }
  for (const id of rows.keys()) visit(id)

  // Root and depth: walk up through parents that are present.
  for (const [id, info] of result) {
    let current = id
    let depth = 0
    while (depth < MAX_DEPTH) {
      const parent = rows.get(current)?.parentThreadId ?? null
      if (parent === null || parent === current || !rows.has(parent)) break
      current = parent
      depth += 1
    }
    info.rootId = current
    info.depth = depth
  }
  return result
}

function emptyRollup(): ChildRollup {
  return { total: 0, running: 0, needs: 0, error: 0, done: 0 }
}

function addToRollup(rollup: ChildRollup, state: RowState, failed: boolean): void {
  rollup.total += 1
  if (state === 'needs') rollup.needs += 1
  else if (state === 'running' || state === 'queued') rollup.running += 1
  else if (state === 'error' || failed) rollup.error += 1
  else rollup.done += 1
}

// ---------------------------------------------------------------------------
// Visibility and ordering

/**
 * What the notch receives: every thread that is not idle, every pinned thread, idle
 * threads touched within `idleWindowHours`, plus the ancestors of all of those (so a
 * visible child always arrives with its family). Archived/hidden rows never reach the
 * model in the first place.
 */
export function visibleIds(
  threads: ReadonlyMap<string, Pick<NotchThread, 'id' | 'state' | 'pinned' | 'updatedAt' | 'latestAttentionAt' | 'parentId'>>,
  now: number,
  idleWindowHours: number,
): Set<string> {
  const windowMs = idleWindowHours * 3_600_000
  const visible = new Set<string>()
  for (const thread of threads.values()) {
    const touched = Math.max(thread.updatedAt, thread.latestAttentionAt)
    if (thread.state !== 'idle' || thread.pinned || (windowMs > 0 && now - touched <= windowMs)) {
      visible.add(thread.id)
    }
  }
  for (const id of [...visible]) {
    let parent = threads.get(id)?.parentId ?? null
    let guard = 0
    while (parent !== null && guard < MAX_DEPTH && threads.has(parent) && !visible.has(parent)) {
      visible.add(parent)
      parent = threads.get(parent)?.parentId ?? null
      guard += 1
    }
  }
  return visible
}

/** Attention order: state ladder first, then the most recent attention. */
export function compareThreads(
  a: Pick<NotchThread, 'state' | 'latestAttentionAt' | 'id'>,
  b: Pick<NotchThread, 'state' | 'latestAttentionAt' | 'id'>,
): number {
  return (
    stateRank(a.state) - stateRank(b.state) || b.latestAttentionAt - a.latestAttentionAt || a.id.localeCompare(b.id)
  )
}

/**
 * Badge counts. needs and error count every thread (each one is actionable); done, running
 * and queued count families (root threads only), so a fan-out of 24 children reads as one.
 */
export function countThreads(threads: Iterable<Pick<NotchThread, 'state' | 'depth'>>): Counts {
  const counts: Counts = { needs: 0, error: 0, done: 0, running: 0, queued: 0 }
  for (const thread of threads) {
    if (thread.state === 'needs') counts.needs += 1
    else if (thread.state === 'error') counts.error += 1
    else if (thread.depth === 0 && thread.state !== 'idle') counts[thread.state] += 1
  }
  return counts
}

// ---------------------------------------------------------------------------
// Text helpers

export function oneLine(text: string, max = 200): string {
  const line = text.replace(/\s+/g, ' ').trim()
  return line.length > max ? `${line.slice(0, max - 1).trimEnd()}…` : line
}

function cutAtWord(text: string, max: number): string {
  if (text.length <= max) return text
  const slice = text.slice(0, max - 1)
  const space = slice.lastIndexOf(' ')
  return `${(space > max * 0.6 ? slice.slice(0, space) : slice).trimEnd()}…`
}

/**
 * Preview of an assistant message: the first prose paragraph (headings, fences, tables
 * and rules skipped), markdown markers stripped, one line, ≤ 280 chars.
 */
export function previewText(text: string | null | undefined, max = 280): string | null {
  if (text === null || text === undefined) return null
  const withoutFences = text.replace(/```[\s\S]*?(```|$)/g, '\n\n')
  const paragraphs = withoutFences
    .split(/\n\s*\n/)
    .map((p) => p.trim())
    .filter((p) => p !== '' && !/^(#{1,6}\s|\||-{3,}$|\*{3,}$|_{3,}$)/.test(p))
  const first = paragraphs[0]
  if (first === undefined) return null
  const plain = first
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/^\s*(?:[-*+]|\d+[.)])\s+/gm, '')
    .replace(/^\s*>\s?/gm, '')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/(^|[\s(])[*_]([^*_\n]+)[*_]/g, '$1$2')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/\s+/g, ' ')
    .trim()
  if (plain === '') return null
  return cutAtWord(plain, max)
}

/** Strips the environment root from absolute paths so subjects read as repo-relative. */
export function relativePath(path: string, root: string | null | undefined): string {
  if (root !== null && root !== undefined && root !== '' && path.startsWith(`${root.replace(/\/$/, '')}/`)) {
    return path.slice(root.replace(/\/$/, '').length + 1)
  }
  return path
}

// ---------------------------------------------------------------------------
// "What is it doing now" from item/started + item/completed events

type Loose = Record<string, unknown>

function str(value: unknown): string | null {
  return typeof value === 'string' && value !== '' ? value : null
}
function obj(value: unknown): Loose | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Loose) : null
}
function arr(value: unknown): unknown[] {
  return Array.isArray(value) ? value : []
}

function urlHost(url: string): string {
  try {
    return new URL(url).host || url
  } catch {
    return url
  }
}

/** "mcp__asana__search_tasks" → "asana · search_tasks"; plain names pass through. */
export function toolSubject(server: string | null, tool: string): string {
  const mcp = /^mcp__([^_]+(?:_[^_]+)*?)__(.+)$/.exec(tool)
  if (server !== null) return `${server} · ${tool}`
  if (mcp !== null) return `${mcp[1]} · ${mcp[2]}`
  return tool
}

/** Maps one timeline item to a kind + raw subject; null for items that are not agent activity. */
export function activityFromItem(
  item: Loose,
  envRoot?: string | null,
): { kind: ActivityKind; subject: string } | null {
  const type = str(item.type) ?? ''
  switch (type) {
    case 'userMessage':
      return null
    case 'reasoning':
      return { kind: 'thinking', subject: '' }
    case 'agentMessage':
      return { kind: 'writing', subject: '' }
    case 'fileChange': {
      const paths = arr(item.changes)
        .map((c) => str(obj(c)?.path))
        .filter((p): p is string => p !== null)
      const first = paths[0]
      if (first === undefined) return { kind: 'editing', subject: '' }
      const extra = paths.length > 1 ? ` +${paths.length - 1}` : ''
      return { kind: 'editing', subject: `${relativePath(first, envRoot)}${extra}` }
    }
    case 'commandExecution':
      return { kind: 'command', subject: oneLine(str(item.command) ?? '') }
    case 'fileRead':
    case 'imageView':
      return { kind: 'reading', subject: relativePath(str(item.path) ?? '', envRoot) }
    case 'search':
      return { kind: 'searching', subject: oneLine(str(item.query) ?? relativePath(str(item.path) ?? '', envRoot)) }
    case 'webSearch':
      return { kind: 'web', subject: oneLine(str(arr(item.queries)[0]) ?? '') }
    case 'webFetch':
      return { kind: 'web', subject: urlHost(str(item.url) ?? '') }
    case 'toolCall':
      return { kind: 'tool', subject: toolSubject(str(item.server), str(item.tool) ?? '') }
    case 'delegation':
      return { kind: 'delegating', subject: oneLine(str(item.label) ?? '') }
    case 'backgroundTask':
      return { kind: 'waiting', subject: oneLine(str(item.workflowName) ?? str(item.description) ?? '') }
    case 'plan':
      return { kind: 'planning', subject: '' }
    case 'planSteps': {
      const steps = arr(item.steps).map(obj)
      const active = steps.find((s) => s?.status === 'active') ?? steps.find((s) => s?.status !== 'completed')
      return { kind: 'planning', subject: oneLine(str(active?.step) ?? '') }
    }
    case 'imageGeneration':
      return { kind: 'tool', subject: oneLine(str(item.prompt) ?? '') }
    case 'extension': {
      const label = obj(obj(item.presentation)?.label)
      return { kind: 'tool', subject: oneLine(str(label?.pending) ?? str(item.kind) ?? '') }
    }
    case 'contextCompaction':
      return { kind: 'other', subject: 'context compaction' }
    default:
      return { kind: 'other', subject: type }
  }
}

export interface ItemEventLike {
  type: string
  createdAt: number
  data: unknown
}

/**
 * The current activity: the newest started item without a matching completed one.
 * `events` may be in any order. When every item has completed (the model is
 * between items) the thread is "thinking" since the last completion.
 */
export function currentActivity(events: readonly ItemEventLike[], envRoot?: string | null): NowDoing | null {
  const sorted = [...events].sort((a, b) => b.createdAt - a.createdAt)
  const completed = new Set<string>()
  for (const event of sorted) {
    const item = obj(obj(event.data)?.item)
    const id = str(item?.id)
    if (event.type === 'item/completed' && id !== null) completed.add(id)
  }
  for (const event of sorted) {
    if (event.type !== 'item/started') continue
    const item = obj(obj(event.data)?.item)
    if (item === null) continue
    const id = str(item.id)
    if (id !== null && completed.has(id)) continue
    const activity = activityFromItem(item, envRoot)
    if (activity === null) continue
    return { ...activity, since: event.createdAt }
  }
  const last = sorted.find((e) => e.type === 'item/completed')
  return last === undefined ? null : { kind: 'thinking', subject: '', since: last.createdAt }
}

/** Error text from the newest turn/completed (failed), system/error or provider/error event. */
export function errorFromEvents(events: readonly ItemEventLike[]): string | null {
  const sorted = [...events].sort((a, b) => b.createdAt - a.createdAt)
  for (const event of sorted) {
    const data = obj(event.data)
    if (data === null) continue
    if (event.type === 'turn/completed') {
      const message = str(obj(data.error)?.message)
      if (message !== null) return oneLine(message, 500)
    } else if (event.type === 'system/error' || event.type === 'provider/error') {
      const message = str(data.message)
      if (message !== null) return oneLine(message, 500)
    }
  }
  return null
}

// ---------------------------------------------------------------------------
// Interactions

const MAX_DIFF_CHARS = 20_000
const MAX_PLAN_CHARS = 32_000

function countDiffLines(diff: string): { additions: number; deletions: number } {
  let additions = 0
  let deletions = 0
  for (const line of diff.split('\n')) {
    if (line.startsWith('+++') || line.startsWith('---')) continue
    if (line.startsWith('+')) additions += 1
    else if (line.startsWith('-')) deletions += 1
  }
  return { additions, deletions }
}

/** File diffs from a fileChange timeline item (diff text capped at ~20 KB per file). */
export function fileDiffsFromItem(item: Loose | null, envRoot?: string | null): FileDiff[] {
  if (item === null) return []
  return arr(item.changes).flatMap((raw): FileDiff[] => {
    const change = obj(raw)
    const path = str(change?.path)
    if (change === null || path === null) return []
    const kindRaw = str(change.kind)
    const movePath = str(change.movePath)
    const kind: FileDiff['kind'] =
      movePath !== null ? 'move' : kindRaw === 'add' || kindRaw === 'delete' ? kindRaw : 'update'
    const diffRaw = str(change.diff)
    const stats = obj(obj(change.truncation)?.diffStats)
    const counted = diffRaw === null ? { additions: 0, deletions: 0 } : countDiffLines(diffRaw)
    const additions = typeof stats?.added === 'number' ? stats.added : counted.additions
    const deletions = typeof stats?.removed === 'number' ? stats.removed : counted.deletions
    const diff =
      diffRaw === null ? null : diffRaw.length > MAX_DIFF_CHARS ? `${diffRaw.slice(0, MAX_DIFF_CHARS)}\n…` : diffRaw
    return [
      {
        path: relativePath(path, envRoot),
        kind,
        movePath: movePath === null ? null : relativePath(movePath, envRoot),
        diff,
        additions,
        deletions,
      },
    ]
  })
}

function grantSummary(grant: unknown): PermissionGrantSummary | null {
  const g = obj(grant)
  if (g === null) return null
  const fs = obj(g.fileSystem)
  const network = obj(g.network)
  return {
    read: arr(fs?.read).filter((p): p is string => typeof p === 'string'),
    write: arr(fs?.write).filter((p): p is string => typeof p === 'string'),
    network: typeof network?.enabled === 'boolean' ? network.enabled : null,
  }
}

const DECISIONS: readonly Decision[] = ['allow_once', 'allow_for_session', 'deny']

function decisionsOf(payload: Loose): Decision[] {
  return arr(payload.availableDecisions).filter((d): d is Decision => DECISIONS.includes(d as Decision))
}

export interface InteractionContext {
  lang: Lang
  /** File diffs for a file_change approval, read from its timeline item. */
  files?: FileDiff[]
}

/** Maps a bb PendingInteraction onto the notch card model. Only `pending` ones map; others give null. */
export function mapInteraction(pi: PendingInteraction, ctx: InteractionContext): NotchInteraction | null {
  if (pi.status !== 'pending') return null
  const payload = pi.payload as unknown as Loose
  const base = {
    id: pi.id,
    threadId: pi.threadId,
    createdAt: pi.createdAt,
    expiresAt: pi.expiresAt ?? null,
    reason: null as string | null,
    command: null as string | null,
    cwd: null as string | null,
    files: [] as FileDiff[],
    plan: null as string | null,
    questions: [] as Question[],
    decisions: [] as Decision[],
    grant: null as PermissionGrantSummary | null,
  }
  const kind = str(payload.kind) ?? ''
  if (kind === 'approval') {
    const subject = obj(payload.subject) ?? {}
    const decisions = decisionsOf(payload)
    const reason = str(payload.reason)
    switch (str(subject.kind)) {
      case 'command': {
        const command = str(subject.command) ?? ''
        return {
          ...base,
          kind: 'command',
          title: oneLine(command.split('\n')[0] ?? command),
          reason,
          command,
          cwd: str(subject.cwd),
          decisions,
        }
      }
      case 'file_change': {
        const files = ctx.files ?? []
        const first = files[0]
        const title =
          first === undefined
            ? t(ctx.lang, 'fileChanges')
            : `${t(ctx.lang, 'edit')} ${first.path}${files.length > 1 ? ` +${files.length - 1}` : ''}`
        return { ...base, kind: 'file_change', title, reason, files, decisions }
      }
      case 'permission_grant': {
        const tool = str(subject.toolName)
        return {
          ...base,
          kind: 'permission',
          title: tool === null ? t(ctx.lang, 'permission') : `${t(ctx.lang, 'permission')}: ${tool}`,
          reason,
          decisions,
          grant: grantSummary(subject.permissions),
        }
      }
      case 'plan': {
        const plan = str(subject.plan) ?? ''
        return {
          ...base,
          kind: 'plan',
          title: t(ctx.lang, 'planReview'),
          reason,
          plan: plan.length > MAX_PLAN_CHARS ? `${plan.slice(0, MAX_PLAN_CHARS)}\n…` : plan,
          decisions,
        }
      }
      case 'tool_use': {
        const presentation = obj(subject.presentation)
        const label = str(presentation?.title) ?? str(obj(presentation?.label)?.pending) ?? str(subject.tool)
        return {
          ...base,
          kind: 'tool',
          title: oneLine(label ?? t(ctx.lang, 'tool')),
          reason: reason ?? str(presentation?.detail),
          decisions,
        }
      }
      default:
        return { ...base, kind: 'other', title: t(ctx.lang, 'request'), reason, decisions }
    }
  }
  if (kind === 'user_question') {
    const questions: Question[] = arr(payload.questions).flatMap((raw): Question[] => {
      const q = obj(raw)
      const id = str(q?.id)
      if (q === null || id === null) return []
      return [
        {
          id,
          prompt: str(q.prompt) ?? '',
          shortLabel: str(q.shortLabel),
          multiSelect: q.multiSelect === true,
          allowFreeText: q.allowFreeText === true,
          required: q.required !== false,
          options: arr(q.options).flatMap((rawOption) => {
            const o = obj(rawOption)
            const value = str(o?.value)
            if (o === null || value === null) return []
            return [{ label: str(o.label) ?? value, value, description: str(o.description) }]
          }),
        },
      ]
    })
    const first = questions[0]
    const title = first === undefined ? t(ctx.lang, 'question') : oneLine(first.shortLabel ?? first.prompt)
    return { ...base, kind: 'question', title, questions }
  }
  // Provider-defined "<ns>/<name>" requests and plugin forms: shown, answered in bb.
  const kindLabel: InteractionKind = 'other'
  return { ...base, kind: kindLabel, title: oneLine(str(payload.title) ?? t(ctx.lang, 'request')) }
}

/** The timeline item id a file_change approval points at (its diff lives there). */
export function fileChangeItemId(pi: PendingInteraction): string | null {
  const payload = pi.payload as unknown as Loose
  if (payload.kind !== 'approval') return null
  const subject = obj(payload.subject)
  return subject?.kind === 'file_change' ? str(subject.itemId) : null
}

/** One-line alert body for a new request. */
export function interactionAlertBody(interaction: NotchInteraction): string | null {
  switch (interaction.kind) {
    case 'question':
      return interaction.questions[0]?.prompt ? oneLine(interaction.questions[0].prompt, 180) : null
    case 'command':
      return interaction.command === null ? null : oneLine(interaction.command, 180)
    case 'plan':
      return interaction.plan === null ? null : previewText(interaction.plan, 180)
    default:
      return interaction.reason === null ? interaction.title : oneLine(interaction.reason, 180)
  }
}

// ---------------------------------------------------------------------------
// Answering

type Resolution = Parameters<Sdk['threads']['interactions']['resolve']>[0]['resolution']

/**
 * The resolution bb expects for an approval decision. Session approvals of commands and
 * file changes carry the request's session grant; permission requests grant exactly what
 * they asked for.
 */
export function approvalResolution(
  pi: PendingInteraction,
  decision: Decision,
): { ok: true; resolution: Resolution } | { ok: false; error: string } {
  const payload = pi.payload as unknown as Loose
  if (payload.kind !== 'approval') return { ok: false, error: 'not an approval request' }
  if (!decisionsOf(payload).includes(decision)) {
    return { ok: false, error: `decision ${decision} is not offered for this request` }
  }
  if (decision === 'deny') return { ok: true, resolution: { decision: 'deny' } }
  const subject = obj(payload.subject) ?? {}
  let granted: unknown = null
  if (subject.kind === 'permission_grant') granted = subject.permissions ?? null
  else if (decision === 'allow_for_session' && (subject.kind === 'command' || subject.kind === 'file_change')) {
    granted = subject.sessionGrant ?? null
  }
  return {
    ok: true,
    resolution: { decision, grantedPermissions: granted as never },
  }
}

export type Answers = Record<string, { selected: string[]; freeText?: string | undefined }>

/** Validates answers against the questions: known ids, required, single vs multi, known options, free text. */
export function validateAnswers(questions: readonly Question[], answers: Answers): string | null {
  const byId = new Map(questions.map((q) => [q.id, q]))
  for (const id of Object.keys(answers)) {
    if (!byId.has(id)) return `unknown question ${id}`
  }
  for (const q of questions) {
    const answer = answers[q.id]
    const selected = answer?.selected ?? []
    const freeText = answer?.freeText?.trim() ?? ''
    if (selected.length === 0 && freeText === '') {
      if (q.required) return `question ${q.id} needs an answer`
      continue
    }
    if (!q.multiSelect && selected.length > 1) return `question ${q.id} takes one option`
    const values = new Set(q.options.map((o) => o.value))
    const unknown = selected.find((value) => !values.has(value))
    if (unknown !== undefined) return `question ${q.id} has no option ${unknown}`
    if (freeText !== '' && !q.allowFreeText) return `question ${q.id} does not take free text`
  }
  return null
}

// ---------------------------------------------------------------------------
// Providers

const PROVIDER_LABELS: Record<string, string> = {
  codex: 'Codex',
  'claude-code': 'Claude',
  pi: 'Pi',
}

export function providerLabel(providerId: string, displayNames: ReadonlyMap<string, string>): string {
  const known = displayNames.get(providerId)
  if (known !== undefined && known !== '') return known
  const fixed = PROVIDER_LABELS[providerId]
  if (fixed !== undefined) return fixed
  const name = providerId.replace(/^acp-/, '')
  return name
    .split(/[-_]/)
    .filter(Boolean)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(' ')
}

/** Context fill in percent (0..100, integer), or null when unknown. */
export function contextPercent(usage: { usedTokens: number; modelContextWindow: number } | null | undefined): number | null {
  if (usage === null || usage === undefined || !(usage.modelContextWindow > 0)) return null
  return Math.max(0, Math.min(100, Math.round((usage.usedTokens / usage.modelContextWindow) * 100)))
}
