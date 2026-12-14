// Shared TypeScript seams (SPEC §11.2 "WP-1 interfaces"), frozen by WP-0 before parallel work.
//
// WP-1 (plugin-model) IMPLEMENTS `DomovoyModel` (src/model/**); WP-2 (plugin-server) CONSUMES it in server.ts,
// src/bridge/** and src/actions/** and never reaches into model internals. The implementation is `Model` in
// src/model/model.ts (`createModel`, re-exported by src/model/v1.ts). WP-1 added the optional `setUsage` (meters).
// Changing this file goes through the lead, like the contract.
import type { BbPluginApi } from '@get-bb/plugin-sdk'
import type { Lang, Meter, Patch, Presence, Request, Snapshot, Transient, Viewport } from './v1.ts'
import type { Timers } from '../shared/schedule.ts'

export type Sdk = BbPluginApi['sdk']
export type PluginEvents = BbPluginApi['events']

export interface Logger {
  debug(message: string): void
  info(message: string): void
  warn(message: string): void
  error(message: string): void
}

/** Settings that change the derivation (SPEC §9.1, §10.11), resolved by the server from bb settings. */
export interface ModelConfig {
  lang: Lang
  signals: 'all' | 'questions' | 'off'
  children: 'blockers' | 'blockersFailures' | 'none'
  doneDecayMin: number
  stallMinutes: number
  meters: boolean
  /** Everything the snapshot's `state.settings` carries (contract HelperSettings). */
  helper: Snapshot['state']['settings']
}

/** Runtime state from plugin kv (SPEC §9.1): echoed in `snapshot.state`, gates transients. */
export interface SessionInputs {
  quietUntil: string | null
  presenting: boolean
  pinned: boolean
}

export interface ModelDeps {
  sdk: Sdk
  log: Logger
  config: ModelConfig
  session: SessionInputs
  /** Injectable clock for tests. */
  timers?: Timers
}

/** Counters for `bb domovoy status --json` (SPEC §10.5, P0-24). */
export interface ModelCounters {
  ready: boolean
  rev: number
  families: number
  requests: number
  threads: number
  sweeps: number
  lastSweepAt: number | null
  lastSweepError: string | null
  eventsPerSec: number
  detailReadsPerSec: number
  detailReadsQueued: number
  detailReadsDropped: number
  patchesPerSec: number
  realtimeLive: boolean
  threadChanges?: { total: number; statusChange: number; eventTypes: number }
}

/**
 * The plugin-side model (SPEC §10.1 model/ + detail/). Pure state + rules; it owns sweeps, the bb realtime
 * subscription, lifecycle listeners, transient decisions (gating, batching) and the viewport-driven detail budget.
 */
export interface DomovoyModel {
  /** Shared with the explicit hand gesture so its thread detail reads observe the same hard cap. */
  readonly budget?: import('../detail/budget.ts').ReadBudget
  /** Resolves after the first sweep (callers race it with a timeout). */
  readonly ready: Promise<void>
  /** Last emitted revision; `snapshot().rev === rev`. */
  readonly rev: number
  /** Full current snapshot (≤ 200 KB). */
  snapshot(): Snapshot
  /** Coalesced patches, ≤ 4 Hz, rev = previous + 1. Returns the unsubscribe function. */
  onPatch(listener: (patch: Patch) => void): () => void
  /** Server-owned transients, already gated and batched (SPEC §4.17). */
  onTransient(listener: (transient: Transient) => void): () => void
  /** What the helper shows; drives detail reads (SPEC §10.5). */
  setViewport(viewport: Viewport): void
  /** Away / bbFrontmost / fullscreen; away→back may emit a digest transient. */
  setPresence(presence: Presence): void
  /** Settings changed: re-derive, emit a `state` op and re-emit affected families. */
  configure(config: ModelConfig): void
  /** Quiet / presenting / pinned changed; quiet end may emit a digest. */
  setSession(session: SessionInputs): void
  /**
   * Meters from src/usage (provider-usage-local, SPEC §6.9); null = plugin missing or failing. Drives `snapshot.usage`
   * (when `config.meters`) and the ears' fuel line. Added by WP-1 (additive, optional so stubs need not implement it).
   */
  setUsage?(usage: Meter[] | null): void
  /** A pending request by id (intents re-check it with interactions.get before resolving). */
  request(requestId: string): Request | undefined
  /** Hint after an action touched a thread (re-read its row soon). */
  touched(threadId: string): void
  /** Registers bb.events lifecycle listeners; call once from the plugin factory. */
  connectEvents(events: PluginEvents): void
  /** Background-service body: realtime subscription + sweeps; resolves after `signal` aborts. */
  run(signal: AbortSignal): Promise<void>
  counters(): ModelCounters
  dispose(): void
}

export type CreateModel = (deps: ModelDeps) => DomovoyModel
