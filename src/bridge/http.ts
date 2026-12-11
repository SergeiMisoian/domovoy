// The helper bridge on contract domovoy.v1 (SPEC §10.6): token routes + the stream socket.
//   GET  /v1/snapshot → Snapshot
//   GET  /v1/health   → Health
//   POST /v1/intent   → IntentResult (body: Intent ≤ 128 KB, zod-validated)
//   WS   /v1/stream   → server: hello, snapshot, then patch / transient / pong / bye
//                       client: hello (contract check), viewport, presence, resync, log, ping
// bb enforces auth:"token" before a handler runs; the handlers check the token again (defence in depth, and the only
// check the fake test host can exercise). Owned by WP-2 (plugin-server); WP-0 moved the foundation bridge onto v1.
// WP-2 may split this into http.ts / stream.ts / transients.ts (SPEC §10.2).
import { timingSafeEqual } from 'node:crypto'
import type { BbPluginApi, ExperimentalPluginWebSocket } from '@get-bb/plugin-sdk'
import type { DomovoyModel, Logger } from '../contract/seams.ts'
import {
  CONTRACT,
  ClientMessage,
  Intent,
  MAX_INTENT_BYTES,
  ROUTES,
  TOKEN_HEADER,
  sameMajor,
  type ClientHello,
  type Health,
  type IntentResult,
  type ServerMessage,
} from '../contract/v1.ts'
import { HELPER_LOG_PREFIX } from '../shared/brand.ts'
import { realTimers, withTimeout, type Timers } from '../shared/schedule.ts'

export { TOKEN_HEADER }
const READY_WAIT_MS = 5_000
const MAX_CLIENT_FRAME = 256 * 1024
const HELPER_LOG_LINES_PER_SEC = 20

export interface HelperInfo {
  pid: number | null
  uptimeMs: number | null
  contract: string | null
}

export interface BridgeOptions {
  http: BbPluginApi['http']
  model: DomovoyModel
  /** The plugin's HTTP token (bb.sdk.plugins.token). */
  getToken(): Promise<string>
  /** Executes a validated intent (src/actions/intents.ts). Never throws. */
  executeIntent(intent: Intent): Promise<IntentResult>
  /** package.json version, sent in the server hello. */
  pluginVersion: string
  helperInfo(): HelperInfo
  log: Logger
  timers?: Timers
}

export interface BridgeStats {
  sockets: number
  messagesSent: number
  intents: number
  intentErrors: number
  unauthorized: number
  contractMismatches: number
  helperLogDropped: number
  lastIntentAt: number | null
  lastPingAt: number | null
  /** The helper's last hello (geometry, hotkey report, build hash) for status / doctor. */
  hello: ClientHello | null
  hotkey: ClientHello['hotkey']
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

function presentedToken(headers: Headers): string | null {
  // Header only: a query-string token would end up in logs.
  return headers.get(TOKEN_HEADER)
}

export class Bridge {
  private readonly options: BridgeOptions
  private readonly timers: Timers
  private readonly sockets = new Set<ExperimentalPluginWebSocket>()
  private readonly tokens: TokenCheck
  private readonly offs: Array<() => void> = []
  private logWindow = { start: 0, count: 0 }
  private readonly stats_: BridgeStats = {
    sockets: 0,
    messagesSent: 0,
    intents: 0,
    intentErrors: 0,
    unauthorized: 0,
    contractMismatches: 0,
    helperLogDropped: 0,
    lastIntentAt: null,
    lastPingAt: null,
    hello: null,
    hotkey: null,
  }

  constructor(options: BridgeOptions) {
    this.options = options
    this.timers = options.timers ?? realTimers
    this.tokens = new TokenCheck(options.getToken, () => this.timers.now())
  }

  register(): void {
    const { http, model } = this.options
    const unauthorized = (c: { json: (body: unknown, status: 401) => Response }) => {
      this.stats_.unauthorized += 1
      return c.json({ ok: false, code: 'unauthorized' }, 401)
    }

    http.route(
      'GET',
      ROUTES.snapshot,
      async (c) => {
        if (!(await this.tokens.verify(presentedToken(c.req.raw.headers)))) return unauthorized(c)
        await this.waitReady()
        return c.json(model.snapshot())
      },
      { auth: 'token' },
    )

    http.route(
      'GET',
      ROUTES.health,
      async (c) => {
        if (!(await this.tokens.verify(presentedToken(c.req.raw.headers)))) return unauthorized(c)
        const health: Health = { ok: true, rev: model.rev, helper: this.options.helperInfo() }
        return c.json(health)
      },
      { auth: 'token' },
    )

    http.route(
      'POST',
      ROUTES.intent,
      async (c) => {
        if (!(await this.tokens.verify(presentedToken(c.req.raw.headers)))) return unauthorized(c)
        const invalid = (message: string) => {
          this.stats_.intentErrors += 1
          const result: IntentResult = { ok: false, code: 'invalid', message }
          return c.json(result, 400)
        }
        const length = Number(c.req.header('content-length') ?? '0')
        if (length > MAX_INTENT_BYTES) return invalid('body too large')
        let text: string
        try {
          text = await c.req.text()
        } catch {
          return invalid('unreadable body')
        }
        if (Buffer.byteLength(text, 'utf8') > MAX_INTENT_BYTES) return invalid('body too large')
        let body: unknown
        try {
          body = JSON.parse(text)
        } catch {
          return invalid('body must be JSON')
        }
        const parsed = Intent.safeParse(body)
        if (!parsed.success) {
          const issue = parsed.error.issues[0]
          const where = issue?.path.length ? ` at ${issue.path.join('.')}` : ''
          return invalid(`invalid intent${where}: ${issue?.message ?? 'unknown error'}`)
        }
        this.stats_.intents += 1
        this.stats_.lastIntentAt = this.timers.now()
        const result = await this.options.executeIntent(parsed.data)
        if (!result.ok) {
          this.stats_.intentErrors += 1
          this.options.log.debug(`bridge: intent ${parsed.data.type} refused: ${result.code}`)
        }
        return c.json(result)
      },
      { auth: 'token' },
    )

    http.experimental_websocket(
      ROUTES.stream,
      (context) => {
        const presented = presentedToken(context.headers)
        return {
          onOpen: async (socket) => {
            if (!(await this.tokens.verify(presented))) {
              this.stats_.unauthorized += 1
              socket.close(1008, 'unauthorized')
              return
            }
            await this.waitReady()
            const snapshot = model.snapshot()
            const hello: ServerMessage = { type: 'hello', contract: CONTRACT, plugin: this.options.pluginVersion, rev: snapshot.rev }
            if (!this.sendOne(socket, hello) || !this.sendOne(socket, snapshot)) return
            this.sockets.add(socket)
            this.stats_.sockets = this.sockets.size
          },
          onMessage: (socket, data) => this.onClientMessage(socket, data),
          onClose: (socket) => this.drop(socket),
          onError: (socket, error) => {
            this.drop(socket)
            this.options.log.debug(`bridge: websocket error: ${error.message}`)
          },
        }
      },
      { auth: 'token' },
    )

    this.offs.push(
      model.onPatch((patch) => this.broadcast(patch)),
      model.onTransient((transient) => this.broadcast(transient)),
    )
  }

  /** Sends a message to every connected helper. */
  broadcast(message: ServerMessage): void {
    for (const socket of [...this.sockets]) this.sendOne(socket, message)
  }

  stats(): BridgeStats {
    return { ...this.stats_, sockets: this.sockets.size }
  }

  /** Closes every socket with 1012 (the helper reconnects at once) and unsubscribes. */
  dispose(): void {
    for (const off of this.offs.splice(0)) off()
    for (const socket of this.sockets) {
      try {
        socket.close(1012, 'plugin stopping')
      } catch {
        // already closed
      }
    }
    this.sockets.clear()
  }

  private onClientMessage(socket: ExperimentalPluginWebSocket, data: unknown): void {
    if (typeof data !== 'string' || data.length > MAX_CLIENT_FRAME) return
    let raw: unknown
    try {
      raw = JSON.parse(data)
    } catch {
      return
    }
    const parsed = ClientMessage.safeParse(raw)
    if (!parsed.success) {
      this.options.log.debug(`bridge: ignored client message (${parsed.error.issues[0]?.message ?? 'invalid'})`)
      return
    }
    const message = parsed.data
    switch (message.type) {
      case 'hello':
        if (!sameMajor(message.contract)) {
          this.stats_.contractMismatches += 1
          this.options.log.warn(`bridge: helper speaks ${message.contract}, server ${CONTRACT}; asking it to rebuild`)
          this.sendOne(socket, { type: 'bye', reason: 'contract' })
          this.drop(socket)
          try {
            socket.close(1000, 'contract')
          } catch {
            // already closed
          }
          return
        }
        this.stats_.hello = message
        this.stats_.hotkey = message.hotkey
        return
      case 'viewport':
        this.options.model.setViewport(message)
        return
      case 'presence':
        if (message.hotkey !== undefined) this.stats_.hotkey = message.hotkey
        this.options.model.setPresence(message)
        return
      case 'resync':
        this.sendOne(socket, this.options.model.snapshot())
        return
      case 'log':
        this.helperLog(message.lvl, `${message.area}: ${message.msg}`)
        return
      case 'ping':
        this.stats_.lastPingAt = this.timers.now()
        this.sendOne(socket, { type: 'pong', at: message.at })
        return
    }
  }

  private helperLog(level: 'debug' | 'info' | 'warn' | 'error', line: string): void {
    const now = this.timers.now()
    if (now - this.logWindow.start >= 1_000) this.logWindow = { start: now, count: 0 }
    if (this.logWindow.count >= HELPER_LOG_LINES_PER_SEC) {
      this.stats_.helperLogDropped += 1
      return
    }
    this.logWindow.count += 1
    this.options.log[level](`${HELPER_LOG_PREFIX} ${line.slice(0, 2_000)}`)
  }

  private drop(socket: ExperimentalPluginWebSocket): void {
    this.sockets.delete(socket)
    this.stats_.sockets = this.sockets.size
  }

  private async waitReady(): Promise<void> {
    await withTimeout(this.options.model.ready, READY_WAIT_MS, 'initial sweep').catch(() => undefined)
  }

  private sendOne(socket: ExperimentalPluginWebSocket, message: ServerMessage): boolean {
    try {
      socket.send(JSON.stringify(message))
      this.stats_.messagesSent += 1
      return true
    } catch (error) {
      this.drop(socket)
      this.options.log.debug(`bridge: websocket send failed: ${error instanceof Error ? error.message : String(error)}`)
      return false
    }
  }
}
