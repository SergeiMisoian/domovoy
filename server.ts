// «Домовой» (Domovoy): bb plugin server — thin wiring only (SPEC §10.1, §10.2). Owned by WP-2 (plugin-server).
//
//   settings (src/settings.ts) + kv session (src/actions/session.ts) ─┐
//   bb.sdk.subscribe + bb.events ──────────→ DomovoyModel (seam src/contract/seams.ts; impl src/model/, WP-1)
//   provider-usage-local (src/usage/) ─────→   │ patches, transients            ▲ viewport, presence
//                                              ▼                                │
//                                         Bridge (src/bridge/: token routes + WS /v1/stream, ≤ 4 Hz) ⇄ helper
//                                              │ POST /v1/intent
//                                              ▼
//                                         IntentExecutor (src/actions/) → bb.sdk.threads.*  (+ 8 s undo ledger)
//   services: "model" (realtime + sweeps) · "usage" (meters poll) · "helper" (build + supervise Domovoy.app)
//   bb.cli  `bb domovoy …` (src/cli.ts)
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import type { BbPluginApi } from '@get-bb/plugin-sdk'
import { IntentExecutor } from './src/actions/intents.ts'
import { RequestMemory } from './src/actions/requests.ts'
import { SessionStore } from './src/actions/session.ts'
import { UndoLedger } from './src/actions/undo.ts'
import { demoWiring } from './src/demo/wiring.ts'
import { Bridge } from './src/bridge/http.ts'
import { HandTasks } from './src/hand/tasks.ts'
import { conversation } from './src/bridge/conversation.ts'
import { cliText, createCli, type DemoControl } from './src/cli.ts'
import type { CreateModel, DomovoyModel, Logger, ModelConfig, SessionInputs } from './src/contract/seams.ts'
import { CONTRACT, type Intent, type IntentResult } from './src/contract/v1.ts'
import type { BuildOptions, BuildResult } from './src/helper/build.ts'
import { PluginLog, pluginLogPath, tailHelperLines } from './src/helper/logs.ts'
import { helperFiles, pluginRoot } from './src/helper/paths.ts'
import { nativePathsOf, runHelperService } from './src/helper/service.ts'
import { HelperControl, initialHelperState } from './src/helper/supervise.ts'
import { createModel } from './src/model/v1.ts'
import {
  DEFAULT_SETTINGS,
  hotkeyProblem,
  langOf,
  normalizeChord,
  settingsDescriptors,
  toHelperSettings,
  type SettingsValues,
} from './src/settings.ts'
import { UsageMeters } from './src/usage/meters.ts'

/** What a demo needs from the plugin to run the real model on a scripted fake bb (`bb domovoy demo`, WP-7). */
export interface DemoContext {
  createModel: CreateModel
  log: Logger
  config(): ModelConfig
  session(): SessionInputs
}

export interface DemoRuntime extends DemoControl {
  refreshSession(): void
  execute(intent: Intent): Promise<IntentResult> | undefined
  readonly requests: RequestMemory | null
}

export interface DemoWiring {
  wrap(primary: DomovoyModel): DomovoyModel
  control(model: DomovoyModel, ctx: DemoContext): DemoRuntime
}

export interface DomovoyPluginOptions {
  /** The model factory behind the seam (tests inject a stub; production uses WP-1's createModel). */
  createModel?: CreateModel
  /** `bb domovoy demo` (WP-7). */
  demo?: DemoWiring
  /** The helper build step (tests inject a fake; production compiles native/Sources with swiftc). */
  buildHelper?(opts: BuildOptions): Promise<BuildResult>
}

/** The CLI waits at most this long for the first sweep (every handler answers within 2 s, P0-22). */
const CLI_READY_WAIT_MS = 1_500

function modelConfig(v: SettingsValues): ModelConfig {
  const helper = toHelperSettings(v)
  return {
    lang: langOf(v),
    signals: helper.signals,
    children: (['blockers', 'blockersFailures', 'none'] as const).find((c) => c === v.children) ?? 'blockers',
    doneDecayMin: v.doneDecayMin,
    stallMinutes: v.stallMinutes,
    meters: v.meters,
    helper,
  }
}

function readVersion(root: string | null): string {
  try {
    return (JSON.parse(readFileSync(join(root ?? '.', 'package.json'), 'utf8')) as { version?: string }).version ?? '0.0.0'
  } catch {
    return '0.0.0'
  }
}

export function createDomovoyPlugin(options: DomovoyPluginOptions = {}) {
  return async function plugin(bb: BbPluginApi): Promise<void> {
    const makeModel = options.createModel ?? createModel
    const settings = bb.settings.define(settingsDescriptors)
    let current: SettingsValues = { ...DEFAULT_SETTINGS, ...(await settings.get()) }
    const logs = new PluginLog(bb.log, () => current.debugLog)
    const log = {
      model: logs.area('model'),
      bridge: logs.area('bridge'),
      actions: logs.area('actions'),
      helper: logs.area('helper'),
      usage: logs.area('usage'),
    }

    const root = (() => {
      try {
        return pluginRoot(import.meta.dirname)
      } catch {
        return null
      }
    })()
    const version = readVersion(root)
    const getToken = async () => (await bb.sdk.plugins.token({ pluginId: bb.pluginId })).token

    // ---- runtime state (kv) + model
    const session = new SessionStore(bb.storage.kv)
    await session.load()
    const primary = makeModel({ sdk: bb.sdk, log: log.model, config: modelConfig(current), session: session.get() })
    const model = options.demo?.wrap(primary) ?? primary
    model.connectEvents(bb.events)

    // ---- meters (to the model: snapshot.usage + the fuel line), intents, bridge
    const usage = new UsageMeters({ sdk: bb.sdk, log: log.usage, enabled: current.meters })
    usage.onChange((meters) => primary.setUsage?.(meters))
    bb.events.on('turn.failed', (event) => {
      if (event.rateLimits !== null) usage.onRateLimit()
    })
    const requests = new RequestMemory()
    const undo = new UndoLedger()
    const demo = options.demo?.control(model, {
      createModel: makeModel,
      log: logs.area('demo'),
      config: () => modelConfig(current),
      session: () => session.get(),
    }) ?? null
    session.onChange((next) => {
      primary.setSession(next)
      demo?.refreshSession()
    })
    const intents = new IntentExecutor({
      sdk: bb.sdk, model: primary, requests, undo, session, log: log.actions,
      setHotkey: async (chord) => {
        const problem = hotkeyProblem(chord)
        if (problem !== null) return problem
        await settings.experimental_set({ hotkey: normalizeChord(chord) })
        return null
      },
    })

    const helperState = initialHelperState()
    const control = new HelperControl()
    const filesDir = bb.storage.experimental_directory()
    const files = helperFiles(filesDir)

    const interactive = (): boolean => {
      const { sockets, presence } = bridge.stats()
      return current.enabled && sockets > 0 && !presence?.away && !session.get().presenting && !demo?.current()
    }
    const bridge: Bridge = new Bridge({
      hand: new HandTasks(bb.sdk, interactive, primary.budget),
      conversation: conversation(bb.sdk, primary.budget, interactive),
      http: bb.http,
      model,
      getToken,
      executeIntent: async (intent) => {
        const simulated = demo?.execute(intent)
        if (simulated) return simulated
        if (intent.type === 'reply' && !interactive()) return { ok: false, code: 'offline' }
        return intents.execute(intent)
      },
      pluginVersion: version,
      helperInfo: () => ({
        pid: helperState.pid,
        uptimeMs: helperState.pid === null || helperState.startedAt === null ? null : Date.now() - helperState.startedAt,
      }),
      requests: { observe: (message) => (demo?.requests ?? requests).observe(message) },
      helperLog: (line) => logs.helper(line),
      onViewport: (viewport) => usage.setPanelOpen(viewport.surface === 'panel' || viewport.surface === 'card'),
      log: log.bridge,
    })
    bridge.register()
    bridge.watchHand(bb.events)

    // ---- services (each resolves within bb's 5 s abort budget)
    bb.background.service('model', {
      async start(signal) {
        await model.run(signal)
      },
    })
    bb.background.service('usage', {
      async start(signal) {
        await usage.run(signal)
      },
    })
    const paths = () => nativePathsOf(root, files.cacheDir, version)
    bb.background.service('helper', {
      async start(signal) {
        await runHelperService(signal, {
          state: helperState,
          control,
          paths: paths(),
          pidFile: files.pidFile,
          isEnabled: () => current.enabled,
          handshake: async () => {
            const token = await getToken()
            logs.setSecrets([token])
            return {
              // bind-gated: read inside the service, never in the factory
              baseUrl: `${bb.server.loopbackBaseUrl}/api/v1/plugins/${bb.pluginId}/http`,
              token,
              pluginId: bb.pluginId,
              contract: CONTRACT,
              lang: langOf(current),
              logLevel: current.debugLog ? 'debug' : 'info',
            }
          },
          log: log.helper,
          helperLine: (line) => logs.helper(line),
          onToolchainMissing: () => bb.status.needsConfiguration(cliText('ru', 'cli.clt')),
          ...(options.buildHelper === undefined ? {} : { build: options.buildHelper }),
        })
      },
    })

    // ---- settings (§10.11): the model re-derives and sends a `state` op; enabled=false stops the helper (the
    //      service stays up for the CLI); the helper reads language / sound / volume / hotkey from that state op.
    settings.onChange((next, prev) => {
      current = { ...DEFAULT_SETTINGS, ...next }
      model.configure(modelConfig(current))
      usage.setEnabled(current.meters)
      if (next.enabled !== prev.enabled) {
        if (!current.enabled) bridge.bye('disabled')
        control.request('settings')
      }
    })

    // ---- CLI
    bb.cli.register(
      createCli({
        lang: () => langOf(current),
        helperState,
        control,
        helperEnabled: () => current.enabled,
        counters: () => model.counters(),
        bridgeStats: () => bridge.stats(),
        usageStatus: () => usage.status(),
        snapshot: async () => {
          await Promise.race([model.ready, new Promise((resolve) => setTimeout(resolve, CLI_READY_WAIT_MS).unref?.())])
          return bridge.snapshot()
        },
        session,
        nativePaths: paths,
        tokenAvailable: async () => (await getToken()).length > 0,
        bbVersion: async () => (await bb.sdk.system.version()).currentVersion,
        plugins: async () => (await bb.sdk.plugins.list()).plugins.map((p) => ({ id: p.id, enabled: p.enabled })),
        helperLines: async (n) => {
          const fromLog = await tailHelperLines(pluginLogPath(filesDir), n)
          return fromLog !== null && fromLog.length > 0 ? fromLog : logs.recent(n)
        },
        demo,
      }),
    )

    bb.onDispose(() => {
      bridge.dispose()
      demo?.stop()
      intents.dispose()
      session.dispose()
      undo.clear()
      model.dispose()
    })
  }
}

export default createDomovoyPlugin({ demo: demoWiring })
