// End-to-end harness (SPEC §10.13, §11.4). Owned by WP-7 (tests/QA).
//
// Boots the REAL plugin (server.ts: settings, model, bridge, actions, CLI) in the SDK's fake host on top of a FakeBb
// (src/demo/fake-bb.ts), under node's mock timers (virtual time), and connects a FakeHelper: a client that speaks
// domovoy.v1 exactly like the Swift helper over the plugin's real /v1/stream WebSocket handler and POST /v1/intent:
//   - every server frame is parsed with the strict zod ServerMessage (a contract violation is recorded and fails tests),
//   - snapshots replace and patches apply like native/Sources/Model/Store.swift (rev gap → resync),
//   - transients are de-duplicated by id (64-id ring) and time-stamped in virtual time.
// The helper service is never started here, so nothing is built or launched.
import { mock } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../../server.ts'
import {
  CONTRACT,
  IntentResult,
  ServerMessage,
  TOKEN_HEADER,
  type ClientMessage,
  type Intent,
  type Patch,
  type Presence,
  type Snapshot,
  type Transient,
  type Viewport,
} from '../../src/contract/v1.ts'
import { FakeBb } from '../../src/demo/fake-bb.ts'
import { play, presence, type Clock } from '../../src/demo/player.ts'
import type { HelperPort, Scenario, Step } from '../../src/demo/scenario.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { transientRefs } from './invariants.ts'

/** 2026-12-11 14:00 UTC (17:00 in Tbilisi): a weekday afternoon. */
export const T0 = Date.UTC(2026, 11, 11, 14, 0, 0)
export const TOKEN = 'tok-demo'

type Host = ReturnType<typeof createFakePluginHost>
type Socket = Awaited<ReturnType<Host['harness']['behavior']['experimental_openWebSocket']>>

const flushOnce = () => new Promise<void>((resolve) => setImmediate(resolve))

export async function flush(rounds = 6): Promise<void> {
  for (let i = 0; i < rounds; i += 1) await flushOnce()
}

export interface Received<T> {
  at: number
  value: T
}

export interface BootOptions {
  settings?: Record<string, string | number | boolean>
  /** Before the plugin starts: state found by the first sweep. */
  seed?: (bb: FakeBb) => void
  t0?: number
  /** Connect a helper right away (default true). */
  helper?: boolean
}

/** A fake helper on the plugin's real stream / intent routes. */
export class FakeHelper {
  readonly frames: Array<Received<ServerMessage>> = []
  readonly violations: string[] = []
  readonly transients: Array<Received<Transient>> = []
  readonly repeats: string[] = []
  /** transients that named something the helper did not have yet (it could not render them) */
  readonly refProblems: string[] = []
  readonly patches: Array<Received<Patch>> = []
  snapshot: Snapshot | null = null
  resyncs = 0
  closed: { code: number | null; reason: string | null } | null = null
  private seen: string[] = []
  private read = 0
  private readonly e2e: E2E
  readonly socket: Socket

  constructor(e2e: E2E, socket: Socket) {
    this.e2e = e2e
    this.socket = socket
  }

  /** Reads new frames from the socket (called by E2E.advance). */
  sync(): void {
    const sent = this.socket.sent
    while (this.read < sent.length) {
      const raw = sent[this.read]
      this.read += 1
      const at = Date.now()
      let json: unknown
      try {
        json = JSON.parse(String(raw))
      } catch {
        this.violations.push(`not JSON: ${String(raw).slice(0, 120)}`)
        continue
      }
      const parsed = ServerMessage.safeParse(json)
      if (!parsed.success) {
        const issue = parsed.error.issues[0]
        this.violations.push(`${(json as { type?: string }).type ?? '?'}: ${issue?.path.join('.') ?? ''} ${issue?.message ?? ''}`)
        continue
      }
      const message = parsed.data
      this.frames.push({ at, value: message })
      switch (message.type) {
        case 'snapshot':
          this.snapshot = message
          break
        case 'patch':
          this.patches.push({ at, value: message })
          this.apply(message)
          break
        case 'transient':
          if (this.seen.includes(message.id)) {
            this.repeats.push(message.id)
            break
          }
          this.seen.push(message.id)
          if (this.seen.length > 64) this.seen.shift()
          this.refProblems.push(...transientRefs(message, this.snapshot))
          this.transients.push({ at, value: message })
          break
        default:
          break
      }
    }
    if (this.closed === null && this.socket.closeCalls.length > 0) this.closed = this.socket.closeCalls[0] ?? null
  }

  /** native/Sources/Model/Store.swift `apply`, in TypeScript. */
  private apply(patch: Patch): void {
    const snap = this.snapshot
    if (snap === null) return
    if (patch.rev <= snap.rev) return
    if (patch.rev !== snap.rev + 1) {
      this.resyncs += 1
      void this.send({ type: 'resync', rev: snap.rev })
      return
    }
    const next: Snapshot = { ...snap, rev: patch.rev, families: [...snap.families] }
    for (const op of patch.ops) {
      switch (op.op) {
        case 'family': {
          const index = next.families.findIndex((f) => f.id === op.family.id)
          if (index >= 0) next.families[index] = op.family
          else next.families.push(op.family)
          break
        }
        case 'familyRemove':
          next.families = next.families.filter((f) => f.id !== op.id)
          break
        case 'order': {
          const rank = new Map(op.ids.map((id, i) => [id, i]))
          next.families.sort((a, b) => (rank.get(a.id) ?? Number.MAX_SAFE_INTEGER) - (rank.get(b.id) ?? Number.MAX_SAFE_INTEGER) || a.rank - b.rank)
          next.families = next.families.map((f, i) => ({ ...f, rank: i }))
          break
        }
        case 'requests':
          next.requests = op.requests
          break
        case 'ears':
          next.ears = op.ears
          break
        case 'counts':
          next.counts = op.counts
          break
        case 'usage':
          next.usage = op.usage
          break
        case 'hygiene':
          next.hygiene = op.hygiene
          break
        case 'state':
          next.state = op.state
          break
      }
    }
    this.snapshot = next
  }

  async send(message: ClientMessage): Promise<void> {
    await this.socket.receive(JSON.stringify(message))
  }

  async hello(contract: string = CONTRACT): Promise<void> {
    await this.send({ type: 'hello', contract, helper: 'e2e', geometry: null, hotkey: { chord: 'ctrl+option+k', ok: true, error: null } })
  }

  async presence(p: { away?: boolean; bbFrontmost?: boolean }): Promise<void> {
    const message: Presence = presence(p)
    await this.send(message)
  }

  async viewport(v: Partial<Viewport> = {}): Promise<void> {
    await this.send({ type: 'viewport', surface: 'none', familyIds: [], expanded: null, cardRequestId: null, resultFamilyId: null, ...v })
  }

  async intent(intent: Intent): Promise<IntentResult> {
    return this.e2e.intent(intent)
  }

  transientsOf<K extends Transient['kind']>(kind: K): Array<Received<Extract<Transient, { kind: K }>>> {
    return this.transients.filter((t) => t.value.kind === kind) as Array<Received<Extract<Transient, { kind: K }>>>
  }

  families(lane?: string) {
    return (this.snapshot?.families ?? []).filter((f) => lane === undefined || f.lane === lane)
  }

  family(id: string) {
    return this.snapshot?.families.find((f) => f.id === id)
  }
}

export class E2E {
  readonly fake: FakeBb
  host: Host
  helper: FakeHelper | null = null
  private services: Array<{ controller: AbortController; done: Promise<void> }> = []
  private disposed = false
  private readonly t0: number

  private constructor(fake: FakeBb, host: Host, t0: number) {
    this.fake = fake
    this.host = host
    this.t0 = t0
  }

  static async boot(options: BootOptions = {}): Promise<E2E> {
    const t0 = options.t0 ?? T0
    mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'], now: t0 })
    const fake = new FakeBb()
    options.seed?.(fake)
    const host = createFakePluginHost({
      pluginId: PLUGIN_ID,
      settings: { enabled: false, ...options.settings },
      sdk: fake.sdk as never,
    })
    fake.deliver = async (event, payload) => {
      await host.harness.behavior.emitThreadEvent(event as never, payload as never)
    }
    const e2e = new E2E(fake, host, t0)
    await plugin(host.bb)
    e2e.services = ['model', 'usage'].map((name) => host.harness.behavior.runService(name))
    await e2e.advance(1_000)
    if (options.helper !== false) await e2e.connect()
    return e2e
  }

  /** Virtual ms since boot. */
  get elapsed(): number {
    return Date.now() - this.t0
  }

  /** Opens the stream like the helper (token header), says hello, waits for hello + snapshot. */
  async connect(options: { token?: string; hello?: boolean } = {}): Promise<FakeHelper> {
    const socket = await this.host.harness.behavior.experimental_openWebSocket('/v1/stream', {
      headers: { [TOKEN_HEADER]: options.token ?? TOKEN },
    })
    const helper = new FakeHelper(this, socket)
    this.helper = helper
    for (let i = 0; i < 200 && helper.snapshot === null && helper.closed === null; i += 1) await this.advance(50)
    if (options.hello !== false && helper.closed === null) await helper.hello()
    await this.advance(50)
    return helper
  }

  /** Advances virtual time in steps, flushing promises and reading frames after each step. */
  async advance(ms: number, step = 50): Promise<void> {
    let left = ms
    while (left > 0) {
      const dt = Math.min(step, left)
      mock.timers.tick(dt)
      left -= dt
      await flush()
      this.helper?.sync()
    }
    if (ms === 0) {
      await flush()
      this.helper?.sync()
    }
  }

  /** Advances until `check` holds (or `limitMs` of virtual time passed). Returns whether it held. */
  async until(check: () => boolean, limitMs = 10_000, step = 50): Promise<boolean> {
    for (let spent = 0; spent <= limitMs; spent += step) {
      if (check()) return true
      await this.advance(step, step)
    }
    return check()
  }

  async intent(intent: Intent): Promise<IntentResult> {
    const response = await this.host.harness.behavior.fetchHttp('POST', '/v1/intent', {
      headers: { [TOKEN_HEADER]: TOKEN, 'content-type': 'application/json' },
      body: JSON.stringify(intent),
    })
    const result = IntentResult.parse(await response.json())
    await this.advance(0)
    return result
  }

  async snapshotNow(): Promise<Snapshot> {
    const response = await this.host.harness.behavior.fetchHttp('GET', '/v1/snapshot', { headers: { [TOKEN_HEADER]: TOKEN } })
    const { Snapshot } = await import('../../src/contract/v1.ts')
    return Snapshot.parse(await response.json())
  }

  /** Runs `bb domovoy <argv>`; virtual time keeps moving meanwhile. `ms` is real (wall-clock) handler time. */
  async cli(argv: string[]): Promise<{ exitCode: number; stdout: string; stderr: string; ms: number }> {
    const started = performance.now()
    let settled = false
    const pending = this.host.harness.behavior.runCli(argv).finally(() => {
      settled = true
    })
    let ms = 0
    void pending.then(() => {
      ms = performance.now() - started
    }, () => {
      ms = performance.now() - started
    })
    for (let i = 0; i < 2_400 && !settled; i += 1) {
      await flush(2)
      if (!settled) mock.timers.tick(25)
    }
    const result = await pending
    return { exitCode: result.exitCode, stdout: result.stdout ?? '', stderr: result.stderr ?? '', ms: ms || performance.now() - started }
  }

  /** `bb plugin reload domovoy`: the old instance is disposed (sockets close 1012), a new one starts. */
  async reload(): Promise<void> {
    let done = false
    const next = this.host.harness.lifecycle.reload(plugin).finally(() => {
      done = true
    })
    for (let i = 0; i < 400 && !done; i += 1) {
      await flush(2)
      if (!done) mock.timers.tick(25)
    }
    this.host = await next
    this.fake.deliver = async (event, payload) => {
      await this.host.harness.behavior.emitThreadEvent(event as never, payload as never)
    }
    this.services = ['model', 'usage'].map((name) => this.host.harness.behavior.runService(name))
    this.helper?.sync()
    await this.advance(1_000)
  }

  /** The helper side of scenario steps, through the real routes. */
  helperPort(): HelperPort {
    return {
      presence: async (p) => {
        await this.helper?.presence(p)
      },
      quiet: async (until) => {
        await this.intent({ type: 'quiet', until })
      },
      presenting: async (on) => {
        await this.intent({ type: 'presenting', on })
      },
      intent: (intent) => this.intent(intent),
      viewport: async (v) => {
        await this.helper?.viewport(v)
      },
    }
  }

  clock(): Clock {
    return { now: () => Date.now(), sleep: (ms) => this.advance(ms, ms > 30_000 ? 250 : 50) }
  }

  /** Plays a scenario in virtual time; `afterStep` sees every step (capture hooks). */
  async play(scenario: Scenario, afterStep?: (step: Step) => Promise<void> | void): Promise<void> {
    await play(scenario, { bb: this.fake, helper: this.helperPort() }, this.clock(), {
      afterStep: async (step) => {
        await this.advance(0)
        await afterStep?.(step)
      },
    })
  }

  /** Disposes the plugin and returns elapsed virtual milliseconds. */
  async dispose(): Promise<number> {
    if (this.disposed) return 0
    this.disposed = true
    const started = Date.now()
    for (const service of this.services) service.controller.abort()
    const done = Promise.all(this.services.map((service) => service.done))
    // Abort budget: let virtual time run while the service winds down.
    let finished = false
    void done.then(() => {
      finished = true
    }, () => {
      finished = true
    })
    await flush()
    while (!finished && Date.now() - started < 5_000) {
      mock.timers.tick(50)
      await flush()
    }
    await this.host.harness.lifecycle.dispose()
    await flush()
    this.helper?.sync()
    if (!finished) throw new Error('plugin services still running 5 s after abort')
    await done
    return Date.now() - started
  }

  async close(): Promise<void> {
    try {
      await this.dispose()
    } finally {
      mock.timers.reset()
    }
  }
}
