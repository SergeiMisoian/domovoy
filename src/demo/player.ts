// Plays a demo scenario (src/demo/scenario.ts). Owned by WP-7 (tests/QA).
//
// - `play()` runs the steps of a scenario against a StepContext on any clock: real time (live demo) or virtual time
//   (tests and the recorder advance node's mock timers).
// - `createDemo()` builds what `bb domovoy demo <name>` needs (SPEC §10.10): the REAL model (`createModel`, the same
//   code as production) running on a FakeBb, so the helper shows scripted families, requests and transients without
//   touching a real thread. The server swaps it in with `SwitchableModel` (src/demo/switch.ts) and routes intents to
//   `demo.sdk` while it runs.
import { randomUUID } from 'node:crypto'
import type { CreateModel, DomovoyModel, Logger, ModelConfig, SessionInputs, Sdk } from '../contract/seams.ts'
import type { Intent, IntentResult, Presence, Viewport } from '../contract/v1.ts'
import { FakeBb } from './fake-bb.ts'
import { toMeters } from '../usage/meters.ts'
import { findScenario, type HelperPort, type Scenario, type Step, type StepContext } from './scenario.ts'

export interface Clock {
  now(): number
  /** Waits `ms` of scenario time. */
  sleep(ms: number): Promise<void>
}

/** Real time, optionally faster (`speed` 2 = twice as fast). Never used by tests. */
export function realClock(speed = 1, signal?: AbortSignal): Clock {
  return {
    now: () => Date.now(),
    sleep: (ms) =>
      new Promise<void>((resolve) => {
        if (ms <= 0 || signal?.aborted) return resolve()
        const timer = setTimeout(() => {
          signal?.removeEventListener('abort', onAbort)
          resolve()
        }, ms / Math.max(0.1, speed))
        const onAbort = () => {
          clearTimeout(timer)
          resolve()
        }
        signal?.addEventListener('abort', onAbort, { once: true })
      }),
  }
}

export interface PlayHooks {
  signal?: AbortSignal
  /** After every step (the recorder captures here). */
  afterStep?(step: Step, index: number): Promise<void> | void
  log?(line: string): void
}

/** Runs the steps in order at their scenario times, then the tail. */
export async function play(scenario: Scenario, ctx: StepContext, clock: Clock, hooks: PlayHooks = {}): Promise<void> {
  let elapsed = 0
  for (const [index, step] of scenario.steps.entries()) {
    if (step.at > elapsed) {
      await clock.sleep(step.at - elapsed)
      elapsed = step.at
    }
    if (hooks.signal?.aborted) return
    hooks.log?.(`demo ${scenario.name} +${Math.round(step.at / 1000)} s: ${step.label}`)
    await step.run(ctx)
    await hooks.afterStep?.(step, index)
  }
  if (!hooks.signal?.aborted) await clock.sleep(scenario.tail)
}

/** quiet `1h` / `morning` (09:00 local next morning) / `off` → the session's `quietUntil`. */
export function quietUntil(until: '1h' | 'morning' | 'off', now = Date.now()): string | null {
  if (until === 'off') return null
  if (until === '1h') return new Date(now + 3_600_000).toISOString()
  const morning = new Date(now)
  morning.setHours(9, 0, 0, 0)
  if (morning.getTime() <= now) morning.setDate(morning.getDate() + 1)
  return morning.toISOString()
}

export function presence(p: { away?: boolean; bbFrontmost?: boolean }): Presence {
  return { type: 'presence', away: p.away ?? false, bbFrontmost: p.bbFrontmost ?? false, fullscreen: null, reduceMotion: false }
}

export interface DemoDeps {
  createModel: CreateModel
  log: Logger
  config: ModelConfig
  session: SessionInputs
  currentSession?(): SessionInputs
  /** Optional intent path for steps that act like the user (answers); without it they are skipped. */
  executeIntent?(intent: Intent, sdk: Sdk): Promise<IntentResult>
  /** Scenario time speed-up (default 1 = real time). */
  speed?: number
}

export interface Demo {
  refreshSession(): void
  setLivePresence(value: Presence): void
  scenario: Scenario
  fake: FakeBb
  /** The real model on the fake bb; swap it in with SwitchableModel.switchTo(demo.model, demo.sdk). */
  model: DomovoyModel
  /** Where intents go while the demo runs (never the real bb). */
  sdk: Sdk
  /** Starts the model and plays the scenario; resolves when `signal` aborts (the final state stays on screen). */
  run(signal: AbortSignal): Promise<void>
}

export function createDemo(name: string, deps: DemoDeps): Demo | null {
  const scenario = findScenario(name)
  if (scenario === undefined) return null
  const fake = new FakeBb({ demoId: randomUUID() })
  scenario.seed?.(fake)
  const model = deps.createModel({ sdk: fake.sdk, log: deps.log, config: deps.config, session: deps.session })
  model.connectEvents(fake.events)
  let scriptedQuiet: string | null = null
  let scriptedPresenting = false
  const refreshSession = () => {
    const current = deps.currentSession?.() ?? deps.session
    model.setSession({
      ...current, quietUntil: current.quietUntil ?? scriptedQuiet, presenting: current.presenting || scriptedPresenting,
    })
  }
  let live = presence({})
  let scripted: Parameters<HelperPort['presence']>[0] = {}
  const setLivePresence = (value: Presence) => {
    live = value
    model.setPresence({ ...live, away: live.away || !!scripted.away, bbFrontmost: scripted.bbFrontmost ?? live.bbFrontmost })
  }
  const helper: HelperPort = {
    presence: async (p) => {
      scripted = p
      setLivePresence(live)
    },
    quiet: async (until) => {
      scriptedQuiet = quietUntil(until)
      refreshSession()
    },
    presenting: async (on) => {
      scriptedPresenting = on
      refreshSession()
    },
    intent: async (intent) => {
      const action = 'requestId' in intent ? { ...intent, requestId: fake.interactionId(intent.requestId) } : intent
      return deps.executeIntent?.(action, fake.sdk) ?? null
    },
    viewport: async (viewport: Viewport) => model.setViewport(viewport),
  }
  return {
    scenario,
    refreshSession,
    setLivePresence,
    fake,
    model,
    sdk: fake.sdk,
    async run(signal) {
      const local = new AbortController()
      const lifetime = AbortSignal.any([signal, local.signal])
      const running = model.run(lifetime).catch(() => deps.log.warn('demo model stopped')).finally(() => local.abort())
      const ended = new Promise<void>((resolve) => {
        if (lifetime.aborted) resolve()
        else lifetime.addEventListener('abort', () => resolve(), { once: true })
      })
      let previous: FakeBb['usage'] | undefined
      try {
        await Promise.race([model.ready, ended])
        await play(scenario, { bb: fake, helper }, realClock(deps.speed ?? 1, lifetime), {
          signal: lifetime, log: (line) => deps.log.info(line),
          afterStep() {
            if (!deps.config.meters || previous === fake.usage) return
            previous = fake.usage
            const providers = previous?.map(({ providerId, displayName, windows }) => ({
              providerId, displayName, usage: { status: 'ok', windows, observedAt: Date.now() },
            }))
            model.setUsage?.(providers ? toMeters({ machines: [{ providers }] }) : null)
          },
        })
        await ended
      } finally {
        local.abort()
        await running
        model.dispose()
      }
    },
  }
}
