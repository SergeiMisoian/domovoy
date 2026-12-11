// Usage meters (SPEC §6.9): subscription windows from the `provider-usage-local` plugin, only what it really
// supplies. Owned by WP-2 (plugin-server). The meters go to the model (`DomovoyModel.setUsage`), which puts them into
// `snapshot.usage` (when the `meters` setting is on) and derives the fuel line under the right ear (src/model/ears.ts).
//   - source: bb.sdk.plugins.callRpc({pluginId:"provider-usage-local", method:"getUsage",
//       input:{force:false, machineIds:null, providerIds:[], maxAgeMs:600000}}) — NEVER force:true;
//   - polling: every 5 min while the panel is open or any window is ≥ 80 %, otherwise every 15 min, and soon after a
//     `turn.failed` that carries rate limits (at most once a minute);
//   - missing plugin, missing method, an error or an unexpected shape → meters hidden (null); nothing else changes;
//   - percentages are CONSUMED (Codex shows 100 − used in its own UI; the notch always shows % used).
import { z } from 'zod'
import type { Logger, Sdk } from '../contract/seams.ts'
import type { Meter } from '../contract/v1.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'

export const USAGE_PLUGIN_ID = 'provider-usage-local'
export const USAGE_METHOD = 'getUsage'
export const USAGE_INPUT = { force: false, machineIds: null, providerIds: [], maxAgeMs: 600_000 } as const
export const POLL_FAST_MS = 5 * 60_000
export const POLL_SLOW_MS = 15 * 60_000
/** A `turn.failed` with rate limits polls again, but not more often than this. */
export const RATE_LIMIT_MIN_GAP_MS = 60_000
const RPC_TIMEOUT_MS = 10_000
const MAX_METERS = 20

// Lenient on purpose: every entry is parsed on its own so one odd provider never hides the others.
const Output = z.looseObject({ machines: z.array(z.unknown()) })
const Machine = z.looseObject({ providers: z.array(z.unknown()) })
const Window = z.looseObject({ label: z.string().min(1), usedPercent: z.number(), resetsAt: z.string().nullable().optional() })
const ProviderEntry = z.looseObject({
  providerId: z.string().min(1),
  displayName: z.string().min(1),
  usage: z
    .looseObject({ status: z.string(), windows: z.array(z.unknown()).optional(), observedAt: z.number().nullable().optional() })
    .nullable(),
})

/** `Weekly limit` / `Weekly · gpt-5.5` → week; `5-hour` / `5h` → 5h; anything else is shown as supplied. */
export function windowKeyOf(label: string): Meter['windowKey'] {
  const l = label.trim().toLowerCase()
  if (/^weekly(\s+limit)?(\s*·.*)?$/.test(l)) return 'week'
  if (/^(5-hour|5h|5 hours?|5-hour limit)$/.test(l)) return '5h'
  return null
}

function isoOrNull(value: string | null | undefined): string | null {
  if (typeof value !== 'string') return null
  const ms = Date.parse(value)
  return Number.isFinite(ms) ? new Date(ms).toISOString() : null
}

/** getUsage output → meters, highest use first; the same provider window from several machines counts once. */
export function toMeters(output: unknown): Meter[] {
  const parsed = Output.safeParse(output)
  if (!parsed.success) return []
  const best = new Map<string, Meter>()
  for (const rawMachine of parsed.data.machines) {
    const machine = Machine.safeParse(rawMachine)
    if (!machine.success) continue
    for (const rawProvider of machine.data.providers) {
      const provider = ProviderEntry.safeParse(rawProvider)
      if (!provider.success || provider.data.usage?.status !== 'ok') continue
      const usage = provider.data.usage
      for (const rawWindow of usage.windows ?? []) {
        const window = Window.safeParse(rawWindow)
        if (!window.success || !Number.isFinite(window.data.usedPercent)) continue
        const meter: Meter = {
          provider: provider.data.providerId.slice(0, 100),
          providerName: provider.data.displayName.slice(0, 100),
          window: window.data.label.slice(0, 100),
          windowKey: windowKeyOf(window.data.label),
          usedPercent: Math.round(Math.max(0, Math.min(100, window.data.usedPercent)) * 10) / 10,
          resetsAt: isoOrNull(window.data.resetsAt),
          observedAt: typeof usage.observedAt === 'number' && usage.observedAt >= 0 ? Math.floor(usage.observedAt) : null,
        }
        const key = `${meter.provider}\u0000${meter.window}`
        const seen = best.get(key)
        if (seen === undefined || (meter.observedAt ?? 0) > (seen.observedAt ?? 0) || (meter.observedAt === seen.observedAt && meter.usedPercent > seen.usedPercent)) {
          best.set(key, meter)
        }
      }
    }
  }
  return [...best.values()].sort((a, b) => b.usedPercent - a.usedPercent || a.provider.localeCompare(b.provider)).slice(0, MAX_METERS)
}

/** Next poll delay: 5 min while the panel is open or any window ≥ 80 %, else 15 min. */
export function pollDelay(panelOpen: boolean, meters: readonly Meter[] | null): number {
  return panelOpen || (meters ?? []).some((m) => m.usedPercent >= 80) ? POLL_FAST_MS : POLL_SLOW_MS
}

export type UsageAvailability = 'off' | 'unknown' | 'ok' | 'missing' | 'error'

export interface UsageStatus {
  availability: UsageAvailability
  meters: number
  lastPollAt: number | null
  lastError: string | null
  polls: number
}

export interface UsageDeps {
  sdk: Pick<Sdk, 'plugins'>
  log: Logger
  enabled: boolean
  timers?: Timers
}

/** Polls provider-usage-local and publishes `Meter[] | null` (null = hidden). */
export class UsageMeters {
  private readonly deps: UsageDeps
  private readonly timers: Timers
  private readonly listeners = new Set<(meters: Meter[] | null) => void>()
  private meters: Meter[] | null = null
  private enabled: boolean
  private panelOpen = false
  private status_: UsageStatus = { availability: 'unknown', meters: 0, lastPollAt: null, lastError: null, polls: 0 }
  private wake: (() => void) | null = null
  private pendingPoll = false
  private inFlight: Promise<void> | null = null

  constructor(deps: UsageDeps) {
    this.deps = deps
    this.timers = deps.timers ?? realTimers
    this.enabled = deps.enabled
    if (!this.enabled) this.status_.availability = 'off'
  }

  current(): Meter[] | null {
    return this.meters
  }

  status(): UsageStatus {
    return { ...this.status_ }
  }

  onChange(listener: (meters: Meter[] | null) => void): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  /** The `meters` setting. Off hides the meters at once and stops polling. */
  setEnabled(enabled: boolean): void {
    if (enabled === this.enabled) return
    this.enabled = enabled
    if (!enabled) {
      this.status_.availability = 'off'
      this.publish(null)
    } else {
      this.status_.availability = 'unknown'
      this.poke()
    }
  }

  /** Panel or card open → poll every 5 min (and now, if the last poll is older than that). */
  setPanelOpen(open: boolean): void {
    if (open === this.panelOpen) return
    this.panelOpen = open
    if (open && this.enabled && (this.status_.lastPollAt === null || this.timers.now() - this.status_.lastPollAt >= POLL_FAST_MS)) this.poke()
  }

  /** A turn failed with rate limits: poll soon (at most once a minute). */
  onRateLimit(): void {
    if (!this.enabled) return
    const last = this.status_.lastPollAt
    if (last === null || this.timers.now() - last >= RATE_LIMIT_MIN_GAP_MS) this.poke()
  }

  /** One poll; never throws, never force:true. */
  pollOnce(signal?: AbortSignal): Promise<void> {
    if (this.inFlight !== null) return this.inFlight
    this.inFlight = this.poll(signal).finally(() => {
      this.inFlight = null
    })
    return this.inFlight
  }

  /** Background-service body: polls until `signal` aborts. */
  async run(signal: AbortSignal): Promise<void> {
    while (!signal.aborted) {
      if (this.enabled) await this.pollOnce(signal)
      if (signal.aborted) break
      await this.sleep(this.enabled ? pollDelay(this.panelOpen, this.meters) : POLL_SLOW_MS, signal)
    }
  }

  private async poll(signal?: AbortSignal): Promise<void> {
    this.status_.polls += 1
    this.status_.lastPollAt = this.timers.now()
    const controller = new AbortController()
    const onAbort = () => controller.abort()
    signal?.addEventListener('abort', onAbort, { once: true })
    const timer = this.timers.setTimeout(() => controller.abort(), RPC_TIMEOUT_MS)
    try {
      const output = await this.deps.sdk.plugins.callRpc({
        pluginId: USAGE_PLUGIN_ID,
        method: USAGE_METHOD,
        input: { ...USAGE_INPUT, providerIds: [] },
        outputSchema: z.unknown(),
        signal: controller.signal,
      })
      if (!this.enabled) return
      const meters = toMeters(output)
      this.status_.availability = 'ok'
      this.status_.lastError = null
      this.publish(meters)
    } catch (error) {
      if (!this.enabled || signal?.aborted) return
      const message = error instanceof Error ? error.message : String(error)
      const missing = /not (found|installed|enabled|registered)|unknown (plugin|method)|no such|disabled/i.test(message)
      if (this.status_.availability !== (missing ? 'missing' : 'error')) {
        this.deps.log.debug(`usage: ${USAGE_PLUGIN_ID} unavailable (${message.slice(0, 200)}); meters hidden`)
      }
      this.status_.availability = missing ? 'missing' : 'error'
      this.status_.lastError = message.slice(0, 500)
      this.publish(null)
    } finally {
      this.timers.clearTimeout(timer)
      signal?.removeEventListener('abort', onAbort)
    }
  }

  private publish(meters: Meter[] | null): void {
    this.status_.meters = meters?.length ?? 0
    if (JSON.stringify(meters) === JSON.stringify(this.meters)) return
    this.meters = meters
    for (const listener of [...this.listeners]) listener(meters)
  }

  private poke(): void {
    this.pendingPoll = true
    this.wake?.()
  }

  private sleep(ms: number, signal: AbortSignal): Promise<void> {
    if (this.pendingPoll) {
      this.pendingPoll = false
      return Promise.resolve()
    }
    return new Promise((resolve) => {
      const done = () => {
        this.timers.clearTimeout(timer)
        signal.removeEventListener('abort', done)
        this.wake = null
        this.pendingPoll = false
        resolve()
      }
      const timer = this.timers.setTimeout(done, ms)
      signal.addEventListener('abort', done, { once: true })
      this.wake = done
    })
  }
}
