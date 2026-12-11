// bb plugin server for the native notch companion.
//
//   settings (src/settings.ts) ─┐
//   bb.sdk.subscribe + bb.events ─→ NotchModel (src/model.ts) ─→ Bridge (src/bridge.ts) ─→ helper app
//   bb.background.service("model")   sweeps + realtime         token HTTP + /events WS
//   bb.background.service("helper") builds/supervises the Swift helper (src/helper.ts)
//   bb.cli  `bb <CLI_NAME> …`          (src/cli.ts)
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import type { BbPluginApi } from '@get-bb/plugin-sdk'
import { DISPLAY_NAME, HELPER_NAME } from './src/brand.ts'
import { Bridge } from './src/bridge.ts'
import { createCli } from './src/cli.ts'
import { PROTOCOL_VERSION } from './src/contract.ts'
import {
  HelperBuildError,
  HelperControl,
  ToolchainMissingError,
  ensureHelperBuilt,
  initialHelperState,
  pluginRoot,
  superviseHelper,
} from './src/helper.ts'
import type { Lang } from './src/i18n.ts'
import { NotchModel, errorText } from './src/model.ts'
import { sameClientSettings, settingsDescriptors, toClientSettings, type SettingsValues } from './src/settings.ts'

export default async function plugin(bb: BbPluginApi) {
  const settings = bb.settings.define(settingsDescriptors)
  let current: SettingsValues = await settings.get()

  const getToken = async () => (await bb.sdk.plugins.token({ pluginId: bb.pluginId })).token

  const model = new NotchModel({
    sdk: bb.sdk,
    log: bb.log,
    config: () => ({ lang: (current.language === 'en' ? 'en' : 'ru') as Lang, idleWindowHours: current.idleWindowHours }),
  })

  const bridge = new Bridge({
    http: bb.http,
    model,
    getToken,
    clientSettings: async () => toClientSettings(current),
    commandDeps: {
      sdk: bb.sdk,
      setSettings: async (values) => {
        await settings.experimental_set(values)
      },
      onPong: () => undefined,
      touched: (threadId) => model.requestRows([threadId]),
    },
    log: bb.log,
  })
  bridge.register()

  // ---- lifecycle events (fire-and-forget; the realtime feed and sweeps cover gaps)
  bb.events.on('interaction.pending', ({ thread, interaction }) => model.onInteractionPending(thread, interaction))
  bb.events.on('thread.idle', ({ thread, lastAssistantText }) => model.onThreadIdle(thread, lastAssistantText))
  bb.events.on('thread.failed', ({ thread, error }) => model.onThreadFailed(thread, error))
  bb.events.on('thread.created', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('thread.active', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('thread.archived', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('thread.unarchived', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('thread.deleted', ({ thread }) => model.onThreadDeleted(thread.id))
  bb.events.on('experimental_thread.read', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('experimental_thread.parentChanged', ({ thread }) => model.onThreadTouched(thread))
  bb.events.on('experimental_thread.events', ({ thread }) => model.onThreadEvents(thread.id))
  bb.events.on('experimental_thread.settled', (event) => {
    // completed/failed/archived/deleted arrive through their own events; a cancelled turn does not.
    if (event.outcome === 'cancelled') model.onThreadTouched(event.thread)
  })

  // ---- model service: realtime subscription + sweeps
  bb.background.service('model', {
    async start(signal) {
      const unsubscribe: Array<() => void> = []
      try {
        unsubscribe.push(
          bb.sdk.subscribe({ event: 'thread:changed', callback: (message) => model.handleThreadChanged(message) }),
          bb.sdk.subscribe({ event: 'realtime:connection', callback: (message) => model.handleConnection(message) }),
        )
      } catch (error) {
        bb.log.warn(`realtime subscription unavailable, relying on events and sweeps: ${errorText(error)}`)
      }
      try {
        await model.start(signal)
      } finally {
        for (const off of unsubscribe) off()
      }
    },
  })

  // ---- helper service: build + supervise the native app
  const helperState = initialHelperState()
  const control = new HelperControl()
  const filesDir = bb.storage.experimental_directory()
  let lastReportedError: string | null = null

  const nativePaths = () => {
    try {
      const root = pluginRoot(import.meta.dirname)
      const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')) as { version?: string }
      return { nativeDir: join(root, 'native'), cacheDir: join(filesDir, 'native'), version: pkg.version ?? '0.0.0' }
    } catch {
      return null
    }
  }

  bb.background.service('helper', {
    async start(signal) {
      await superviseHelper({
        signal,
        state: helperState,
        control,
        isEnabled: async () => current.helperEnabled,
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
          protocol: PROTOCOL_VERSION,
        }),
        pidFile: join(filesDir, 'helper.pid'),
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
            bb.status.needsConfiguration(
              `${DISPLAY_NAME}: нужен Swift — установите Xcode Command Line Tools (xcode-select --install), затем bb notchwip rebuild`,
            )
          } else if (error instanceof HelperBuildError) {
            bb.status.needsConfiguration(
              `${DISPLAY_NAME}: сборка ${HELPER_NAME} не удалась — ${message}. Журнал: ${error.logPath ?? 'нет'}; проверка: bb notchwip doctor`,
            )
          }
        },
      })
    },
  })

  settings.onChange((next, prev) => {
    current = next
    const before = toClientSettings(prev)
    const after = toClientSettings(next)
    if (!sameClientSettings(before, after)) bridge.pushSettings(after)
    if (next.language !== prev.language || next.idleWindowHours !== prev.idleWindowHours) model.settingsChanged()
    if (next.helperEnabled !== prev.helperEnabled) control.request('settings')
  })

  // ---- CLI
  bb.cli.register(
    createCli({
      helperState,
      control,
      modelStats: () => model.stats(),
      bridgeStats: () => bridge.stats(),
      counts: () => model.currentCounts,
      snapshot: async () => {
        await Promise.race([model.ready, new Promise((resolve) => setTimeout(resolve, 5_000).unref?.())])
        return model.snapshot(toClientSettings(current))
      },
      helperEnabled: () => current.helperEnabled,
      nativePaths,
      tokenAvailable: async () => (await getToken()).length > 0,
      bbVersion: async () => (await bb.sdk.system.version()).currentVersion,
    }),
  )

  bb.onDispose(() => {
    bridge.dispose()
    model.dispose()
  })
}
