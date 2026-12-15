// Contract `domovoy.v1`: the wire between the plugin server (TypeScript) and the native helper (Swift).
//
// SINGLE SOURCE OF TRUTH (SPEC §10.6). Owned by WP-0 (lead) and FROZEN: a package that needs a change asks the lead,
// who updates this file, the Swift mirror (native/Sources/Model/Contract.swift) and the fixtures in one change.
//
//   - test/contract.test.ts writes src/contract/v1.schema.json (z.toJSONSchema) and src/contract/fixtures/*.json
//     from src/contract/fixtures.ts, and round-trips every fixture through these schemas;
//   - `Domovoy --selftest` decodes every fixture with the hand-written Codable mirror and re-encodes it to prove the
//     mirror is complete (no codegen, no hand-kept defaults on two sides).
//
// Conventions:
//   - timestamps are ISO-8601 strings (`Instant`); durations are integer milliseconds (`…Ms`);
//   - `x: T | null` fields are always present; `x?: T` fields may be absent (never null);
//   - every object is strict on the server side (unknown keys are a bug); the Swift side is tolerant
//     (unknown enum → .unknown, missing optionals → nil, bad array items skipped).
//
// Transport (all on 127.0.0.1, header `x-bb-plugin-token`; base `/api/v1/plugins/domovoy/http`):
//   GET  /v1/snapshot → Snapshot
//   WS   /v1/stream   → server: hello, snapshot, patch, transient, bye, pong · client: hello, viewport, presence,
//                        resync, log, ping
//   POST /v1/intent   → IntentResult   (body: Intent, ≤ 128 KB)
//   POST /v1/conversation → ConversationPage (body: ConversationRequest, ≤ 8 KB)
//   POST /v1/hand → HandReply (body: HandRequest)
//   GET  /v1/health   → Health
import { z } from 'zod'

export const CONTRACT = 'domovoy.v1' as const
export const CONTRACT_MAJOR = 1
export const ROUTES = {
  snapshot: '/v1/snapshot',
  stream: '/v1/stream',
  intent: '/v1/intent',
  hand: '/v1/hand',
  conversation: '/v1/conversation',
  health: '/v1/health',
} as const
export const TOKEN_HEADER = 'x-bb-plugin-token'
export const MAX_INTENT_BYTES = 128 * 1024
/** Helper process exit codes the supervisor acts on (SPEC §10.9). */
export const EXIT_CODES = { ok: 0, badHandshake: 64, contractMismatch: 65, unauthorized: 66, alreadyRunning: 73 } as const

// ---------------------------------------------------------------------------------------------------------------
// Primitives

const Id = z.string().min(1).max(200)
const Count = z.number().int().min(0)
const Percent = z.number().min(0).max(100)
/** ISO-8601 timestamp, e.g. "2026-12-11T17:42:00.000Z". */
export const Instant = z.iso.datetime({ offset: true })
const Text = z.string().max(64_000)

export const Lang = z.enum(['ru', 'en'])
export type Lang = z.infer<typeof Lang>

/** A thread title split into the user's category prefix («ops», «fix», …) and the rest (SPEC §6.3). */
export const Title = z.strictObject({ tag: z.string().max(24).nullable(), text: z.string().max(2_000) })
export type Title = z.infer<typeof Title>

/** `mark` is the index of the dusty project colour (Tokens.projectMarks, 0…7), from a stable hash of the id. */
export const ProjectRef = z.strictObject({ id: Id, name: z.string().max(200), mark: z.number().int().min(0).max(7) })
export type ProjectRef = z.infer<typeof ProjectRef>

/** One step of a breadcrumb: an ancestor thread. */
export const Crumb = z.strictObject({ threadId: Id, title: Title })
export type Crumb = z.infer<typeof Crumb>

// ---------------------------------------------------------------------------------------------------------------
// Requests (attention): normalised bb interactions (SPEC §6.7, §10.4)

export const RequestKind = z.enum(['question', 'plan', 'approval', 'form'])
export type RequestKind = z.infer<typeof RequestKind>

export const QuestionOption = z.strictObject({
  label: z.string().max(500),
  value: z.string().max(2_000),
  description: z.string().max(2_000).nullable(),
})
export type QuestionOption = z.infer<typeof QuestionOption>

export const Question = z.strictObject({
  id: Id,
  prompt: Text,
  shortLabel: z.string().max(200).nullable(),
  multiSelect: z.boolean(),
  allowFreeText: z.boolean(),
  required: z.boolean(),
  options: z.array(QuestionOption).max(50),
})
export type Question = z.infer<typeof Question>

export const Decision = z.enum(['allow_once', 'allow_for_session', 'deny'])
export type Decision = z.infer<typeof Decision>

export const ApprovalSubject = z.enum(['command', 'file_change', 'permission_grant', 'tool_use'])
export type ApprovalSubject = z.infer<typeof ApprovalSubject>

/** Why an approval is irreversible (SPEC §6.7): copy keys `danger.<value>`. */
export const Danger = z.enum(['rm', 'sudo', 'forcePush', 'reset', 'drop', 'send'])
export type Danger = z.infer<typeof Danger>

export const CommandAction = z.strictObject({ kind: z.enum(['read', 'list', 'search', 'other']), n: Count })
export type CommandAction = z.infer<typeof CommandAction>

export const FileChange = z.strictObject({
  path: z.string().max(4_000),
  kind: z.enum(['add', 'update', 'delete']),
  /** Added / removed lines from the matching timeline item; null until read (SPEC §10.5: only when shown). */
  plus: Count.nullable(),
  minus: Count.nullable(),
})
export type FileChange = z.infer<typeof FileChange>

export const Approval = z.strictObject({
  subject: ApprovalSubject,
  /** Exactly bb's `availableDecisions`; the helper offers nothing else. */
  decisions: z.array(Decision).min(1).max(3),
  reason: z.string().max(4_000).nullable(),
  /** subject = command */
  command: z
    .strictObject({ text: Text, cwd: z.string().max(4_000).nullable(), actions: z.array(CommandAction).max(20) })
    .optional(),
  /** subject = file_change */
  files: z.array(FileChange).max(200).optional(),
  /** subject = permission_grant */
  grant: z
    .strictObject({ read: z.array(z.string()).max(100), write: z.array(z.string()).max(100), network: z.boolean() })
    .optional(),
  /** subject = tool_use; `service` uses the «Сейчас» service map (SPEC §6.4) */
  tool: z
    .strictObject({
      service: z.string().max(100).nullable(),
      tool: z.string().max(200),
      label: z.string().max(500).nullable(),
      detail: z.string().max(2_000).nullable(),
    })
    .optional(),
  danger: Danger.nullable(),
})
export type Approval = z.infer<typeof Approval>

const RequestBase = z.strictObject({
  /** = bb interaction id */
  id: Id,
  threadId: Id,
  /** root thread id of the family that holds the request */
  familyId: Id,
  createdAt: Instant,
  expiresAt: Instant.nullable(),
  /** title of the thread that asks */
  title: Title,
  /** ancestors of the asking thread, root first; [] for a root request */
  breadcrumb: z.array(Crumb).max(16),
  project: ProjectRef,
  /** provider display name, only when it is not the dominant provider (the badge) */
  provider: z.string().max(100).nullable(),
  /** provider display name, always (card header «Codex · gpt-5.5 high») */
  providerName: z.string().max(100),
  model: z.string().max(200).nullable(),
})

export const Request = z.discriminatedUnion('kind', [
  RequestBase.extend({
    kind: z.literal('question'),
    question: z.strictObject({ questions: z.array(Question).min(1).max(20) }),
  }),
  RequestBase.extend({ kind: z.literal('approval'), approval: Approval }),
  RequestBase.extend({
    kind: z.literal('plan'),
    plan: z.strictObject({
      /** Markdown, ≤ 32 KB */
      markdown: z.string().max(32_768),
      steps: Count,
      path: z.string().max(4_000).nullable(),
    }),
  }),
  RequestBase.extend({ kind: z.literal('form'), form: z.strictObject({ title: z.string().max(500) }) }),
])
export type Request = z.infer<typeof Request>

// ---------------------------------------------------------------------------------------------------------------
// Families (SPEC §6.1–6.6)

export const FamilyState = z.enum(['needs', 'failed', 'stalled', 'running', 'queued', 'done', 'idle'])
export type FamilyState = z.infer<typeof FamilyState>

/**
 * Panel lane a family row belongs to (SPEC §6.2), decided by the plugin so the helper never re-derives it:
 * `needs` = failed family, or a family whose only news is a request (its request rows show in «Ждут вас», the family
 * row itself only when failed); `working` = any live member (running, stalled, queued) and not failed — also when a
 * descendant's request is hoisted; `done` = settled and unread; `idle` = the «Спят» section.
 */
export const Lane = z.enum(['needs', 'working', 'done', 'idle'])
export type Lane = z.infer<typeof Lane>

export const Seg = z.enum(['done', 'live', 'needs', 'failed', 'queued'])
export type Seg = z.infer<typeof Seg>

export const NowVerb = z.enum([
  'test', 'build', 'push', 'git', 'run', 'edit', 'read', 'search', 'web', 'fetch', 'tool', 'delegate', 'bg',
  'plan', 'think', 'write', 'compact', 'image', 'imageGen', 'waitChildren', 'workflow', 'limit', 'host',
  'provisioning', 'starting', 'stopping', 'silent',
])
export type NowVerb = z.infer<typeof NowVerb>

export const ToolVerb = z.enum(['search', 'read', 'create', 'update', 'move', 'send', 'comment', 'delete'])
export type ToolVerb = z.infer<typeof ToolVerb>

const NowLineCoreShape = {
  verb: NowVerb,
  /** run: command (≤ 40); edit/read: file; search: query; fetch: host; tool: object «…» (≤ 36); delegate/bg: text;
   *  workflow: name; host: host name */
  arg: z.string().max(200).optional(),
  /** waitChildren: number of children it waits on */
  n: Count.optional(),
  /** edit: number of further files («+2 файла») */
  more: Count.optional(),
  /** tool: service display name («Asana», «Календарь») */
  service: z.string().max(100).optional(),
  /** tool: mapped verb; absent for an unknown stem (then `tool` is shown) */
  toolVerb: ToolVerb.optional(),
  /** tool: raw tool name */
  tool: z.string().max(200).optional(),
  /** external send ↗ (SPEC §6.4) */
  outbound: z.boolean().optional(),
  /** plan: step i of n */
  step: z.strictObject({ i: Count, n: Count }).optional(),
}
/** The «Сейчас» line without its silence wrapper (what `silent.last` carries). */
export const NowLineCore = z.strictObject(NowLineCoreShape)
export type NowLineCore = z.infer<typeof NowLineCore>
/** Structured «Сейчас» / wait phrase; the helper localises it (SPEC §6.4, §6.5, copy keys now.* and wait.*). */
export const NowLine = z.strictObject({
  ...NowLineCoreShape,
  /** silent: minutes since the last item */
  minutes: Count.optional(),
  /** silent: the last «Сейчас» line before the silence */
  last: NowLineCore.optional(),
})
export type NowLine = z.infer<typeof NowLine>

/** Итог line and facts (SPEC §6.8). */
export const Result = z.strictObject({
  /** ≤ 160 characters, Markdown stripped */
  line: z.string().max(200),
  facts: z.strictObject({
    durationMs: Count.nullable(),
    children: z.strictObject({ done: Count, total: Count, failed: Count }).nullable(),
    link: z.strictObject({ label: z.string().max(40), url: z.string().max(2_000) }).nullable(),
  }),
  /** «В ответе есть вопрос» */
  hasQuestion: z.boolean(),
})
export type Result = z.infer<typeof Result>

/** Why a turn died; `rateLimit` selects the limit variant of the failure card (SPEC §6.7). */
export const TurnError = z.strictObject({
  text: z.string().max(4_000),
  rateLimit: z.strictObject({ provider: z.string().max(100), resetsAt: Instant.nullable() }).nullable(),
})
export type TurnError = z.infer<typeof TurnError>

/** A notable descendant shown under an expanded family (SPEC §6.3 member row, §6.6 expansion). */
export const Member = z.strictObject({
  id: Id,
  /** 1 = child, 2 = grandchild, … */
  depth: z.number().int().min(1).max(64),
  title: Title,
  state: FamilyState,
  now: NowLine.nullable(),
  /** age anchor: turn start (running), request time (needs), failure / settle time */
  since: Instant,
  /** reason when state = failed */
  error: TurnError.nullable(),
  /** only when it differs from the root's project */
  project: ProjectRef.optional(),
})
export type Member = z.infer<typeof Member>

export const Rollup = z.strictObject({
  total: Count,
  done: Count,
  live: Count,
  needs: Count,
  failed: Count,
  queued: Count,
})
export type Rollup = z.infer<typeof Rollup>

export const MoreMembers = z.strictObject({ n: Count, done: Count, live: Count, queued: Count, failed: Count })
export type MoreMembers = z.infer<typeof MoreMembers>

export const Family = z.strictObject({
  /** = root thread id */
  id: Id,
  /** position in the rank order (SPEC §6.2), 0 = first */
  rank: Count,
  state: FamilyState,
  /** Own state when descendants change the family's status. */
  rootState: FamilyState.optional(),
  /** Root status boundary when a child or background job keeps the family clock running. */
  rootSince: Instant.optional(),
  lane: Lane,
  title: Title,
  project: ProjectRef,
  /** provider display name, only when it is not the dominant provider */
  provider: z.string().max(100).nullable(),
  /** provider display name, always (result card header) */
  providerName: z.string().max(100),
  model: z.string().max(200).nullable(),
  /** age anchor of the row (SPEC §6.3 «Age») */
  since: Instant,
  unread: z.boolean(),
  pinned: z.boolean(),
  now: NowLine.nullable(),
  result: Result.nullable(),
  error: TurnError.nullable(),
  /** families with children only */
  rollup: Rollup.nullable(),
  /** ≤ 24 segments, sorted done → live → queued → needs → failed; > 24 children → proportional groups */
  ladder: z.array(Seg).max(24).nullable(),
  /** ≤ 8 notable members (not done first: needs, failed, stalled/live, queued) */
  members: z.array(Member).max(8),
  /** the rest, for «ещё 21: 18 готово, …» */
  more: MoreMembers.nullable(),
  /** context window use in percent; only ≥ 70 is shown */
  context: Percent.nullable(),
  /** queued user messages («+1 в очереди») */
  queued: Count,
  /** background work label («фон: workflow») */
  background: z.string().max(200).nullable(),
  /** pending requests of this family at any depth, oldest first (hoisting) */
  requestIds: z.array(Id).max(100),
})
export type Family = z.infer<typeof Family>

// ---------------------------------------------------------------------------------------------------------------
// Ears, counts, meters, state (SPEC §4.2, §6.9, §9)

export const LeftEar = z.discriminatedUnion('kind', [
  /** L1: glyph = kind of the oldest request, count = all pending requests */
  z.strictObject({ kind: z.literal('needs'), glyph: RequestKind, count: Count }),
  /** L2 */
  z.strictObject({ kind: z.literal('failed'), count: Count }),
  /** L3 */
  z.strictObject({ kind: z.literal('done'), count: Count }),
  /** L4 (dozing mark when the right ear has content) or nothing */
  z.strictObject({ kind: z.literal('none') }),
])
export type LeftEar = z.infer<typeof LeftEar>

export const RightEar = z.discriminatedUnion('kind', [
  /** R1: progress = Σdone/Σtotal over running families with children (0…1), null = plain 30 % circle */
  z.strictObject({ kind: z.literal('work'), count: Count, progress: z.number().min(0).max(1).nullable() }),
  /** R2: every running family is silent */
  z.strictObject({ kind: z.literal('stalled'), count: Count }),
  /** R3 */
  z.strictObject({ kind: z.literal('none') }),
])
export type RightEar = z.infer<typeof RightEar>

export const Ears = z.strictObject({
  left: LeftEar,
  right: RightEar,
  /** fuel line under the right ear: any window ≥ 85 % (amber) / ≥ 95 % (coral) */
  fuel: z.enum(['amber', 'coral']).nullable(),
  /** Тишина: the moon replaces the ring */
  quiet: z.boolean(),
})
export type Ears = z.infer<typeof Ears>

export const Counts = z.strictObject({
  requests: Count,
  /** failed families */
  failed: Count,
  /** done, unread families */
  done: Count,
  /** families with a live member, not failed (= the right ear count) */
  working: Count,
  /** working families whose live members are all silent */
  stalled: Count,
  /** idle roots («Спят: N тредов») */
  idle: Count,
  lanes: z.strictObject({ all: Count, needs: Count, working: Count, done: Count }),
})
export type Counts = z.infer<typeof Counts>

export const Meter = z.strictObject({
  /** provider id, e.g. "codex" */
  provider: z.string().max(100),
  /** display name, e.g. "Codex" */
  providerName: z.string().max(100),
  /** the window label as supplied («Weekly limit», «5-hour», «Weekly · gpt-5.5») */
  window: z.string().max(100),
  /** mapped label (copy keys meter.window.*); null = show `window` as is */
  windowKey: z.enum(['week', '5h']).nullable(),
  /** consumed, 0…100 */
  usedPercent: Percent,
  resetsAt: Instant.nullable(),
  /** epoch ms of provider-usage-local's observation */
  observedAt: z.number().int().min(0).nullable(),
})
export type Meter = z.infer<typeof Meter>

export const Hygiene = z.strictObject({ live: Count, stale: Count, staleDays: Count })
export type Hygiene = z.infer<typeof Hygiene>

/** The subset of plugin settings the helper renders with (SPEC §9.1). */
export const HelperSettings = z.strictObject({
  hotkey: z.string().max(64),
  showWork: z.enum(['always', 'hover']),
  signals: z.enum(['all', 'questions', 'off']),
  sound: z.boolean(),
  volume: z.number().int().min(0).max(100),
  debugLog: z.boolean(),
  meters: z.boolean(),
})
export type HelperSettings = z.infer<typeof HelperSettings>

export const SessionState = z.strictObject({
  /** Тишина until (runtime state in plugin kv), null = off */
  quietUntil: Instant.nullable(),
  /** Режим показа */
  presenting: z.boolean(),
  /** «Не закрывать» */
  pinned: z.boolean(),
  lang: Lang,
  settings: HelperSettings,
})
export type SessionState = z.infer<typeof SessionState>

// ---------------------------------------------------------------------------------------------------------------
// Server → helper messages

export const Snapshot = z.strictObject({
  type: z.literal('snapshot'),
  rev: Count,
  now: Instant,
  ears: Ears,
  /** every pending request, oldest first */
  requests: z.array(Request).max(500),
  /** ranked families (≤ 60 live) followed by ≤ 10 most recent idle roots */
  families: z.array(Family).max(80),
  counts: Counts,
  /** null = provider-usage-local missing or meters off */
  usage: z.array(Meter).max(20).nullable(),
  hygiene: Hygiene,
  state: SessionState,
})
export type Snapshot = z.infer<typeof Snapshot>

export const PatchOp = z.discriminatedUnion('op', [
  /** upsert: the whole small Family */
  z.strictObject({ op: z.literal('family'), family: Family }),
  z.strictObject({ op: z.literal('familyRemove'), id: Id }),
  /** full family order (ids), sent when the rank order changed */
  z.strictObject({ op: z.literal('order'), ids: z.array(Id).max(80) }),
  /** the full request list, oldest first */
  z.strictObject({ op: z.literal('requests'), requests: z.array(Request).max(500) }),
  z.strictObject({ op: z.literal('ears'), ears: Ears }),
  z.strictObject({ op: z.literal('counts'), counts: Counts }),
  z.strictObject({ op: z.literal('usage'), usage: z.array(Meter).max(20).nullable() }),
  z.strictObject({ op: z.literal('hygiene'), hygiene: Hygiene }),
  z.strictObject({ op: z.literal('state'), state: SessionState }),
])
export type PatchOp = z.infer<typeof PatchOp>

/** ≤ 4 Hz; `rev` = previous + 1, a gap makes the helper send `resync`. */
export const Patch = z.strictObject({ type: z.literal('patch'), rev: Count, ops: z.array(PatchOp).min(1).max(200) })
export type Patch = z.infer<typeof Patch>

export const ToastItem = z.strictObject({ familyId: Id, title: Title, result: Result })
export type ToastItem = z.infer<typeof ToastItem>

const TransientBase = z.strictObject({
  type: z.literal('transient'),
  /** the helper keeps the last 64 ids and ignores repeats */
  id: Id,
  at: Instant,
})
/** Server-owned one-shot moments (SPEC §4.17); the helper never infers them from diffs. */
export const Transient = z.discriminatedUnion('kind', [
  TransientBase.extend({
    kind: z.literal('alert'),
    /** requests within 2 s share one alert (pager) */
    requestIds: z.array(Id).min(1).max(20),
    nod: z.boolean(),
    /** false = ears only (settings.signals / children) */
    signal: z.boolean(),
    cue: z.literal('knock').nullable(),
  }),
  TransientBase.extend({
    kind: z.literal('failure'),
    familyId: Id,
    signal: z.boolean(),
    cue: z.literal('fail').nullable(),
  }),
  TransientBase.extend({
    kind: z.literal('toast'),
    /** completions within 20 s, max 3 shown */
    items: z.array(ToastItem).min(1).max(10),
    cue: z.literal('done').nullable(),
  }),
  TransientBase.extend({
    kind: z.literal('digest'),
    awayMs: Count,
    counts: z.strictObject({ needs: Count, done: Count, failed: Count }),
    cue: z.literal('knock').nullable(),
  }),
])
export type Transient = z.infer<typeof Transient>

export const ServerHello = z.strictObject({
  type: z.literal('hello'),
  contract: z.literal(CONTRACT),
  /** plugin version (package.json) */
  plugin: z.string().max(40),
  rev: Count,
})
export type ServerHello = z.infer<typeof ServerHello>

/** `contract` → the helper exits 65 and the supervisor rebuilds; the others are informational. */
export const Bye = z.strictObject({ type: z.literal('bye'), reason: z.enum(['contract', 'disabled', 'shutdown']) })
export type Bye = z.infer<typeof Bye>

/** Echoes `ping.at`. */
export const Pong = z.strictObject({ type: z.literal('pong'), at: z.number().int().min(0) })
export type Pong = z.infer<typeof Pong>

export const HandChanged = z.strictObject({ type: z.literal('handChanged'), id: z.uuid() })
export const ServerMessage = z.discriminatedUnion('type', [ServerHello, Snapshot, Patch, Transient, Bye, Pong, HandChanged])
export type ServerMessage = z.infer<typeof ServerMessage>

// ---------------------------------------------------------------------------------------------------------------
// Helper → server messages (WS)

/** Notch geometry as the helper measured it (SPEC §3.1), for `status` / `doctor`. */
export const Geometry = z.strictObject({
  mode: z.enum(['notch', 'capsule']),
  screen: z.strictObject({ w: z.number().min(0), h: z.number().min(0), scale: z.number().min(0) }),
  /** N.w × N.h; null without a notch */
  notch: z.strictObject({ w: z.number().min(0), h: z.number().min(0) }).nullable(),
  /** M */
  menuBar: z.number().min(0),
  /** G, the free gap right of the notch; null = unknown (P0) */
  gap: z.number().nullable(),
  /** current ear width E */
  ear: z.number().min(0),
})
export type Geometry = z.infer<typeof Geometry>

export const HotkeyReport = z.strictObject({
  chord: z.string().max(64),
  ok: z.boolean(),
  /** e.g. "taken" (eventHotKeyExistsErr), "invalid", "reserved" */
  error: z.string().max(200).nullable(),
})
export type HotkeyReport = z.infer<typeof HotkeyReport>

export const ClientHello = z.strictObject({
  type: z.literal('hello'),
  contract: z.string().max(40),
  /** build hash of the helper */
  helper: z.string().max(64),
  geometry: Geometry.nullable(),
  hotkey: HotkeyReport.nullable(),
})
export type ClientHello = z.infer<typeof ClientHello>

/** What is on screen, so the plugin reads detail only for it (SPEC §10.5). Debounced 200 ms by the helper. */
export const Viewport = z.strictObject({
  type: z.literal('viewport'),
  surface: z.enum(['none', 'peek', 'panel', 'card']),
  familyIds: z.array(Id).max(40),
  expanded: Id.nullable(),
  cardRequestId: Id.nullable(),
  resultFamilyId: Id.nullable(),
})
export type Viewport = z.infer<typeof Viewport>

export const Presence = z.strictObject({
  type: z.literal('presence'),
  /** locked or asleep */
  away: z.boolean(),
  bbFrontmost: z.boolean(),
  /** null = not detected (P0) */
  fullscreen: z.boolean().nullable(),
  reduceMotion: z.boolean(),
  /** sent after a hotkey (re-)registration */
  hotkey: HotkeyReport.optional(),
})
export type Presence = z.infer<typeof Presence>

/** After a rev gap: the server answers with a snapshot. */
export const Resync = z.strictObject({ type: z.literal('resync'), rev: Count })
export type Resync = z.infer<typeof Resync>

/** Helper log line, re-logged as `[domovoy:helper]` (≤ 20 lines/s). Never tokens or thread text > 80 chars. */
export const LogLine = z.strictObject({
  type: z.literal('log'),
  lvl: z.enum(['debug', 'info', 'warn', 'error']),
  area: z.string().max(40),
  msg: z.string().max(2_000),
})
export type LogLine = z.infer<typeof LogLine>

export const Ping = z.strictObject({ type: z.literal('ping'), at: z.number().int().min(0) })
export type Ping = z.infer<typeof Ping>

export const ClientMessage = z.discriminatedUnion('type', [ClientHello, Viewport, Presence, Resync, LogLine, Ping])
export type ClientMessage = z.infer<typeof ClientMessage>

// ---------------------------------------------------------------------------------------------------------------
// Intents (POST /v1/intent) and results (SPEC §5.4, §10.7)

export const AnswerValue = z.strictObject({
  selected: z.array(z.string().max(2_000)).max(50),
  freeText: z.string().max(8_000).optional(),
})
export type AnswerValue = z.infer<typeof AnswerValue>

export const Intent = z.discriminatedUnion('type', [
  z.strictObject({ type: z.literal('open'), threadId: Id }),
  z.strictObject({ type: z.literal('decide'), requestId: Id, decision: Decision }),
  z.strictObject({ type: z.literal('denyWithReason'), requestId: Id, text: z.string().trim().min(1).max(8_000) }),
  z.strictObject({ type: z.literal('answer'), requestId: Id, answers: z.record(Id, AnswerValue) }),
  z.strictObject({ type: z.literal('revisePlan'), requestId: Id, text: z.string().trim().min(1).max(8_000) }),
  /** idle → send auto; running → queue-if-active, or steer-if-supported when `steer` */
  z.strictObject({ type: z.literal('reply'), threadId: Id, text: z.string().trim().min(1).max(64_000), steer: z.boolean() }),
  /** family: stop every running member, deepest first */
  z.strictObject({ type: z.literal('stop'), threadId: Id, family: z.boolean() }),
  /** at: retry after the limit reset (threads.retry sendAt) */
  z.strictObject({ type: z.literal('retry'), threadId: Id, at: Instant.nullable() }),
  z.strictObject({ type: z.literal('markRead'), threadIds: z.array(Id).min(1).max(200) }),
  z.strictObject({ type: z.literal('archive'), rootId: Id }),
  z.strictObject({ type: z.literal('undo'), token: Id }),
  z.strictObject({ type: z.literal('quiet'), until: z.enum(['1h', 'morning', 'off']) }),
  z.strictObject({ type: z.literal('presenting'), on: z.boolean() }),
  z.strictObject({ type: z.literal('pin'), on: z.boolean() }),
  /** P1 */
  z.strictObject({ type: z.literal('search'), query: z.string().max(500) }),
  /** P1 (in-panel hotkey recorder) */
  z.strictObject({ type: z.literal('setSetting'), key: z.literal('hotkey'), value: z.string().max(64) }),
])
export type Intent = z.infer<typeof Intent>
export type IntentType = Intent['type']

/** Copy keys (SPEC §8) the plugin may name as the confirmation flash. */
export const FlashKey = z.enum([
  'ok.allowed', 'ok.session', 'ok.denied', 'ok.deniedReason', 'ok.deniedReasonFailed',
  'ok.answered', 'ok.planApproved', 'ok.planRevised', 'ok.keepPlanning',
  'ok.sent', 'ok.queued', 'ok.steered', 'ok.stopped', 'ok.retrying', 'ok.retryAt',
  'ok.read', 'ok.archived', 'ok.restored', 'ok.cancelled',
  'quiet.until', 'quiet.off', 'present.on', 'present.off', 'menu.pin',
])
export type FlashKey = z.infer<typeof FlashKey>

export const IntentErrorCode = z.enum([
  'already_resolved', 'expired', 'not_found', 'offline', 'invalid', 'sdk_error', 'unsupported',
])
export type IntentErrorCode = z.infer<typeof IntentErrorCode>

export const IntentResult = z.discriminatedUnion('ok', [
  z.strictObject({
    ok: z.literal(true),
    /** null = no band flash (e.g. open: the panel collapses) */
    flash: FlashKey.nullable(),
    /** placeholders of the flash copy, e.g. {n:"25"} for ok.archived, {time:"19:10"} for ok.retryAt */
    args: z.record(z.string().max(40), z.string().max(200)).optional(),
    /** ⌘Z within 8 s → intent undo */
    undoToken: Id.optional(),
    /** reply: what bb did with the message */
    delivery: z.enum(['sent', 'queued']).optional(),
    /** how many threads the action touched (stop family, markRead, archive) */
    affected: Count.optional(),
    /** open: bb windows told to navigate; 0 = launch bb, the plugin retries */
    delivered: Count.optional(),
  }),
  z.strictObject({ ok: z.literal(false), code: IntentErrorCode, message: z.string().max(2_000).optional() }),
])
export type IntentResult = z.infer<typeof IntentResult>

// ---------------------------------------------------------------------------------------------------------------
// Process handshake and health

/** stdin line 1 for the helper (SPEC §10.6). The helper refuses non-loopback URLs. */
export const Handshake = z.strictObject({
  /** http://127.0.0.1:<port>/api/v1/plugins/domovoy/http */
  baseUrl: z.url(),
  token: z.string().min(1).max(4_000),
  pluginId: z.string().min(1).max(100),
  contract: z.literal(CONTRACT),
  lang: Lang,
  logLevel: z.enum(['debug', 'info', 'warn', 'error']),
})
export type Handshake = z.infer<typeof Handshake>

export const Health = z.strictObject({
  ok: z.boolean(),
  rev: Count,
  helper: z.strictObject({
    pid: z.number().int().nullable(),
    uptimeMs: Count.nullable(),
    contract: z.string().max(40).nullable(),
  }),
})
export type Health = z.infer<typeof Health>

// ---------------------------------------------------------------------------------------------------------------
// The hand uses an authenticated, non-replayed POST. Only its opaque receipt can appear on the stream.
const key = z.string().min(1).max(256)
const destination = { projectId: key, threadId: key.optional() }
export const MAX_HAND_BYTES = 24 * 1024 * 1024
export const HandRequest = z.discriminatedUnion('op', [
  z.strictObject({ op: z.literal('projects') }),
  z.strictObject({ op: z.literal('catalog'), ...destination }),
  z.strictObject({
    op: z.literal('start'),
    id: z.uuid(),
    ...destination,
    providerId: key,
    model: key,
    effort: z.string().max(64),
    serviceTier: key.optional(),
    instruction: z.string().trim().min(1).max(8000),
    context: z.string().max(32000),
    images: z.array(z.string().min(64).max(MAX_HAND_BYTES)).max(6),
  }),
  z.strictObject({ op: z.literal('result'), id: z.uuid() }),
])

export type HandRequest = z.infer<typeof HandRequest>
export const MAX_HAND_PNG_BYTES = 17 * 1024 * 1024
export const HandReply = z.strictObject({
  ok: z.boolean(),
  code: z.string().optional(),
  state: z.enum(['queued', 'working', 'waiting', 'ready', 'failed', 'cancelled', 'open']).optional(),
  threadId: key.optional(),
  text: z.string().max(64000).optional(),
  projects: z.array(z.strictObject({ id: key, name: z.string() })).optional(),
  threads: z.array(z.strictObject({ id: key, title: z.string(), providerId: key, busy: z.boolean() })).optional(),
  models: z.array(z.strictObject({
    id: key, name: z.string(), provider: z.string(), providerId: key, efforts: z.array(z.string()),
    defaultEffort: z.string(), isDefault: z.boolean(),
    serviceTiers: z.array(z.strictObject({ id: key, label: z.string(), description: z.string().optional() })).optional(),
  })).optional(),
  preferredModel: z.string().optional(),
  preferredProvider: z.string().optional(),
  preferredEffort: z.string().optional(),
})
export type HandReply = z.infer<typeof HandReply>

// Private, on-demand pages only. Never include conversation history in the snapshot or socket stream.
// BB returns an opaque paging token here, often longer than a thread id. Preserve it byte for byte.
const ConversationCursor = z.strictObject({ anchorId: z.string().min(1).max(4096), anchorSeq: Count })
export const ConversationRequest = z.strictObject({ threadId: Id, cursor: ConversationCursor.optional() })
export type ConversationRequest = z.infer<typeof ConversationRequest>
export const CONVERSATION_TEXT_LIMIT = 16_000
export const ConversationPage = z.strictObject({
  ok: z.boolean(),
  threadId: Id,
  messages: z.array(z.strictObject({
    id: Id, role: z.enum(['user', 'assistant']), createdAt: Instant,
    text: z.string().max(CONVERSATION_TEXT_LIMIT), truncated: z.boolean(), files: Count,
  })),
  older: ConversationCursor.optional(),
})
export type ConversationPage = z.infer<typeof ConversationPage>

// Schema registry (for v1.schema.json and fixture validation)

/** Every top-level schema by name; fixtures name one of these keys (see fixtures.ts). */
export const SCHEMAS = {
  ConversationRequest,
  ConversationPage,
  HandRequest,
  HandReply,
  Snapshot,
  Patch,
  Transient,
  ServerMessage,
  ClientMessage,
  Intent,
  IntentResult,
  Handshake,
  Health,
  Request,
  Family,
  NowLine,
} as const
export type SchemaName = keyof typeof SCHEMAS

/** True when a client-reported contract string has the same major as ours ("domovoy.v1", "domovoy.v1.2"). */
export function sameMajor(contract: string): boolean {
  const match = /^domovoy\.v(\d+)(?:\.\d+)*$/.exec(contract)
  return match !== null && Number(match[1]) === CONTRACT_MAJOR
}
