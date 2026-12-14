// WS /v1/stream (SPEC §10.6). Owned by WP-2 (plugin-server).
//   server → helper: hello {contract, plugin, rev} → snapshot → patches (≤ 4 Hz, per-connection outbox.ts) and
//                    transients; pong; bye {contract|disabled|shutdown}
//   helper → server: hello (contract major check → bye "contract" + close; the helper exits 65 and is rebuilt),
//                    viewport, presence, resync (→ snapshot), log (≤ 20 lines/s → [domovoy:helper]), ping (→ pong)
// The token is checked before anything is sent; frames that arrive while that check runs wait for it.
import type { BbPluginApi, ExperimentalPluginWebSocket } from '@get-bb/plugin-sdk'
import type { Logger } from '../contract/seams.ts'
import {
  CONTRACT,
  ClientMessage,
  ROUTES,
  TOKEN_HEADER,
  sameMajor,
  type Bye,
  type ClientHello,
  type HotkeyReport,
  type Patch,
  type PatchOp,
  type Presence,
  type ServerMessage,
  type Snapshot,
  type Transient,
  type Viewport,
} from '../contract/v1.ts'
import { realTimers, type Timers } from '../shared/schedule.ts'
import type { HelperLine } from '../helper/logs.ts'
import { Outbox } from './outbox.ts'

const MAX_CLIENT_FRAME = 256 * 1024
export const HELPER_LOG_LINES_PER_SEC = 20
const RATE_WINDOW_MS = 10_000

export interface TokenVerifier {
  verify(presented: string | null | undefined): Promise<boolean>
}

export interface StreamOptions {
  http: BbPluginApi['http']
  tokens: TokenVerifier
  /** Snapshot of the active source, already decorated (usage overlay). */
  snapshot(): Snapshot
  /** Resolves when the active source has data (bounded by the caller). */
  waitReady(): Promise<void>
  pluginVersion: string
  onViewport(viewport: Viewport): void
  onPresence(presence: Presence): void
  helperLog(line: HelperLine): void
  log: Logger
  timers?: Timers
  patchIntervalMs?: number
}

export interface StreamStats {
  sockets: number
  messagesSent: number
  unauthorized: number
  contractMismatches: number
  helperLogDropped: number
  lastPingAt: number | null
  /** The helper's last hello (geometry, hotkey report, build hash) for status / doctor. */
  hello: ClientHello | null
  hotkey: HotkeyReport | null
  presence: Presence | null
  viewport: Viewport['surface'] | null
  patchesSent: number
  patchesMerged: number
  snapshotsSent: number
  transientsSent: number
  /** Patches written to sockets per second over the last 10 s (P0-24). */
  wirePatchesPerSec: number
  connectedAt: number | null
}

interface Client {
  socket: ExperimentalPluginWebSocket
  authed: Promise<boolean>
  outbox: Outbox | null
}

export class StreamHub {
  private readonly options: StreamOptions
  private readonly timers: Timers
  private readonly clients = new Map<ExperimentalPluginWebSocket, Client>()
  private logWindow = { start: 0, count: 0 }
  private readonly patchTimes: number[] = []
  private readonly totals = { patchesSent: 0, patchesMerged: 0, snapshotsSent: 0, transientsSent: 0 }
  private readonly stats_: Omit<StreamStats, 'sockets' | 'wirePatchesPerSec' | 'patchesSent' | 'patchesMerged' | 'snapshotsSent' | 'transientsSent'> = {
    messagesSent: 0,
    unauthorized: 0,
    contractMismatches: 0,
    helperLogDropped: 0,
    lastPingAt: null,
    hello: null,
    hotkey: null,
    presence: null,
    viewport: null,
    connectedAt: null,
  }

  constructor(options: StreamOptions) {
    this.options = options
    this.timers = options.timers ?? realTimers
  }

  register(): void {
    this.options.http.experimental_websocket(
      ROUTES.stream,
      (context) => {
        // Header only: a query-string token would end up in logs.
        const presented = context.headers.get(TOKEN_HEADER)
        return {
          onOpen: async (socket) => {
            const client: Client = { socket, authed: this.options.tokens.verify(presented), outbox: null }
            this.clients.set(socket, client)
            if (!(await client.authed)) {
              this.stats_.unauthorized += 1
              this.clients.delete(socket)
              this.closeSocket(socket, 1008, 'unauthorized')
              return
            }
            await this.options.waitReady()
            if (!this.clients.has(socket)) return
            const outbox = this.makeOutbox(socket)
            const snapshot = this.options.snapshot()
            if (!this.write(socket, { type: 'hello', contract: CONTRACT, plugin: this.options.pluginVersion, rev: snapshot.rev })) return
            client.outbox = outbox
            outbox.sendSnapshot()
            this.stats_.connectedAt = this.timers.now()
          },
          onMessage: async (socket, data) => {
            const client = this.clients.get(socket)
            if (client === undefined || !(await client.authed)) return
            this.onClientMessage(client, data)
          },
          onClose: (socket) => this.drop(socket),
          onError: (socket, error) => {
            this.drop(socket)
            this.options.log.debug(`websocket error: ${error.message}`)
          },
        }
      },
      { auth: 'token' },
    )
  }

  handChanged(id: string): void {
    for (const client of this.clients.values()) {
      if (client.outbox) this.write(client.socket, { type: 'handChanged', id })
    }
  }

  broadcastPatch(patch: Patch): void {
    for (const client of this.clients.values()) client.outbox?.pushPatch(patch)
  }

  broadcastOps(ops: readonly PatchOp[]): void {
    if (ops.length === 0) return
    for (const client of this.clients.values()) client.outbox?.pushOps(ops)
  }

  broadcastTransient(transient: Transient): void {
    for (const client of this.clients.values()) client.outbox?.pushTransient(transient)
  }

  /** Every connection gets a fresh snapshot (source switch, e.g. demo on/off). */
  resnapshotAll(): void {
    for (const client of this.clients.values()) client.outbox?.sendSnapshot()
  }

  bye(reason: Bye['reason']): void {
    for (const client of this.clients.values()) {
      client.outbox?.flush()
      this.write(client.socket, { type: 'bye', reason })
    }
  }

  stats(): StreamStats {
    const now = this.timers.now()
    while (this.patchTimes.length > 0 && (this.patchTimes[0] ?? 0) <= now - RATE_WINDOW_MS) this.patchTimes.shift()
    return {
      ...this.stats_,
      ...this.totals,
      sockets: [...this.clients.values()].filter((c) => c.outbox !== null).length,
      wirePatchesPerSec: Math.round((this.patchTimes.length / (RATE_WINDOW_MS / 1_000)) * 100) / 100,
    }
  }

  /** Closes every socket with 1012 (the helper reconnects at once). */
  dispose(): void {
    for (const client of [...this.clients.values()]) {
      client.outbox?.close()
      this.closeSocket(client.socket, 1012, 'plugin stopping')
    }
    this.clients.clear()
  }

  private makeOutbox(socket: ExperimentalPluginWebSocket): Outbox {
    return new Outbox({
      send: (message) => {
        const sent = this.write(socket, message)
        if (sent) {
          if (message.type === 'patch') {
            this.totals.patchesSent += 1
            this.patchTimes.push(this.timers.now())
            if (this.patchTimes.length > 1_000) this.patchTimes.shift()
          } else if (message.type === 'snapshot') this.totals.snapshotsSent += 1
          else if (message.type === 'transient') this.totals.transientsSent += 1
        }
        return sent
      },
      snapshot: () => this.options.snapshot(),
      timers: this.timers,
      ...(this.options.patchIntervalMs === undefined ? {} : { intervalMs: this.options.patchIntervalMs }),
    })
  }

  private onClientMessage(client: Client, data: string | Uint8Array): void {
    const text = typeof data === 'string' ? data : new TextDecoder().decode(data)
    if (text.length > MAX_CLIENT_FRAME) return
    let raw: unknown
    try {
      raw = JSON.parse(text)
    } catch {
      return
    }
    const parsed = ClientMessage.safeParse(raw)
    if (!parsed.success) {
      this.options.log.debug(`ignored client message (${parsed.error.issues[0]?.message ?? 'invalid'})`)
      return
    }
    const message = parsed.data
    switch (message.type) {
      case 'hello':
        if (!sameMajor(message.contract)) {
          this.stats_.contractMismatches += 1
          this.options.log.warn(`helper speaks ${message.contract.slice(0, 40)}, server ${CONTRACT}; asking it to rebuild`)
          this.write(client.socket, { type: 'bye', reason: 'contract' })
          client.outbox?.close()
          this.drop(client.socket)
          this.closeSocket(client.socket, 1000, 'contract')
          return
        }
        this.stats_.hello = message
        if (message.hotkey !== null) this.stats_.hotkey = message.hotkey
        return
      case 'viewport':
        this.stats_.viewport = message.surface
        this.options.onViewport(message)
        return
      case 'presence':
        if (message.hotkey !== undefined) this.stats_.hotkey = message.hotkey
        this.stats_.presence = message
        this.options.onPresence(message)
        return
      case 'resync':
        this.options.log.debug(`resync from rev ${message.rev}`)
        client.outbox?.sendSnapshot()
        return
      case 'log':
        this.helperLog({ level: message.lvl, area: message.area, msg: message.msg })
        return
      case 'ping':
        this.stats_.lastPingAt = this.timers.now()
        this.write(client.socket, { type: 'pong', at: message.at })
        return
    }
  }

  private helperLog(line: HelperLine): void {
    const now = this.timers.now()
    if (now - this.logWindow.start >= 1_000) this.logWindow = { start: now, count: 0 }
    if (this.logWindow.count >= HELPER_LOG_LINES_PER_SEC) {
      this.stats_.helperLogDropped += 1
      return
    }
    this.logWindow.count += 1
    this.options.helperLog(line)
  }

  private drop(socket: ExperimentalPluginWebSocket): void {
    this.clients.get(socket)?.outbox?.close()
    this.clients.delete(socket)
  }

  private closeSocket(socket: ExperimentalPluginWebSocket, code: number, reason: string): void {
    try {
      socket.close(code, reason)
    } catch {
      // already closed
    }
  }

  private write(socket: ExperimentalPluginWebSocket, message: ServerMessage): boolean {
    try {
      socket.send(JSON.stringify(message))
      this.stats_.messagesSent += 1
      return true
    } catch (error) {
      this.drop(socket)
      this.options.log.debug(`websocket send failed: ${error instanceof Error ? error.message : String(error)}`)
      return false
    }
  }
}
