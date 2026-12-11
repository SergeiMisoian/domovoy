// The helper bridge: token-authenticated HTTP routes and the /events WebSocket.
//   GET  /snapshot  → Snapshot
//   POST /command   → CommandResult (body: Command)
//   WS   /events    → first {type:'snapshot'}, then deltas; {type:'ping'} every 20 s
// bb enforces auth:'token' before a handler runs; the handlers check the token again
// (defence in depth, and the only check the fake test host can exercise).
import { timingSafeEqual } from 'node:crypto'
import type { BbPluginApi, ExperimentalPluginWebSocket } from '@get-bb/plugin-sdk'
import { executeCommand, parseCommand, type CommandDeps } from './commands.ts'
import type { ClientSettings, ServerMessage } from './contract.ts'
import type { NotchModel } from './model.ts'
import { Coalescer, realTimers, withTimeout, type Timers } from './schedule.ts'

export const TOKEN_HEADER = 'x-bb-plugin-token'
const MAX_BODY_BYTES = 256 * 1024
const READY_WAIT_MS = 5_000

export interface BridgeOptions {
  http: BbPluginApi['http']
  model: NotchModel
  /** The plugin's HTTP token (bb.sdk.plugins.token). */
  getToken(): Promise<string>
  clientSettings(): Promise<ClientSettings>
  commandDeps: CommandDeps
  log: { debug(message: string): void; info(message: string): void; warn(message: string): void }
  timers?: Timers
  pingIntervalMs?: number
  /** Minimum spacing of messages per thread/interaction key (100 ms = ≤ 10 msgs/s). */
  coalesceMs?: number
}

export interface BridgeStats {
  sockets: number
  messagesSent: number
  commands: number
  commandErrors: number
  unauthorized: number
  lastCommandAt: number | null
  lastPongAt: number | null
}

/** Compares a presented token with the plugin token, re-reading it once after a rotation. */
export class TokenCheck {
  private cached: string | null = null
  private lastRefresh = 0
  private readonly getToken: () => Promise<string>
  private readonly now: () => number

  constructor(getToken: () => Promise<string>, now: () => number = Date.now) {
    this.getToken = getToken
    this.now = now
  }

  async verify(presented: string | null | undefined): Promise<boolean> {
    if (presented === null || presented === undefined || presented === '') return false
    if (this.cached === null) await this.refresh()
    if (this.cached !== null && same(presented, this.cached)) return true
    if (this.now() - this.lastRefresh < 5_000) return false
    await this.refresh()
    return this.cached !== null && same(presented, this.cached)
  }

  private async refresh(): Promise<void> {
    this.lastRefresh = this.now()
    try {
      this.cached = await this.getToken()
    } catch {
      this.cached = null
    }
  }
}

function same(a: string, b: string): boolean {
  const left = Buffer.from(a, 'utf8')
  const right = Buffer.from(b, 'utf8')
  return left.length === right.length && timingSafeEqual(left, right)
}

function presentedToken(headers: Headers, url: URL): string | null {
  return headers.get(TOKEN_HEADER) ?? url.searchParams.get('token')
}

function coalesceKey(message: ServerMessage): string | null {
  switch (message.type) {
    case 'thread':
      return `t:${message.thread.id}`
    case 'thread-removed':
      return `t:${message.threadId}`
    case 'interaction':
      return `i:${message.interaction.id}`
    case 'interaction-removed':
      return `i:${message.interactionId}`
    case 'counts':
    case 'usage':
    case 'settings':
    case 'live':
      return message.type
    case 'snapshot':
    case 'alert':
    case 'ping':
      return null
  }
}

export class Bridge {
  private readonly options: BridgeOptions
  private readonly timers: Timers
  private readonly sockets = new Set<ExperimentalPluginWebSocket>()
  private readonly coalescer: Coalescer<ServerMessage>
  private readonly tokens: TokenCheck
  private pingTimer: ReturnType<typeof setInterval> | null = null
  private unsubscribe: (() => void) | null = null
  private readonly stats_: BridgeStats = {
    sockets: 0,
    messagesSent: 0,
    commands: 0,
    commandErrors: 0,
    unauthorized: 0,
    lastCommandAt: null,
    lastPongAt: null,
  }

  constructor(options: BridgeOptions) {
    this.options = options
    this.timers = options.timers ?? realTimers
    this.coalescer = new Coalescer((message) => this.sendAll(message), options.coalesceMs ?? 100, this.timers)
    this.tokens = new TokenCheck(options.getToken, () => this.timers.now())
  }

  register(): void {
    const { http, model } = this.options

    http.route(
      'GET',
      '/snapshot',
      async (c) => {
        if (!(await this.tokens.verify(presentedToken(c.req.raw.headers, new URL(c.req.url))))) {
          this.stats_.unauthorized += 1
          return c.json({ ok: false, error: 'unauthorized' }, 401)
        }
        await this.waitReady()
        return c.json(model.snapshot(await this.options.clientSettings()))
      },
      { auth: 'token' },
    )

    http.route(
      'POST',
      '/command',
      async (c) => {
        if (!(await this.tokens.verify(presentedToken(c.req.raw.headers, new URL(c.req.url))))) {
          this.stats_.unauthorized += 1
          return c.json({ ok: false, error: 'unauthorized' }, 401)
        }
        const length = Number(c.req.header('content-length') ?? '0')
        if (length > MAX_BODY_BYTES) return c.json({ ok: false, error: 'body too large' }, 400)
        let body: unknown
        try {
          body = await c.req.json()
        } catch {
          return c.json({ ok: false, error: 'body must be JSON' }, 400)
        }
        const parsed = parseCommand(body)
        if (!parsed.ok) {
          this.stats_.commandErrors += 1
          return c.json({ ok: false, error: parsed.error }, 400)
        }
        this.stats_.commands += 1
        this.stats_.lastCommandAt = this.timers.now()
        const outcome = await executeCommand(parsed.command, {
          ...this.options.commandDeps,
          onPong: (at) => this.recordPong(at),
        })
        if (!outcome.result.ok) {
          this.stats_.commandErrors += 1
          this.options.log.debug(`command ${parsed.command.type} refused: ${outcome.result.error}`)
        }
        return c.json(outcome.result, outcome.status)
      },
      { auth: 'token' },
    )

    http.experimental_websocket(
      '/events',
      (context) => {
        const presented = presentedToken(context.headers, context.url)
        return {
          onOpen: async (socket) => {
            if (!(await this.tokens.verify(presented))) {
              this.stats_.unauthorized += 1
              socket.close(1008, 'unauthorized')
              return
            }
            await this.waitReady()
            const snapshot = model.snapshot(await this.options.clientSettings())
            if (!this.sendOne(socket, { type: 'snapshot', snapshot })) return
            this.sockets.add(socket)
            this.stats_.sockets = this.sockets.size
            this.ensurePing()
          },
          onMessage: (_socket, data) => {
            // The helper answers pings over POST /command; a {type:'pong'} frame is accepted too.
            if (typeof data !== 'string' || data.length > 1_024) return
            try {
              const message = JSON.parse(data) as { type?: unknown; at?: unknown }
              if (message.type === 'pong' && typeof message.at === 'number') this.recordPong(message.at)
            } catch {
              // ignore
            }
          },
          onClose: (socket) => {
            this.sockets.delete(socket)
            this.stats_.sockets = this.sockets.size
          },
          onError: (socket, error) => {
            this.sockets.delete(socket)
            this.stats_.sockets = this.sockets.size
            this.options.log.debug(`websocket error: ${error.message}`)
          },
        }
      },
      { auth: 'token' },
    )

    this.unsubscribe = model.onMessage((message) => this.publish(message))
  }

  /** Queues a message for every connected helper (coalesced per thread/interaction). */
  publish(message: ServerMessage): void {
    if (message.type === 'alert') {
      // Make sure the row the alert points at is current before the alert lands.
      this.coalescer.flush()
    }
    this.coalescer.push(coalesceKey(message), message)
  }

  pushSettings(settings: ClientSettings): void {
    this.publish({ type: 'settings', settings })
  }

  stats(): BridgeStats {
    return { ...this.stats_, sockets: this.sockets.size }
  }

  /** Closes every socket (helper reconnects) and stops timers. */
  dispose(): void {
    this.unsubscribe?.()
    this.unsubscribe = null
    if (this.pingTimer !== null) clearInterval(this.pingTimer)
    this.pingTimer = null
    this.coalescer.dispose()
    for (const socket of this.sockets) {
      try {
        socket.close(1012, 'plugin stopping')
      } catch {
        // already closed
      }
    }
    this.sockets.clear()
  }

  private recordPong(at: number): void {
    this.stats_.lastPongAt = this.timers.now()
    void at
  }

  private async waitReady(): Promise<void> {
    await withTimeout(this.options.model.ready, READY_WAIT_MS, 'initial sweep').catch(() => undefined)
  }

  private ensurePing(): void {
    if (this.pingTimer !== null) return
    this.pingTimer = setInterval(() => {
      if (this.sockets.size === 0) return
      this.publish({ type: 'ping', at: this.timers.now() })
    }, this.options.pingIntervalMs ?? 20_000)
    this.pingTimer.unref?.()
  }

  private sendAll(message: ServerMessage): void {
    if (this.sockets.size === 0) return
    for (const socket of [...this.sockets]) this.sendOne(socket, message)
  }

  private sendOne(socket: ExperimentalPluginWebSocket, message: ServerMessage): boolean {
    try {
      socket.send(JSON.stringify(message))
      this.stats_.messagesSent += 1
      return true
    } catch (error) {
      this.sockets.delete(socket)
      this.options.log.debug(`websocket send failed: ${error instanceof Error ? error.message : String(error)}`)
      return false
    }
  }
}
