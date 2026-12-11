// Runtime state in plugin kv (SPEC §4.12, §4.14, §9.1): `quietUntil`, `presenting`, `pinned`. Set by intents and by
// `bb domovoy quiet|present`; never a bb setting. Тишина ends by itself: a timer clears `quietUntil` when it passes,
// so the model sees the end (and can emit the digest). Owned by WP-2 (plugin-server).
import type { SessionInputs } from '../contract/seams.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'

export const KV_KEYS = { quietUntil: 'quietUntil', presenting: 'presenting', pinned: 'pinned' } as const

export interface Kv {
  get<T>(key: string): Promise<T | undefined>
  set(key: string, value: unknown): Promise<void>
}

export type QuietChoice = '1h' | 'morning' | 'off'

/** 09:00 local on the next morning (today, if it is still before 09:00). */
export function nextMorning(now: number): number {
  const d = new Date(now)
  const morning = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 9, 0, 0, 0)
  if (morning.getTime() <= now) morning.setDate(morning.getDate() + 1)
  return morning.getTime()
}

/** Local HH:MM (flash and CLI copy «Тишина до 09:00», «Повтор в 19:10»). */
export function hhmm(ms: number): string {
  const d = new Date(ms)
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
}

/** The epoch ms a quiet choice ends at, or null for `off`. */
export function quietEnd(choice: QuietChoice, now: number): number | null {
  if (choice === 'off') return null
  return choice === '1h' ? now + 3_600_000 : nextMorning(now)
}

// setTimeout keeps at most ~24.8 days; longer quiet re-arms.
const MAX_TIMER_MS = 2_000_000_000

export class SessionStore {
  private state: SessionInputs = { quietUntil: null, presenting: false, pinned: false }
  private readonly kv: Kv
  private readonly timers: Timers
  private readonly listeners = new Set<(session: SessionInputs) => void>()
  private quietTimer: unknown = null
  private disposed = false

  constructor(kv: Kv, timers: Timers = realTimers) {
    this.kv = kv
    this.timers = timers
  }

  /** Reads the three keys (missing or broken values fall back to off). Expired quiet is cleared. */
  async load(): Promise<SessionInputs> {
    const read = async <T>(key: string): Promise<T | undefined> => {
      try {
        return await this.kv.get<T>(key)
      } catch {
        return undefined
      }
    }
    const quiet = await read<unknown>(KV_KEYS.quietUntil)
    const quietMs = typeof quiet === 'string' ? Date.parse(quiet) : Number.NaN
    this.state = {
      quietUntil: Number.isFinite(quietMs) && quietMs > this.timers.now() ? new Date(quietMs).toISOString() : null,
      presenting: (await read<unknown>(KV_KEYS.presenting)) === true,
      pinned: (await read<unknown>(KV_KEYS.pinned)) === true,
    }
    if (typeof quiet === 'string' && this.state.quietUntil === null) await this.kv.set(KV_KEYS.quietUntil, null).catch(() => undefined)
    this.armQuietTimer()
    return this.get()
  }

  get(): SessionInputs {
    return { ...this.state }
  }

  onChange(listener: (session: SessionInputs) => void): () => void {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  async setQuiet(choice: QuietChoice): Promise<{ session: SessionInputs; until: number | null }> {
    const until = quietEnd(choice, this.timers.now())
    const session = await this.update({ quietUntil: until === null ? null : new Date(until).toISOString() })
    return { session, until }
  }

  async update(patch: Partial<SessionInputs>): Promise<SessionInputs> {
    const next = { ...this.state, ...patch }
    const writes: Array<Promise<void>> = []
    if (patch.quietUntil !== undefined && patch.quietUntil !== this.state.quietUntil) writes.push(this.kv.set(KV_KEYS.quietUntil, next.quietUntil))
    if (patch.presenting !== undefined && patch.presenting !== this.state.presenting) writes.push(this.kv.set(KV_KEYS.presenting, next.presenting))
    if (patch.pinned !== undefined && patch.pinned !== this.state.pinned) writes.push(this.kv.set(KV_KEYS.pinned, next.pinned))
    const changed =
      next.quietUntil !== this.state.quietUntil || next.presenting !== this.state.presenting || next.pinned !== this.state.pinned
    this.state = next
    await Promise.all(writes)
    if (patch.quietUntil !== undefined) this.armQuietTimer()
    if (changed) this.emit()
    return this.get()
  }

  dispose(): void {
    this.disposed = true
    this.clearQuietTimer()
    this.listeners.clear()
  }

  private emit(): void {
    const snapshot = this.get()
    for (const listener of [...this.listeners]) listener(snapshot)
  }

  private clearQuietTimer(): void {
    if (this.quietTimer !== null) this.timers.clearTimeout(this.quietTimer)
    this.quietTimer = null
  }

  private armQuietTimer(): void {
    this.clearQuietTimer()
    if (this.disposed || this.state.quietUntil === null) return
    const until = Date.parse(this.state.quietUntil)
    const wait = until - this.timers.now()
    if (wait <= 0) {
      void this.update({ quietUntil: null }).catch(() => undefined)
      return
    }
    this.quietTimer = this.timers.setTimeout(() => {
      this.quietTimer = null
      if (this.disposed) return
      if (Date.parse(this.state.quietUntil ?? '') <= this.timers.now()) void this.update({ quietUntil: null }).catch(() => undefined)
      else this.armQuietTimer()
    }, Math.min(wait, MAX_TIMER_MS))
  }
}
