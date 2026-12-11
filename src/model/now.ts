// «Сейчас» one-liners (SPEC §6.4) and wait phrases (SPEC §6.5): deterministic, free, structured. The plugin sends a
// `NowLine {verb, arg?, service?, toolVerb?, tool?, outbound?, step?, …}` and the helper localises it (copy keys
// now.* / wait.* / verb.*). Pure, plus a small per-thread smoother for the update-rate rules. Owned by WP-1.
import type { NowLine, NowLineCore, ToolVerb } from '../contract/v1.ts'
import type { ListRow } from '../shared/sdk-types.ts'
import { basename, clip, cutWords, oneLine, titleCase, urlHost } from './text.ts'

// ---------------------------------------------------------------------------------------------------------------
// Services and verbs (SPEC §6.4 maps)

/** MCP server id (or prefix), case-insensitive → display name. Any other id is title-cased. */
const SERVICES: ReadonlyArray<readonly [RegExp, string]> = [
  [/^asana/, 'Asana'],
  [/^slack/, 'Slack'],
  [/^(?:google[_-]?calendar|gcal|calendar)/, 'Календарь'],
  [/^(?:gmail|mail)/, 'Почта'],
  [/^(?:google[_-]?drive|drive)/, 'Диск'],
  [/^google[_-]?docs/, 'Документы'],
  [/^google[_-]?sheets/, 'Таблицы'],
  [/^fireflies/, 'Fireflies'],
  [/^notion/, 'Notion'],
  [/^(?:aside|browser)/, 'Браузер'],
  [/^n8n/, 'n8n'],
  [/^github/, 'GitHub'],
  [/^gitlab/, 'GitLab'],
  [/^linear/, 'Linear'],
  [/^figma/, 'Figma'],
]

/** Strips connector prefixes bb and providers add ("claude_ai_Asana" → "asana", "mcp-slack" → "slack"). */
export function normaliseServerId(server: string): string {
  return server
    .trim()
    .toLowerCase()
    .replace(/^(?:claude[_-]ai[_-]|mcp[_-]+|plugin[_-]+)/, '')
}

/** The display name of an MCP server / bb plugin service («Asana», «Календарь», …). */
export function serviceName(server: string): string {
  const id = normaliseServerId(server)
  for (const [re, name] of SERVICES) if (re.test(id)) return name
  return clip(titleCase(id), 100) || server
}

/** Splits a tool name into lowercase stems: "chat_postMessage" → ["chat", "post", "message"]. */
export function toolStems(tool: string): string[] {
  return tool
    .replace(/([a-z0-9])([A-Z])/g, '$1_$2')
    .toLowerCase()
    .split(/[^a-z0-9а-яё]+/u)
    .filter(Boolean)
}

/** Verb stems in priority order: outbound first (safety), then move/delete/create/update/read/search. */
const VERBS: ReadonlyArray<readonly [ToolVerb, ReadonlySet<string>]> = [
  ['send', new Set(['send', 'post', 'reply', 'publish', 'share', 'invite'])],
  ['comment', new Set(['comment'])],
  ['move', new Set(['move', 'reschedule'])],
  ['delete', new Set(['delete', 'archive', 'remove'])],
  ['create', new Set(['create', 'add'])],
  ['update', new Set(['update', 'edit', 'set', 'patch'])],
  ['read', new Set(['get', 'read', 'fetch', 'view'])],
  ['search', new Set(['search', 'list', 'find', 'query'])],
]

/** The mapped verb of a tool name, or null for an unknown stem («{Сервис}: {tool}»). */
export function toolVerb(tool: string): ToolVerb | null {
  const stems = new Set(toolStems(tool))
  for (const [verb, words] of VERBS) for (const word of words) if (stems.has(word)) return verb
  return null
}

export const isOutboundVerb = (verb: ToolVerb | null): boolean => verb === 'send' || verb === 'comment'

/** The object of a tool call: the first non-empty string among the known argument names, ≤ 36 on a word boundary. */
const OBJECT_KEYS = ['name', 'title', 'subject', 'task_name', 'channel', 'channel_name', 'query', 'q', 'summary', 'text']
export function toolObject(args: unknown): string | null {
  if (typeof args !== 'object' || args === null || Array.isArray(args)) return null
  const record = args as Record<string, unknown>
  for (const key of OBJECT_KEYS) {
    const value = record[key]
    if (typeof value === 'string' && value.trim() !== '') return cutWords(value, 36)
  }
  return null
}

/** "mcp__asana__search_tasks" → { server: "asana", tool: "search_tasks" }. */
export function splitMcpTool(tool: string): { server: string; tool: string } | null {
  const match = /^mcp__(.+?)__(.+)$/.exec(tool)
  return match === null ? null : { server: match[1] ?? '', tool: match[2] ?? '' }
}

/** A tool call as a «Сейчас» line: «Asana: переносит „Счёт Kalinka“», «Slack: отправляет ↗». */
export function toolLine(server: string | null, rawTool: string, args?: unknown): NowLine {
  const mcp = server === null ? splitMcpTool(rawTool) : null
  const srv = server ?? mcp?.server ?? null
  const tool = mcp?.tool ?? rawTool
  if (srv === null || srv === '') return { verb: 'run', arg: cutWords(tool, 40) }
  const line: NowLine = { verb: 'tool', service: serviceName(srv), tool: clip(tool, 200) }
  const verb = toolVerb(tool)
  if (verb !== null) {
    line.toolVerb = verb
    const object = toolObject(args)
    if (object !== null) line.arg = object
  }
  if (isOutboundVerb(verb)) line.outbound = true
  return line
}

// ---------------------------------------------------------------------------------------------------------------
// Commands

/** Unwraps shell wrappers providers add: `/bin/zsh -lc 'npm test'` → `npm test`; drops a leading `cd x &&`. */
export function unwrapCommand(command: string): string {
  let text = command.trim()
  for (let i = 0; i < 3; i += 1) {
    const wrapped = /^(?:\/(?:usr\/)?bin\/)?(?:ba|z)?sh\s+-l?c\s+(['"])([\s\S]*)\1$/.exec(text)
    if (wrapped === null) break
    text = (wrapped[2] ?? '').trim()
  }
  text = text.replace(/^(?:cd\s+(?:"[^"]*"|'[^']*'|\S+)\s*&&\s*)+/, '')
  return text
}

const BB_CORE = new Set([
  'thread', 'threads', 'plugin', 'plugins', 'project', 'projects', 'guide', 'help', 'config', 'settings', 'env',
  'environment', 'host', 'hosts', 'account', 'workflow', 'workflows', 'automation', 'automations', 'search', 'git',
  'status', 'version', 'login', 'logout', 'secrets', 'skill', 'skills', 'mcp', 'browser',
])

/** «Сейчас» of a shell command (SPEC §6.4 table): known commands, `bb <plugin> …` as the service, else «Выполняет …». */
export function commandLine(raw: string): NowLine {
  const command = unwrapCommand(raw)
  const first = command.split('\n')[0] ?? command
  if (/\bgit\s+push\b/.test(first)) return { verb: 'push', outbound: true }
  const bb = /(?:^|[;&|]\s*)bb\s+([a-z0-9][\w-]*)\s+([a-z][\w-]*)(.*)$/i.exec(first)
  if (bb !== null && !BB_CORE.has((bb[1] ?? '').toLowerCase())) {
    const service = bb[1] ?? ''
    const sub = bb[2] ?? ''
    const line: NowLine = { verb: 'tool', service: serviceName(service), tool: clip(sub, 200) }
    const verb = toolVerb(sub)
    if (verb !== null) line.toolVerb = verb
    if (isOutboundVerb(verb)) line.outbound = true
    const target = /(?:^|\s)["']?([#@][\w.-]+)/u.exec(bb[3] ?? '')
    if (verb !== null && target?.[1] !== undefined) line.arg = cutWords(target[1], 36)
    return line
  }
  if (isTestCommand(first)) return { verb: 'test' }
  if (isBuildCommand(first)) return { verb: 'build' }
  if (/^git\s+(?:status|diff|log|show|branch)\b/.test(first)) return { verb: 'git' }
  return { verb: 'run', arg: cutWords(first, 40) }
}

function isTestCommand(command: string): boolean {
  return (
    /\b(?:npm|pnpm|yarn|bun)\s+(?:run\s+)?test(?::[\w-]+)?\b/.test(command) ||
    /\b(?:vitest|jest|pytest|mocha|playwright\s+test)\b/.test(command) ||
    /\bnode\s+(?:[^\n]*\s)?--test\b/.test(command) ||
    /\b(?:go|cargo|swift|deno|mix)\s+test\b/.test(command) ||
    /\bxcodebuild\b[^\n]*\btest\b/.test(command) ||
    /--selftest\b/.test(command)
  )
}

function isBuildCommand(command: string): boolean {
  return (
    /\b(?:npm|pnpm|yarn|bun)\s+(?:run\s+)?build(?::[\w-]+)?\b/.test(command) ||
    /\b(?:tsc|swiftc|xcodebuild|esbuild|vite\s+build|webpack)\b/.test(command) ||
    /\b(?:cargo|go|swift)\s+build\b/.test(command) ||
    /\bbb\s+plugin\s+build\b/.test(command) ||
    /(?:^|\s|\/)(?:make|build\.sh)(?:\s|$)/.test(command)
  )
}

// ---------------------------------------------------------------------------------------------------------------
// Timeline items → NowLine

type Loose = Record<string, unknown>
const str = (value: unknown): string | null => (typeof value === 'string' && value.trim() !== '' ? value : null)
const obj = (value: unknown): Loose | null =>
  typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Loose) : null
const arr = (value: unknown): unknown[] => (Array.isArray(value) ? value : [])

/** One timeline item as a «Сейчас» line; null for items that are not agent activity (user messages, plans). */
export function lineFromItem(item: Loose): NowLine | null {
  switch (str(item.type) ?? '') {
    case 'commandExecution':
      return commandLine(str(item.command) ?? '')
    case 'fileChange': {
      const paths = arr(item.changes)
        .map((c) => str(obj(c)?.path))
        .filter((p): p is string => p !== null)
      const first = paths[0]
      if (first === undefined) return { verb: 'edit' }
      return { verb: 'edit', arg: clip(basename(first), 200), more: paths.length - 1 }
    }
    case 'fileRead': {
      const path = str(item.path)
      return path === null ? { verb: 'read' } : { verb: 'read', arg: clip(basename(path), 200) }
    }
    case 'search': {
      const query = str(item.query)
      return query === null ? { verb: 'search' } : { verb: 'search', arg: cutWords(query, 36) }
    }
    case 'webSearch':
      return { verb: 'web' }
    case 'webFetch': {
      const url = str(item.url)
      return url === null ? { verb: 'web' } : { verb: 'fetch', arg: clip(urlHost(url), 200) }
    }
    case 'toolCall':
      return toolLine(str(item.server), str(item.tool) ?? 'tool', item.arguments)
    case 'delegation': {
      const what = str(item.label) ?? str(item.summary)
      return what === null ? { verb: 'delegate' } : { verb: 'delegate', arg: cutWords(what, 60) }
    }
    case 'backgroundTask': {
      const what = str(item.workflowName) ?? str(item.description)
      return what === null ? { verb: 'bg' } : { verb: 'bg', arg: cutWords(what, 60) }
    }
    case 'planSteps': {
      const steps = arr(item.steps).map(obj)
      if (steps.length === 0) return null
      const completed = steps.filter((s) => s?.status === 'completed').length
      const active = steps.some((s) => s?.status === 'active') ? 1 : 0
      return { verb: 'plan', step: { i: Math.min(steps.length, completed + active), n: steps.length } }
    }
    case 'reasoning':
      return { verb: 'think' }
    case 'agentMessage':
      return { verb: 'write' }
    case 'contextCompaction':
      return { verb: 'compact' }
    case 'imageView':
      return { verb: 'image' }
    case 'imageGeneration':
      return { verb: 'imageGen' }
    case 'extension': {
      const label = str(obj(obj(item.presentation)?.label)?.pending)
      return label === null ? null : { verb: 'run', arg: cutWords(label, 40) }
    }
    default:
      return null
  }
}

export interface ItemEventLike {
  type: string
  createdAt: number
  data: unknown
}

export interface CurrentItem {
  line: NowLine
  /** when the item started (or the last item completed, for «Думает…» between items) */
  since: number
  /** newest item event seen (for the stall clock) */
  lastItemAt: number | null
}

/**
 * The newest `item/started` without a matching `item/completed` (same item id). Between items (everything
 * completed) the agent is thinking since the last completion. `events` may come in any order.
 */
export function currentItem(events: readonly ItemEventLike[]): CurrentItem | null {
  const sorted = [...events].sort((a, b) => b.createdAt - a.createdAt)
  const lastItemAt = sorted[0]?.createdAt ?? null
  const completed = new Set<string>()
  for (const event of sorted) {
    const id = str(obj(obj(event.data)?.item)?.id)
    if (event.type === 'item/completed' && id !== null) completed.add(id)
  }
  for (const event of sorted) {
    if (event.type !== 'item/started') continue
    const item = obj(obj(event.data)?.item)
    if (item === null) continue
    const id = str(item.id)
    if (id !== null && completed.has(id)) continue
    const line = lineFromItem(item)
    if (line === null) continue
    return { line, since: event.createdAt, lastItemAt }
  }
  const last = sorted.find((e) => e.type === 'item/completed')
  return last === undefined ? null : { line: { verb: 'think' }, since: last.createdAt, lastItemAt }
}

// ---------------------------------------------------------------------------------------------------------------
// Waits (SPEC §6.5)

export interface WaitInput {
  row: Pick<ListRow, 'runtime' | 'activity' | 'environmentName' | 'environmentHostId'>
  /** busy direct children (live, queued or waiting for you) */
  busyChildren: number
  /** workflow name from experimental_backgroundTasks.list (viewport rows only) */
  workflow: string | null
  /** background command description (viewport rows only) */
  background: string | null
}

/** The wait phrase of a thread that does not move by itself, or null. */
export function waitLine(input: WaitInput): NowLine | null {
  const { row } = input
  switch (row.runtime.displayStatus) {
    case 'pending':
      return { verb: 'limit' }
    case 'waiting-for-host': {
      const name = row.environmentName ?? row.environmentHostId
      return name === null || name === undefined ? { verb: 'host' } : { verb: 'host', arg: clip(oneLine(name), 200) }
    }
    case 'provisioning':
      return { verb: 'provisioning' }
    case 'starting':
      return { verb: 'starting' }
    case 'stopping':
      return { verb: 'stopping' }
    case 'idle': {
      if (input.busyChildren > 0) return { verb: 'waitChildren', n: input.busyChildren }
      if (row.activity.activeWorkflowCount > 0 && input.workflow !== null) {
        return { verb: 'workflow', arg: cutWords(input.workflow, 60) }
      }
      if (row.activity.activeBackgroundCommandCount > 0 && input.background !== null) {
        return { verb: 'bg', arg: cutWords(input.background, 60) }
      }
      return null
    }
    default:
      return null
  }
}

/** «Молчит {n} мин · последнее: {last}». */
export function silentLine(minutes: number, last: NowLine | null): NowLine {
  const line: NowLine = { verb: 'silent', minutes: Math.max(0, Math.floor(minutes)) }
  const core = last === null ? null : coreOf(last)
  if (core !== null) line.last = core
  return line
}

/** A line without its silence wrapper (what `silent.last` may carry). */
export function coreOf(line: NowLine): NowLineCore | null {
  if (line.verb === 'silent') return line.last ?? null
  const { minutes: _m, last: _l, ...core } = line
  return core
}

// ---------------------------------------------------------------------------------------------------------------
// Update-rate rules (SPEC §6.4): ≤ 1 change per 2 s per row; a line stays ≥ 1.5 s; «Думает…» only after 1.5 s and
// never replaces a tool line younger than 3 s.

export const NOW_MIN_CHANGE_MS = 2_000
export const NOW_MIN_STAY_MS = 1_500
export const THINK_AFTER_MS = 1_500
export const TOOL_KEEP_MS = 3_000

const THINKING = new Set<NowLine['verb']>(['think'])

export interface SmoothState {
  line: NowLine | null
  shownAt: number
}

/**
 * Decides whether a freshly read line replaces the shown one. Returns the line to show now and, when the candidate
 * is held back, the time to re-offer it.
 */
export function smooth(
  current: SmoothState | undefined,
  candidate: CurrentItem | null,
  now: number,
): { show: NowLine | null; changed: boolean; retryAt: number | null } {
  const shown = current?.line ?? null
  const next = candidate?.line ?? null
  if (sameLine(shown, next)) return { show: shown, changed: false, retryAt: null }
  if (next !== null && THINKING.has(next.verb) && candidate !== null) {
    const eligible = candidate.since + THINK_AFTER_MS
    if (now < eligible) return { show: shown, changed: false, retryAt: eligible }
    if (shown !== null && !THINKING.has(shown.verb) && current !== undefined && now - current.shownAt < TOOL_KEEP_MS) {
      return { show: shown, changed: false, retryAt: current.shownAt + TOOL_KEEP_MS }
    }
  }
  if (current !== undefined && shown !== null) {
    const earliest = current.shownAt + Math.max(NOW_MIN_CHANGE_MS, NOW_MIN_STAY_MS)
    if (now < earliest) return { show: shown, changed: false, retryAt: earliest }
  }
  return { show: next, changed: true, retryAt: null }
}

export function sameLine(a: NowLine | null, b: NowLine | null): boolean {
  if (a === null || b === null) return a === b
  return JSON.stringify(a) === JSON.stringify(b)
}
