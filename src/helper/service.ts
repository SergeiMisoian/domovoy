// The `helper` background service body (SPEC §10.9): preflight + async build (hash cache, saved log) → spawn with the
// stdin handshake → supervise. Builds run only here, never in the factory or a CLI handler. Owned by WP-2.
import { join } from 'node:path'
import type { Logger } from '../contract/seams.ts'
import type { Handshake } from '../contract/v1.ts'
import { HELPER_NAME } from '../shared/brand.ts'
import { HelperBuildError, ToolchainMissingError, ensureHelperBuilt, type BuildOptions, type BuildResult } from './build.ts'
import { parseHelperLine, type HelperLine } from './logs.ts'
import { superviseHelper, type HelperControl, type HelperState } from './supervise.ts'

export interface NativePaths {
  nativeDir: string
  cacheDir: string
  version: string
}

export function nativePathsOf(root: string | null, cacheDir: string, version: string): NativePaths | null {
  return root === null ? null : { nativeDir: join(root, 'native'), cacheDir, version }
}

export interface HelperServiceDeps {
  state: HelperState
  control: HelperControl
  paths: NativePaths | null
  pidFile: string
  isEnabled(): boolean
  handshake(): Promise<Handshake>
  /** Supervisor and build lines (`[domovoy] helper: …`). */
  log: Logger
  /** Parsed helper output (`[domovoy:helper] …`). */
  helperLine(line: HelperLine): void
  /** Swift toolchain missing or too old → bb.status.needsConfiguration (RU copy `cli.clt`). */
  onToolchainMissing(error: ToolchainMissingError): void
  /** The build step (tests inject a fake; production compiles with swiftc). */
  build?(opts: BuildOptions): Promise<BuildResult>
  stopGraceMs?: number
}

export async function runHelperService(signal: AbortSignal, deps: HelperServiceDeps): Promise<void> {
  let lastReported: string | null = null
  await superviseHelper({
    signal,
    state: deps.state,
    control: deps.control,
    isEnabled: async () => deps.isEnabled(),
    resolveCommand: async (force) => {
      const paths = deps.paths
      if (paths === null) throw new Error(`native/Sources of ${HELPER_NAME} not found next to the plugin`)
      const build = await (deps.build ?? ensureHelperBuilt)({ ...paths, force, signal, log: (line) => deps.log.info(line) })
      deps.state.build = build
      deps.state.buildFailure = null
      if (!build.cached) deps.log.info(`built ${build.hash} in ${build.ms} ms (log ${build.logPath})`)
      return { command: build.executable, args: [] }
    },
    handshake: deps.handshake,
    pidFile: deps.pidFile,
    log: (line) => deps.log.info(line),
    onLine: (_stream, line) => deps.helperLine(parseHelperLine(line)),
    onRunning: () => {
      lastReported = null
    },
    onError: (error) => {
      const message = error instanceof Error ? error.message : String(error)
      if (error instanceof HelperBuildError) {
        deps.state.buildFailure = { message, logPath: error.logPath, tail: [...error.tail], at: Date.now() }
      }
      if (message === lastReported) return
      lastReported = message
      if (error instanceof ToolchainMissingError) {
        deps.log.error(message)
        deps.onToolchainMissing(error)
      } else if (error instanceof HelperBuildError) {
        deps.log.error(`${message}; log ${error.logPath ?? '—'}${error.tail.length > 0 ? `\n${error.tail.join('\n')}` : ''}`)
      } else {
        deps.log.warn(message)
      }
    },
    ...(deps.stopGraceMs === undefined ? {} : { stopGraceMs: deps.stopGraceMs }),
  })
}
