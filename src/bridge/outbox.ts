// Per-connection outbox (SPEC §10.4 "Patches", §10.6 "Revisions", §4.17): what one helper socket receives after
// hello. Owned by WP-2 (plugin-server).
//
//   - Patches reach the wire at most every 250 ms (≤ 4 Hz) whatever the model emits. Patches that arrive closer
//     together are MERGED by concatenating their ops (every op is a last-wins replace or upsert, so applying the
//     concatenation equals applying them one by one).
//   - Merging needs a per-connection revision: `rev` on the wire = this connection's previous rev + 1. A snapshot
//     resets it to the snapshot's rev (the model rev), so with one patch per window the wire rev equals the model rev.
//   - Model patches at or below the rev of the last snapshot sent here are already in that snapshot and dropped.
//   - Transients wait behind patches that are still held, so an alert never arrives before its request.
//   - A transient id is sent once per connection (the helper also keeps the last 64).
//   - More than 200 held ops (the contract cap) → a fresh snapshot instead of a patch.
import type { Patch, PatchOp, ServerMessage, Snapshot, Transient } from '../contract/v1.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'

export const PATCH_INTERVAL_MS = 250
export const MAX_PATCH_OPS = 200
const TRANSIENT_MEMORY = 64

export interface OutboxOptions {
  /** Writes one message; false = the socket is gone. */
  send(message: ServerMessage): boolean
  /** A fresh (decorated) snapshot of the current source. */
  snapshot(): Snapshot
  timers?: Timers
  intervalMs?: number
}

export interface OutboxStats {
  patchesSent: number
  patchesMerged: number
  snapshotsSent: number
  transientsSent: number
  transientRepeatsDropped: number
  stalePatchesDropped: number
}

export class Outbox {
  private readonly options: OutboxOptions
  private readonly timers: Timers
  private readonly intervalMs: number
  private wireRev = 0
  private modelRev = 0
  private started = false
  private closed = false
  private heldOps: PatchOp[] = []
  private heldPatches = 0
  private heldTransients: Transient[] = []
  private lastPatchAt = Number.NEGATIVE_INFINITY
  private timer: unknown = null
  private readonly sentTransients: string[] = []
  readonly stats: OutboxStats = {
    patchesSent: 0,
    patchesMerged: 0,
    snapshotsSent: 0,
    transientsSent: 0,
    transientRepeatsDropped: 0,
    stalePatchesDropped: 0,
  }

  constructor(options: OutboxOptions) {
    this.options = options
    this.timers = options.timers ?? realTimers
    this.intervalMs = options.intervalMs ?? PATCH_INTERVAL_MS
  }

  /** The wire revision this connection is at. */
  get rev(): number {
    return this.wireRev
  }

  /** Sends a fresh snapshot now (hello, resync, source switch); held ops are in it and dropped. */
  sendSnapshot(): boolean {
    if (this.closed) return false
    this.cancelTimer()
    const snapshot = this.options.snapshot()
    this.heldOps = []
    this.heldPatches = 0
    this.wireRev = snapshot.rev
    this.modelRev = snapshot.rev
    this.started = true
    if (!this.options.send(snapshot)) return this.close()
    this.stats.snapshotsSent += 1
    // Transients held behind the dropped ops go right after the snapshot.
    this.releaseTransients()
    return true
  }

  /** A model patch (rev in the model's numbering). */
  pushPatch(patch: Patch): void {
    if (this.closed || !this.started) return
    if (patch.rev <= this.modelRev) {
      this.stats.stalePatchesDropped += 1
      return
    }
    this.modelRev = patch.rev
    this.pushOps(patch.ops)
  }

  /** Ops that do not come from a model patch (e.g. the usage overlay). */
  pushOps(ops: readonly PatchOp[]): void {
    if (this.closed || !this.started || ops.length === 0) return
    this.heldOps.push(...ops)
    this.heldPatches += 1
    this.schedule()
  }

  pushTransient(transient: Transient): void {
    if (this.closed || !this.started) return
    if (this.sentTransients.includes(transient.id) || this.heldTransients.some((t) => t.id === transient.id)) {
      this.stats.transientRepeatsDropped += 1
      return
    }
    if (this.heldOps.length > 0) {
      this.heldTransients.push(transient)
      return
    }
    this.sendTransient(transient)
  }

  /** Sends whatever is held now (used before closing politely). */
  flush(): void {
    this.cancelTimer()
    if (this.closed) return
    if (this.heldOps.length > 0) {
      if (this.heldOps.length > MAX_PATCH_OPS) {
        this.sendSnapshot()
        return
      }
      const patch: Patch = { type: 'patch', rev: this.wireRev + 1, ops: this.heldOps }
      if (this.heldPatches > 1) this.stats.patchesMerged += this.heldPatches - 1
      this.heldOps = []
      this.heldPatches = 0
      this.lastPatchAt = this.timers.now()
      if (!this.options.send(patch)) {
        this.close()
        return
      }
      this.wireRev = patch.rev
      this.stats.patchesSent += 1
    }
    this.releaseTransients()
  }

  close(): false {
    this.closed = true
    this.cancelTimer()
    this.heldOps = []
    this.heldTransients = []
    return false
  }

  private schedule(): void {
    if (this.timer !== null) return
    const wait = this.lastPatchAt + this.intervalMs - this.timers.now()
    if (wait <= 0) {
      this.flush()
      return
    }
    this.timer = this.timers.setTimeout(() => {
      this.timer = null
      this.flush()
    }, wait)
  }

  private cancelTimer(): void {
    if (this.timer !== null) this.timers.clearTimeout(this.timer)
    this.timer = null
  }

  private releaseTransients(): void {
    const held = this.heldTransients
    this.heldTransients = []
    for (const transient of held) if (!this.closed) this.sendTransient(transient)
  }

  private sendTransient(transient: Transient): void {
    if (!this.options.send(transient)) {
      this.close()
      return
    }
    this.sentTransients.push(transient.id)
    if (this.sentTransients.length > TRANSIENT_MEMORY) this.sentTransients.shift()
    this.stats.transientsSent += 1
  }
}
