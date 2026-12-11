// «Домовой» (Domovoy): bb plugin server — thin wiring only (SPEC §10.1, §10.2). Owned by WP-2 (plugin-server).
//
//   settings (src/settings.ts) + kv session ─┐
//   bb.sdk.subscribe + bb.events ───────────→ DomovoyModel (src/contract/seams.ts; impl src/model/) ─→ Bridge ─→ helper
//                                              patches ≤ 4 Hz, transients        token HTTP + WS /v1/stream
//   bb.background.service("model")   realtime subscription + sweeps (model.run)
//   bb.background.service("helper")  builds and supervises Domovoy.app (src/helper/)
//   bb.cli  `bb domovoy …`           (src/cli.ts)
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import type { BbPluginApi } from '@get-bb/plugin-sdk'
import { executeIntent } from './src/actions/intents.ts'
import { Bridge } from './src/bridge/http.ts'
import { createCli } from './src/cli.ts'
import type { ModelConfig, SessionInputs } from './src/contract/seams.ts'
import { CONTRACT } from './src/contract/v1.ts'
import { HelperBuildError, ToolchainMissingError, ensureHelperBuilt } from './src/helper/build.ts'
import { helperFiles, pluginRoot } from './src/helper/paths.ts'
import { HelperControl, initialHelperState, superviseHelper } from './src/helper/supervise.ts'
import { createModel } from './src/model/v1.ts'
import { DISPLAY_NAME, HELPER_NAME } from './src/shared/brand.ts'
import { DEFAULT_SETTINGS, langOf, sameHelperSettings, settingsDescriptors, toHelperSettings, type SettingsValues } from './src/settings.ts'

const SESSION_KEY = 'session'

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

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

function readSession(value: unknown): SessionInputs {
  const v = (value ?? {}) as Partial<SessionInputs>
  return {
    quietUntil: typeof v.quietUntil === 'string' ? v.quietUntil : null,
    presenting: v.presenting === true,
    pinned: v.pinned === true,
  }
}

export default async function plugin(bb: BbPluginApi) {
  const settings = bb.settings.define(settingsDescriptors)
  let current: SettingsValues = { ...DEFAULT_SETTINGS, ...(await settings.get()) }
  let session: SessionInputs = readSession(await bb.storage.kv.get(SESSION_KEY).catch(() => null))

  const getToken = async () => (await bb.sdk.plugins.token({ pluginId: bb.pluginId })).token
  const root = (() => {
    try {
      return pluginRoot(import.meta.dirname)
    } catch {
      return null
    }
  })()
  const version = (() => {
    try {
      return (JSON.parse(readFileSync(join(root ?? '.', 'package.json'), 'utf8')) as { version?: string }).version ?? '0.0.0'
    } catch {
      return '0.0.0'
    }
  })()

  const model = createModel({ sdk: bb.sdk, log: bb.log, config: modelConfig(current), session })
  model.connectEvents(bb.events)

  const helperState = initialHelperState()
  const control = new HelperControl()
  const filesDir = bb.storage.experimental_directory()
  const files = helperFiles(filesDir)

  const updateSession = async (patch: Partial<SessionInputs>): Promise<SessionInputs> => {
    session = { ...session, ...patch }
    await bb.storage.kv.set(SESSION_KEY, session)
    model.setSession(session)
    return session
  }

  const bridge = new Bridge({
    http: bb.http,
    model,
    getToken,
    executeIntent: (intent) => executeIntent(intent, { sdk: bb.sdk, model, updateSession }),
    pluginVersion: version,
    helperInfo: () => ({
      pid: helperState.pid,
      uptimeMs: helperState.startedAt === null || helperState.pid === null ? null : Date.now() - helperState.startedAt,
      contract: helperState.pid === null ? null : CONTRACT,
    }),
    log: bb.log,
  })
  bridge.register()

  // ---- model service: realtime subscription + sweeps
  bb.background.service('model', {
    async start(signal) {
      await model.run(signal)
    },
  })

  // ---- helper service: build + supervise the native app
  const nativePaths = () =>
    root === null ? null : { nativeDir: join(root, 'native'), cacheDir: files.cacheDir, version }
  let lastReportedError: string | null = null

  bb.background.service('helper', {
    async start(signal) {
      await superviseHelper({
        signal,
        state: helperState,
        control,
        isEnabled: async () => current.enabled,
        resolveCommand: async (force) => {
          const paths = nativePaths()
          if (paths === null) throw new Error(`native/Sources of ${HELPER_NAME} not found next to the plugin`)
          const build = await ensureHelperBuilt({ ...paths, force, signal, log: (line) => bb.log.info(line) })
          helperState.build = build
          if (!build.cached) bb.log.info(`${HELPER_NAME} built ${build.hash} in ${build.ms} ms`)
          return { command: build.executable, args: [] }
        },
        handshake: async () => ({
          // bind-gated: read inside the service, never in the factory
          baseUrl: `${bb.server.loopbackBaseUrl}/api/v1/plugins/${bb.pluginId}/http`,
          token: await getToken(),
          pluginId: bb.pluginId,
          contract: CONTRACT,
          lang: langOf(current),
          logLevel: current.debugLog ? 'debug' : 'info',
        }),
        pidFile: files.pidFile,
        log: (line) => bb.log.info(line),
        onRunning: () => {
          lastReportedError = null
        },
        onError: (error) => {
          const message = errorText(error)
          if (message === lastReportedError) return
          lastReportedError = message
          bb.log.warn(`${HELPER_NAME}: ${message}`)
          if (error instanceof ToolchainMissingError) {
            bb.status.needsConfiguration('Нужны Command Line Tools: xcode-select --install')
          } else if (error instanceof HelperBuildError) {
            bb.status.needsConfiguration(`Сборка не удалась — журнал: ${error.logPath ?? 'нет'}`)
          }
        },
      })
    },
  })

  settings.onChange((next, prev) => {
    current = { ...DEFAULT_SETTINGS, ...next }
    const before = toHelperSettings({ ...DEFAULT_SETTINGS, ...prev })
    const after = toHelperSettings(current)
    model.configure(modelConfig(current))
    if (!sameHelperSettings(before, after)) bb.log.debug(`${DISPLAY_NAME}: helper settings changed`)
    if (next.enabled !== prev.enabled) control.request('settings')
  })

  // ---- CLI
  bb.cli.register(
    createCli({
      helperState,
      control,
      counters: () => model.counters(),
      bridgeStats: () => bridge.stats(),
      snapshot: async () => {
        await Promise.race([model.ready, new Promise((resolve) => setTimeout(resolve, 5_000).unref?.())])
        return model.snapshot()
      },
      helperEnabled: () => current.enabled,
      nativePaths,
      tokenAvailable: async () => (await getToken()).length > 0,
      bbVersion: async () => (await bb.sdk.system.version()).currentVersion,
      setSession: updateSession,
      session: () => session,
    }),
  )

  bb.onDispose(() => {
    bridge.dispose()
    model.dispose()
  })
}
