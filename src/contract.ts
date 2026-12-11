// Wire contract between the plugin server (TypeScript) and the native notch helper (Swift).
// The Swift mirror lives in native/Sources/Models.swift — keep both in sync (bump PROTOCOL_VERSION on breaking changes).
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
  volume: number
  showCompanion: boolean
  hoverToOpen: boolean
  openDoneOnHover: boolean
  hotkey: string
  maxRows: number
  quietHours: { enabled: boolean; from: string; to: string }
  /** Display selection: 'notch' = built-in notched display; 'main' = main display; 'all'. */
  display: 'notch' | 'main' | 'all'
}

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
  | { type: 'set-settings'; patch: Partial<ClientSettings> }
  | { type: 'pong'; at: number }

export type CommandResult = { ok: true; message?: string } | { ok: false; error: string }
