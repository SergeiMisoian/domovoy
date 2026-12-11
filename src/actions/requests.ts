// Recently seen requests (id → thread), fed from every snapshot / patch the bridge sends. Answer races (P0-32): the
// helper may submit for a request the model has already dropped because bb resolved it meanwhile; the intent then
// still knows which thread to ask, `interactions.get` says "not pending", and the helper hears `already_resolved`
// («Запрос уже решён в bb») instead of `not_found`. Owned by WP-2 (plugin-server).
import type { Patch, Request, Snapshot } from '../contract/v1.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'

const TTL_MS = 30 * 60_000
const MAX = 1_000

export interface Remembered {
  id: string
  threadId: string
  kind: Request['kind']
}

export class RequestMemory {
  private readonly seen = new Map<string, Remembered & { at: number }>()
  private readonly timers: Timers

  constructor(timers: Timers = realTimers) {
    this.timers = timers
  }

  observe(message: Snapshot | Patch): void {
    if (message.type === 'snapshot') this.remember(message.requests)
    else for (const op of message.ops) if (op.op === 'requests') this.remember(op.requests)
  }

  remember(requests: readonly Request[]): void {
    const at = this.timers.now()
    for (const r of requests) {
      this.seen.delete(r.id)
      this.seen.set(r.id, { id: r.id, threadId: r.threadId, kind: r.kind, at })
    }
    this.prune(at)
  }

  get(requestId: string): Remembered | undefined {
    const found = this.seen.get(requestId)
    if (found === undefined || found.at + TTL_MS <= this.timers.now()) return undefined
    return { id: found.id, threadId: found.threadId, kind: found.kind }
  }

  private prune(now: number): void {
    for (const [id, entry] of this.seen) {
      if (this.seen.size <= MAX && entry.at + TTL_MS > now) break
      this.seen.delete(id)
    }
  }
}
