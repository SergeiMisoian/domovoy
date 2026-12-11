// v0 types of the foundation model (was src/contract.ts, the notchwip wire contract). No longer on the wire: the
// contract is now src/contract/v1.ts (domovoy.v1). These types stay internal to the foundation model
// (store.ts, derive.ts, alerts.ts) and the v0 command executor until WP-1 / WP-2 replace them. Owned by WP-1.
//
// Transport (all on 127.0.0.1, header `x-bb-plugin-token: <token>`):
//   GET  <base>/snapshot                → Snapshot
//   WS   <base>/events                  → ServerMessage stream (first message is always {type:'snapshot'})
//   POST <base>/command                 → CommandResult   (body: Command)
// <base> = http://127.0.0.1:<port>/api/v1/plugins/<pluginId>/http
// The helper receives {baseUrl, token, pluginId, protocol} as the first JSON line on stdin and exits on stdin EOF.

export const PROTOCOL_VERSION = 1

/** Where a thread sits in the attention order (highest first). */
export type RowState =
  | 'needs' // pending approval / question / plan review
  | 'error' // last turn failed and not yet seen
  | 'done' // finished with unread output
  | 'running' // a turn or background work is in progress
  | 'queued' // waiting for a slot / scheduled / provisioning
  | 'idle' // nothing to do, read

/** What the agent is doing right now (from the newest started-but-not-completed item). */
export type ActivityKind =
  | 'thinking'
  | 'writing'
  | 'editing'
  | 'command'
  | 'reading'
  | 'searching'
  | 'web'
  | 'tool'
  | 'delegating'
  | 'planning'
  | 'waiting'
  | 'other'

export interface NowDoing {
  kind: ActivityKind
  /** Raw subject, e.g. a path, a command line, an MCP "server · tool", a URL host. Localised verb comes from `kind`. */
  subject: string
  /** epoch ms when this item started */
  since: number
}

/**
 * Descendant roll-up. The four buckets are disjoint and add up to `total`:
 * `running` = running or queued, `needs` = waiting for the user, `error` = last run failed (read or not),
 * `done` = finished (idle or done-unread) — so `done / total` is a progress ratio.
 */
export interface ChildRollup {
  total: number
  running: number
  needs: number
  error: number
  done: number
}

export interface NotchThread {
  id: string
  /** Title without the category prefix, e.g. "Reschedule overdue Asana tasks". */
  title: string
  /** Category parsed from "ops: Title" titles (ops, fix, feat, research, study, docs, review, agents, …) or null. */
  tag: string | null
  projectId: string
  projectName: string | null
  /** bb provider id, e.g. "codex", "claude-code", "pi", "acp-opencode". */
  providerId: string
  /** Display label, e.g. "Codex", "Claude". */
  providerLabel: string
  model: string | null
  parentId: string | null
  rootId: string
  depth: number
  state: RowState
  /** bb runtime display status ("idle" | "active" | "starting" | ...). */
  displayStatus: string
  unread: boolean
  pinned: boolean
  /** Number of pending interactions (0 when none). */
  pendingCount: number
  nowDoing: NowDoing | null
  /** When the current run started (epoch ms) — for elapsed timers; null when not running. */
  runningSince: number | null
  /** Background work that keeps the thread busy while idle. */
  background: { agents: number; commands: number; workflows: number; planMode: number }
  queuedWork: 'none' | 'waiting' | 'failed'
  /** Descendant roll-up (all depths). */
  children: ChildRollup
  /** 0..100, null when unknown. */
  contextPercent: number | null
  /** Short preview of the latest assistant output (≤ 280 chars, single paragraph) for done/error rows. */
  preview: string | null
  /** Error text for failed turns. */
  error: string | null
  isWorktree: boolean
  branch: string | null
  createdAt: number
  updatedAt: number
  latestAttentionAt: number
}

export type InteractionKind = 'command' | 'file_change' | 'permission' | 'plan' | 'tool' | 'question' | 'other'
export type Decision = 'allow_once' | 'allow_for_session' | 'deny'

export interface FileDiff {
  path: string
  kind: 'add' | 'update' | 'delete' | 'move'
  movePath: string | null
  /** Unified diff (may be truncated to ~20 KB); null when unavailable. */
  diff: string | null
  additions: number
  deletions: number
}

export interface QuestionOption {
  label: string
  value: string
  description: string | null
}

export interface Question {
  id: string
  prompt: string
  shortLabel: string | null
  multiSelect: boolean
  allowFreeText: boolean
  required: boolean
  options: QuestionOption[]
}

export interface NotchInteraction {
  id: string
  threadId: string
  createdAt: number
  expiresAt: number | null
  kind: InteractionKind
  /** One-line headline, e.g. the command, "Edit src/x.ts", "Plan review", the tool label. */
  title: string
  reason: string | null
  command: string | null
  cwd: string | null
  files: FileDiff[]
  /** Markdown plan text for plan reviews. */
  plan: string | null
  questions: Question[]
  /** Exactly the decisions bb allows for this interaction (empty for questions). */
  decisions: Decision[]
  /**
   * [additive] What a 'permission' request asks for (file-system paths and network access); null/absent for other
   * kinds. Granted as asked on allow_once / allow_for_session.
   */
  grant?: PermissionGrantSummary | null
}

/** [additive] Summary of the access a permission request asks for. */
export interface PermissionGrantSummary {
  read: string[]
  write: string[]
  /** true = network access requested; null = not part of the request. */
  network: boolean | null
}

export interface UsageWindow {
  provider: string
  /** "5h", "7d", … */
  label: string
  usedPercent: number
  resetsAt: number | null
}

/** Settings the helper needs to render (a subset of plugin settings). */
export interface ClientSettings {
  language: 'ru' | 'en'
  appearance: 'black' | 'glass'
  sounds: 'soft' | 'system' | 'off'
  /** 0..100 (percent). */
  volume: number
  showCompanion: boolean
  hoverToOpen: boolean
  openDoneOnHover: boolean
  /** Global chord, lowercase, '+'-joined modifiers (cmd, ctrl, opt, shift) then one key, e.g. "ctrl+opt+space"; "" = off. */
  hotkey: string
  maxRows: number
  /** from/to are local "HH:MM"; the window may wrap midnight (22:00 → 08:00). */
  quietHours: { enabled: boolean; from: string; to: string }
  /** Display selection: 'notch' = built-in notched display; 'main' = main display; 'all'. */
  display: 'notch' | 'main' | 'all'
}

/** Over the threads in the snapshot: needs/error count every thread; done/running/queued count family roots only. */
export interface Counts {
  needs: number
  error: number
  done: number
  running: number
  queued: number
}

export interface Snapshot {
  protocol: number
  generatedAt: number
  threads: NotchThread[]
  interactions: NotchInteraction[]
  counts: Counts
  usage: UsageWindow[]
  settings: ClientSettings
  /** False while bb's realtime feed is reconnecting (show a subtle offline hint). */
  live: boolean
}

/** One-shot moments the helper may animate / chime for. */
export interface AlertEvent {
  kind: 'needs' | 'done' | 'error'
  threadId: string
  /** interaction id for 'needs' */
  interactionId: string | null
  title: string
  /** Short body: question prompt / command / result preview / error text. */
  body: string | null
  at: number
}

export type ServerMessage =
  | { type: 'snapshot'; snapshot: Snapshot }
  | { type: 'thread'; thread: NotchThread }
  | { type: 'thread-removed'; threadId: string }
  | { type: 'interaction'; interaction: NotchInteraction }
  | { type: 'interaction-removed'; interactionId: string; threadId: string }
  | { type: 'counts'; counts: Counts }
  | { type: 'usage'; usage: UsageWindow[] }
  | { type: 'settings'; settings: ClientSettings }
  | { type: 'alert'; alert: AlertEvent }
  | { type: 'live'; live: boolean }
  | { type: 'ping'; at: number }

export type Command =
  | { type: 'open'; threadId: string }
  | { type: 'approve'; threadId: string; interactionId: string; decision: Decision }
  | {
      type: 'answer'
      threadId: string
      interactionId: string
      /** keyed by question id */
      answers: Record<string, { selected: string[]; freeText?: string }>
    }
  /** Deny/keep-planning with feedback: resolves the interaction with 'deny' then sends the text. */
  | { type: 'deny-with-message'; threadId: string; interactionId: string; message: string }
  | { type: 'reply'; threadId: string; text: string; mode: 'auto' | 'steer' | 'queue' }
  | { type: 'stop'; threadId: string }
  | { type: 'mark-read'; threadId: string }
  | { type: 'archive'; threadId: string }
  | { type: 'retry'; threadId: string }
  | { type: 'pong'; at: number }

/**
 * For `open`, `message` is "delivered=<n>": the number of bb windows told to navigate. "delivered=0" means no bb
 * window is connected — launch/activate bb and send `open` again.
 * HTTP status: 200 ok, 400 invalid body, 401 bad token, 404 unknown thread/interaction, 409 stale/refused by bb.
 */
export type CommandResult = { ok: true; message?: string } | { ok: false; error: string }
