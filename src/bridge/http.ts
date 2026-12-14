// The helper bridge on contract domovoy.v1 (SPEC §10.6). Owned by WP-2 (plugin-server).
//   GET  /v1/snapshot → Snapshot                    GET /v1/health → Health
//   POST /v1/intent   → IntentResult (body: Intent ≤ 128 KB, zod-validated, executed by src/actions/intents.ts)
//   WS   /v1/stream   → stream.ts (hello, snapshot, patches ≤ 4 Hz, transients, client messages)
// bb enforces auth:"token" before a handler runs; the handlers check the token again (defence in depth, and the only
// check the fake test host exercises). The token is read from the header only — a query-string token ends up in logs.
//
// The bridge only talks to the `DomovoyModel` seam (src/contract/seams.ts). Usage meters reach the helper through the
// model (`setUsage`), and `bb domovoy demo` may swap the model behind the seam (WP-7); the bridge does not care.
import { timingSafeEqual } from 'node:crypto'
import type { HandTasks } from '../hand/tasks.ts'
import type { BbPluginApi } from '@get-bb/plugin-sdk'
import type { DomovoyModel, Logger } from '../contract/seams.ts'
import {
  Intent,
  MAX_INTENT_BYTES,
  MAX_HAND_BYTES,
  ConversationRequest,
  ConversationPage,
  HandReply,
  ROUTES,
  TOKEN_HEADER,
  type Bye,
  type Health,
  type IntentResult,
  type Presence,
  type Snapshot,
  type Viewport,
} from '../contract/v1.ts'
import type { RequestMemory } from '../actions/requests.ts'
import type { HelperLine } from '../helper/logs.ts'
import { realTimers, withTimeout, type Timers } from '../shared/schedule.ts'
import { StreamHub, type StreamStats } from './stream.ts'

export { TOKEN_HEADER }
const READY_WAIT_MS = 5_000

/** Compares a presented token with the plugin token, re-reading it (rate-limited) after a rotation. */
export class TokenCheck {
  private cached: string | null = null
  private lastRefresh = Number.NEGATIVE_INFINITY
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

export interface HelperInfo {
  pid: number | null
  uptimeMs: number | null
}

export interface BridgeOptions {
  hand?: HandTasks
  conversation?: (request: ConversationRequest, signal: AbortSignal) => Promise<ConversationPage>
  http: BbPluginApi['http']
  model: DomovoyModel
  /** The plugin's HTTP token (bb.sdk.plugins.token). */
  getToken(): Promise<string>
  /** Executes a validated intent against bb (src/actions/intents.ts). Never throws. */
  executeIntent(intent: Intent): Promise<IntentResult>
  /** package.json version, sent in the server hello. */
  pluginVersion: string
  helperInfo(): HelperInfo
  /** Requests seen on the wire (answer races, src/actions/requests.ts). */
  requests: Pick<RequestMemory, 'observe'>
  helperLog(line: HelperLine): void
  onViewport?(viewport: Viewport): void
  onPresence?(presence: Presence): void
  log: Logger
  timers?: Timers
  patchIntervalMs?: number
}

export interface BridgeStats extends StreamStats {
  intents: number
  intentErrors: number
  unauthorized: number
  lastIntentAt: number | null
}

export class Bridge {
  private readonly options: BridgeOptions
  private readonly timers: Timers
  private readonly tokens: TokenCheck
  private readonly hub: StreamHub
  private readonly model: DomovoyModel
  private offs: Array<() => void> = []
  private readonly counters = { intents: 0, intentErrors: 0, unauthorized: 0, lastIntentAt: null as number | null }

  constructor(options: BridgeOptions) {
    this.options = options
    this.timers = options.timers ?? realTimers
    this.tokens = new TokenCheck(options.getToken, () => this.timers.now())
    this.model = options.model
    this.hub = new StreamHub({
      http: options.http,
      tokens: this.tokens,
      snapshot: () => this.snapshot(),
      waitReady: () => this.waitReady(),
      pluginVersion: options.pluginVersion,
      onViewport: (viewport) => {
        this.model.setViewport(viewport)
        options.onViewport?.(viewport)
      },
      onPresence: (presence) => {
        this.model.setPresence(presence)
        options.onPresence?.(presence)
      },
      helperLog: options.helperLog,
      log: options.log,
      timers: this.timers,
      ...(options.patchIntervalMs === undefined ? {} : { patchIntervalMs: options.patchIntervalMs }),
    })
  }

  watchHand(events: BbPluginApi['events']): void {
    this.options.hand?.connect(events, id => this.hub.handChanged(id))
  }

  register(): void {
    const { http } = this.options
    const authorized = async (headers: Headers) => this.tokens.verify(headers.get(TOKEN_HEADER))
    const unauthorized = (c: { json: (body: unknown, status: 401) => Response }) => {
      this.counters.unauthorized += 1
      return c.json({ ok: false, code: 'unauthorized' }, 401)
    }

    http.route(
      'GET',
      ROUTES.snapshot,
      async (c) => {
        if (!(await authorized(c.req.raw.headers))) return unauthorized(c)
        await this.waitReady()
        return c.json(this.snapshot())
      },
      { auth: 'token' },
    )

    http.route(
      'GET',
      ROUTES.health,
      async (c) => {
        if (!(await authorized(c.req.raw.headers))) return unauthorized(c)
        const info = this.options.helperInfo()
        const hello = this.hub.stats().hello
        const health: Health = {
          ok: true,
          rev: this.model.rev,
          helper: { pid: info.pid, uptimeMs: info.uptimeMs, contract: info.pid === null ? null : (hello?.contract ?? null) },
        }
        return c.json(health)
      },
      { auth: 'token' },
    )

    http.route(
      'POST',
      ROUTES.intent,
      async (c) => {
        if (!(await authorized(c.req.raw.headers))) return unauthorized(c)
        const invalid = (message: string) => {
          this.counters.intentErrors += 1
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
        this.counters.intents += 1
        this.counters.lastIntentAt = this.timers.now()
        const result = await this.options.executeIntent(parsed.data)
        if (!result.ok) this.counters.intentErrors += 1
        return c.json(result)
      },
      { auth: 'token' },
    )

    // Explicit private reads/submissions share auth, size checks and a no-store policy. No body in errors.
    const privateRoute = (path: string, limit: number, run: (body: unknown, signal: AbortSignal) => Promise<object | null>) => {
      http.route('POST', path, async (c) => {
        if (!(await authorized(c.req.raw.headers))) return unauthorized(c)
        c.header('Cache-Control', 'no-store')
        const invalid = () => c.json({ ok: false, code: 'invalid' }, 400)
        if (Number(c.req.header('content-length')) > limit) return invalid()
        let body: unknown
        try {
          const raw = await c.req.text()
          if (Buffer.byteLength(raw) > limit) return invalid()
          body = JSON.parse(raw)
        } catch { return invalid() }
        const reply = await run(body, c.req.raw.signal)
        return reply ? c.json(reply) : invalid()
      }, { auth: 'token' })
    }
    const conversation = this.options.conversation
    if (conversation) privateRoute(ROUTES.conversation, 8192, async (body, signal) => {
      const request = ConversationRequest.safeParse(body)
      if (!request.success) return null
      const page = ConversationPage.safeParse(await conversation(request.data, signal))
      return page.success ? page.data : { ok: false, messages: [], threadId: request.data.threadId }
    })
    const hand = this.options.hand
    if (hand) privateRoute(ROUTES.hand, MAX_HAND_BYTES, async body => {
      const parsed = HandReply.safeParse(await hand.handle(body))
      return parsed.success ? parsed.data : { ok: false, code: 'unavailable' }
    })

    this.hub.register()
    this.subscribe()
  }

  /** The current snapshot (what GET /v1/snapshot and every WS snapshot carry); its requests are remembered. */
  snapshot(): Snapshot {
    const snapshot = this.model.snapshot()
    this.options.requests.observe(snapshot)
    return snapshot
  }

  /** Every connected helper gets a fresh snapshot now (e.g. after the source behind the seam changed). */
  resnapshotAll(): void {
    this.hub.resnapshotAll()
  }

  /** `bye {reason}` to every connected helper (the sockets stay open; `contract` closes them). */
  bye(reason: Bye['reason']): void {
    this.hub.bye(reason)
  }

  stats(): BridgeStats {
    const hub = this.hub.stats()
    // 401s on the HTTP routes plus sockets closed with 1008.
    return { ...hub, ...this.counters, unauthorized: hub.unauthorized + this.counters.unauthorized }
  }

  /** Closes every socket with 1012 and unsubscribes. */
  dispose(): void {
    for (const off of this.offs.splice(0)) off()
    this.hub.dispose()
  }

  private subscribe(): void {
    for (const off of this.offs.splice(0)) off()
    this.offs.push(
      this.model.onPatch((patch) => {
        this.options.requests.observe(patch)
        this.hub.broadcastPatch(patch)
      }),
      this.model.onTransient((transient) => this.hub.broadcastTransient(transient)),
    )
  }

  private async waitReady(): Promise<void> {
    await withTimeout(this.model.ready, READY_WAIT_MS, 'initial sweep').catch(() => undefined)
  }
}
