// Native helper lifecycle: compile native/Sources/*.swift once per source hash into an
// ad-hoc signed LSUIElement .app, spawn it with a stdin handshake, supervise it with
// backoff, and stop it cleanly (stdin EOF + SIGTERM, SIGKILL after a grace period).
// Build errors are kept (log file + memo) and never crash the server.
import { execFile, spawn, type ChildProcess } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync } from 'node:fs'
import { mkdir, readFile, readdir, rename, rm, writeFile } from 'node:fs/promises'
import { dirname, join, relative } from 'node:path'
import { HELPER_BUNDLE_ID, HELPER_NAME, DISPLAY_NAME } from './brand.ts'

export const SWIFT_TARGET = 'arm64-apple-macos14.0'
export const MIN_MACOS = '14.0'
const BUILD_TIMEOUT_MS = 180_000
const LOG_LINES_PER_MINUTE = 120

export class ToolchainMissingError extends Error {
  name = 'ToolchainMissingError'
}

export class HelperBuildError extends Error {
  name = 'HelperBuildError'
  readonly hash: string
  readonly logPath: string | null
  constructor(message: string, hash: string, logPath: string | null) {
    super(message)
    this.hash = hash
    this.logPath = logPath
  }
}

interface RunResult {
  stdout: string
  stderr: string
}

function run(
  command: string,
  args: readonly string[],
  options: { signal?: AbortSignal | undefined; timeoutMs?: number; cwd?: string } = {},
): Promise<RunResult> {
  return new Promise((resolve, reject) => {
    execFile(
      command,
      args,
      {
        signal: options.signal,
        timeout: options.timeoutMs ?? 60_000,
        maxBuffer: 16 * 1024 * 1024,
        cwd: options.cwd,
      },
      (error, stdout, stderr) => {
        if (error) {
          Object.assign(error, { stdout: String(stdout), stderr: String(stderr) })
          reject(error)
        } else {
          resolve({ stdout: String(stdout), stderr: String(stderr) })
        }
      },
    )
  })
}

/** Walks up from `fromDir` to the plugin root (works for server.ts and dist/server.js). */
export function pluginRoot(fromDir: string): string {
  let dir = fromDir
  for (let i = 0; i < 8; i += 1) {
    if (existsSync(join(dir, 'package.json')) && existsSync(join(dir, 'native', 'Sources'))) return dir
    const parent = dirname(dir)
    if (parent === dir) break
    dir = parent
  }
  throw new Error(`native/Sources not found above ${fromDir}`)
}

let compilerIdentityMemo: Promise<string> | null = null

/** `xcrun swiftc --version`, memoized per process (a failure is not memoized). */
export function compilerIdentity(signal?: AbortSignal): Promise<string> {
  if (compilerIdentityMemo === null) {
    compilerIdentityMemo = run('xcrun', ['swiftc', '--version'], { signal, timeoutMs: 30_000 })
      .then(({ stdout, stderr }) => (stdout || stderr).trim())
      .catch((error: unknown) => {
        compilerIdentityMemo = null
        const detail = (error as { stderr?: string }).stderr?.trim() || (error as Error).message
        throw new ToolchainMissingError(
          `Swift toolchain not available (${detail.split('\n')[0]}). Install Xcode Command Line Tools: xcode-select --install`,
        )
      })
  }
  return compilerIdentityMemo
}

async function listFiles(root: string, dir = root): Promise<string[]> {
  const entries = await readdir(dir, { withFileTypes: true })
  const files: string[] = []
  for (const entry of entries.sort((a, b) => a.name.localeCompare(b.name))) {
    if (entry.name.startsWith('.')) continue
    const full = join(dir, entry.name)
    if (entry.isDirectory()) files.push(...(await listFiles(root, full)))
    else files.push(relative(root, full))
  }
  return files
}

/** The Swift files that make up the helper. */
export async function swiftSources(nativeDir: string): Promise<string[]> {
  const sourcesDir = join(nativeDir, 'Sources')
  return (await listFiles(sourcesDir)).filter((file) => file.endsWith('.swift')).map((file) => join(sourcesDir, file))
}

/** Stable hash of native/Sources, the compiler identity, and the bundle metadata. */
export async function sourceHash(nativeDir: string, compilerVersion: string, plist: string): Promise<string> {
  const sourcesDir = join(nativeDir, 'Sources')
  const hash = createHash('sha256').update(compilerVersion).update('\0').update(plist).update('\0').update(SWIFT_TARGET)
  for (const file of await listFiles(sourcesDir)) {
    hash.update(file).update('\0').update(await readFile(join(sourcesDir, file))).update('\0')
  }
  return hash.digest('hex').slice(0, 16)
}

function xml(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

export function infoPlist(version: string): string {
  const entries: Array<[string, string]> = [
    ['CFBundleIdentifier', HELPER_BUNDLE_ID],
    ['CFBundleName', HELPER_NAME],
    ['CFBundleDisplayName', DISPLAY_NAME],
    ['CFBundleExecutable', HELPER_NAME],
    ['CFBundlePackageType', 'APPL'],
    ['CFBundleShortVersionString', version],
    ['CFBundleVersion', version],
    ['LSMinimumSystemVersion', MIN_MACOS],
    // Placeholders for the planned voice feature; macOS shows them in the permission prompts.
    ['NSMicrophoneUsageDescription', `${DISPLAY_NAME} listens only while you hold the voice shortcut.`],
    ['NSSpeechRecognitionUsageDescription', `${DISPLAY_NAME} turns your voice replies into text for your agents.`],
  ]
  const body = entries.map(([key, value]) => `<key>${key}</key><string>${xml(value)}</string>`).join('\n')
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
${body}
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
`
}

export interface BuildResult {
  appPath: string
  executable: string
  hash: string
  cached: boolean
  ms: number
  logPath: string
}

const failedBuilds = new Map<string, HelperBuildError>()

export interface BuildOptions {
  nativeDir: string
  cacheDir: string
  version: string
  log: (line: string) => void
  signal?: AbortSignal
  /** Rebuild even when a build (or a failed build) exists for this hash. */
  force?: boolean
}

/** Where the bundle for a hash lives. */
export function bundlePaths(cacheDir: string, hash: string): { appPath: string; executable: string } {
  const appPath = join(cacheDir, hash, `${HELPER_NAME}.app`)
  return { appPath, executable: join(appPath, 'Contents', 'MacOS', HELPER_NAME) }
}

/** Current hash and whether a built bundle exists for it (no compiling). */
export async function inspectBuild(opts: Pick<BuildOptions, 'nativeDir' | 'cacheDir' | 'version' | 'signal'>): Promise<{
  hash: string
  built: boolean
  appPath: string
  executable: string
  sources: number
}> {
  const compiler = await compilerIdentity(opts.signal)
  const hash = await sourceHash(opts.nativeDir, compiler, infoPlist(opts.version))
  const paths = bundlePaths(opts.cacheDir, hash)
  return { hash, built: existsSync(paths.executable), ...paths, sources: (await swiftSources(opts.nativeDir)).length }
}

/**
 * Compiles native/Sources/*.swift into <cacheDir>/<hash>/<HELPER_NAME>.app with
 * `xcrun swiftc -O -parse-as-library`, ad-hoc signs it, and publishes it atomically.
 * A matching hash skips the compile; a hash that failed before fails fast unless forced.
 * Every compile writes <cacheDir>/build.log.
 */
export async function ensureHelperBuilt(opts: BuildOptions): Promise<BuildResult> {
  const started = Date.now()
  const compiler = await compilerIdentity(opts.signal)
  const plist = infoPlist(opts.version)
  const hash = await sourceHash(opts.nativeDir, compiler, plist)
  const finalDir = join(opts.cacheDir, hash)
  const { appPath, executable } = bundlePaths(opts.cacheDir, hash)
  const logPath = join(opts.cacheDir, 'build.log')
  if (!opts.force) {
    if (existsSync(executable)) return { appPath, executable, hash, cached: true, ms: Date.now() - started, logPath }
    const failed = failedBuilds.get(hash)
    if (failed !== undefined) throw failed
  }
  failedBuilds.delete(hash)
  await mkdir(opts.cacheDir, { recursive: true })
  const tmpDir = join(opts.cacheDir, `.tmp-${hash}-${process.pid}-${Date.now()}`)
  const tmpApp = join(tmpDir, `${HELPER_NAME}.app`)
  const tmpExecutable = join(tmpApp, 'Contents', 'MacOS', HELPER_NAME)
  await mkdir(dirname(tmpExecutable), { recursive: true })
  const sources = await swiftSources(opts.nativeDir)
  const args = ['swiftc', '-O', '-parse-as-library', '-target', SWIFT_TARGET, '-o', tmpExecutable, ...sources]
  const logLines = [`# ${new Date().toISOString()} build ${hash}`, `# ${compiler.split('\n')[0]}`, `$ xcrun ${args.join(' ')}`]
  try {
    if (sources.length === 0) throw new HelperBuildError('no Swift sources in native/Sources', hash, null)
    opts.log(`compiling ${sources.length} Swift file(s) for ${hash}`)
    try {
      const out = await run('xcrun', args, { signal: opts.signal, timeoutMs: BUILD_TIMEOUT_MS, cwd: opts.nativeDir })
      logLines.push(out.stdout, out.stderr)
    } catch (error) {
      const stderr = (error as { stderr?: string }).stderr ?? ''
      logLines.push((error as { stdout?: string }).stdout ?? '', stderr, `# failed: ${(error as Error).message}`)
      if ((error as { name?: string }).name === 'AbortError') throw error
      const firstError =
        stderr
          .split('\n')
          .find((line) => /\berror:/.test(line))
          ?.trim() ?? (error as Error).message.split('\n')[0]
      throw new HelperBuildError(`Swift build failed: ${firstError}`, hash, logPath)
    }
    await writeFile(join(tmpApp, 'Contents', 'Info.plist'), plist)
    try {
      await run('codesign', ['--force', '--sign', '-', '--timestamp=none', tmpApp], { signal: opts.signal })
      await run('codesign', ['--verify', '--strict', tmpApp], { signal: opts.signal })
    } catch (error) {
      const stderr = (error as { stderr?: string }).stderr ?? ''
      logLines.push(stderr, `# codesign failed: ${(error as Error).message}`)
      if ((error as { name?: string }).name === 'AbortError') throw error
      throw new HelperBuildError(`codesign failed: ${stderr.trim().split('\n')[0] ?? ''}`, hash, logPath)
    }
    await rm(finalDir, { recursive: true, force: true })
    await rename(tmpDir, finalDir)
    logLines.push(`# ok in ${Date.now() - started} ms`)
  } catch (error) {
    await rm(tmpDir, { recursive: true, force: true })
    if (error instanceof HelperBuildError) failedBuilds.set(hash, error)
    throw error
  } finally {
    await writeFile(logPath, `${logLines.filter((line) => line !== '').join('\n')}\n`).catch(() => undefined)
  }
  // Keep only the current build (and leave other processes' temp dirs alone).
  for (const entry of await readdir(opts.cacheDir)) {
    if (entry === hash || entry === 'build.log' || entry.startsWith('.tmp-')) continue
    await rm(join(opts.cacheDir, entry), { recursive: true, force: true })
  }
  return { appPath, executable, hash, cached: false, ms: Date.now() - started, logPath }
}

// ---------------------------------------------------------------------------
// Supervision

export interface Handshake {
  baseUrl: string
  token: string
  pluginId: string
  protocol: number
}

export type HelperPhase = 'disabled' | 'building' | 'starting' | 'running' | 'backoff' | 'error' | 'stopped'

export interface HelperState {
  phase: HelperPhase
  pid: number | null
  startedAt: number | null
  restarts: number
  lastExit: { code: number | null; signal: string | null; at: number } | null
  build: BuildResult | null
  lastError: string | null
  lastErrorAt: number | null
}

export function initialHelperState(): HelperState {
  return {
    phase: 'stopped',
    pid: null,
    startedAt: null,
    restarts: 0,
    lastExit: null,
    build: null,
    lastError: null,
    lastErrorAt: null,
  }
}

export type WakeReason = 'restart' | 'rebuild' | 'settings'

/** Wake-up channel for the supervisor (CLI restart/rebuild, helperEnabled changes). */
export class HelperControl {
  private waiters: Array<(reason: WakeReason) => void> = []
  private pending: WakeReason | null = null
  private rebuild = false

  request(reason: WakeReason): void {
    if (reason === 'rebuild') this.rebuild = true
    const waiters = this.waiters
    this.waiters = []
    if (waiters.length === 0) this.pending = reason
    for (const wake of waiters) wake(reason)
  }

  /** Resolves on the next request (or at once for one that arrived meanwhile); null on abort. */
  wait(signal: AbortSignal): Promise<WakeReason | null> {
    if (signal.aborted) return Promise.resolve(null)
    if (this.pending !== null) {
      const reason = this.pending
      this.pending = null
      return Promise.resolve(reason)
    }
    return new Promise((resolve) => {
      const onAbort = () => {
        this.waiters = this.waiters.filter((w) => w !== wake)
        resolve(null)
      }
      const wake = (reason: WakeReason) => {
        signal.removeEventListener('abort', onAbort)
        resolve(reason)
      }
      this.waiters.push(wake)
      signal.addEventListener('abort', onAbort, { once: true })
    })
  }

  clearPending(): void {
    this.pending = null
  }

  /** True once per rebuild request. */
  takeRebuild(): boolean {
    const value = this.rebuild
    this.rebuild = false
    return value
  }
}

function waitForExit(child: ChildProcess): Promise<{ code: number | null; signal: string | null }> {
  return new Promise((resolve) => {
    if (child.exitCode !== null || child.signalCode !== null) {
      resolve({ code: child.exitCode, signal: child.signalCode })
      return
    }
    child.once('exit', (code, signal) => resolve({ code, signal }))
  })
}

/**
 * Clean stop: stdin EOF (the helper exits on its own), SIGTERM after `eofWaitMs`, SIGKILL
 * after `graceMs` more. Resolves when the child is gone (≤ eofWaitMs + graceMs).
 */
export async function stopChild(child: ChildProcess, graceMs = 3_000, eofWaitMs = 500): Promise<void> {
  if (child.exitCode !== null || child.signalCode !== null) return
  const exited = waitForExit(child)
  try {
    child.stdin?.end()
  } catch {
    // pipe already closed
  }
  let killTimer: ReturnType<typeof setTimeout> | undefined
  const termTimer = setTimeout(() => {
    child.kill('SIGTERM')
    killTimer = setTimeout(() => child.kill('SIGKILL'), graceMs)
  }, eofWaitMs)
  await exited
  clearTimeout(termTimer)
  if (killTimer !== undefined) clearTimeout(killTimer)
}

function sleepOrWake(ms: number, signal: AbortSignal, control: HelperControl): Promise<void> {
  return new Promise((resolve) => {
    const local = new AbortController()
    const timer = setTimeout(() => local.abort(), ms)
    const onAbort = () => local.abort()
    signal.addEventListener('abort', onAbort, { once: true })
    void control.wait(local.signal).then(() => {
      clearTimeout(timer)
      signal.removeEventListener('abort', onAbort)
      resolve()
    })
  })
}

/** Kills a helper left behind by a previous server process (pid file + name check). */
export async function cleanupStalePid(pidFile: string, log: (line: string) => void): Promise<void> {
  let pid: number
  try {
    pid = Number((await readFile(pidFile, 'utf8')).trim())
  } catch {
    return
  }
  await rm(pidFile, { force: true })
  if (!Number.isInteger(pid) || pid <= 1 || pid === process.pid) return
  try {
    process.kill(pid, 0)
  } catch {
    return
  }
  try {
    const { stdout } = await run('ps', ['-p', String(pid), '-o', 'comm='], { timeoutMs: 5_000 })
    if (!stdout.trim().endsWith(`/${HELPER_NAME}`) && stdout.trim() !== HELPER_NAME) return
    log(`stopping stale helper pid ${pid}`)
    process.kill(pid, 'SIGTERM')
  } catch {
    // gone or not ours
  }
}

/** Forwards child output lines to the log, at most LOG_LINES_PER_MINUTE per stream. */
function pipeLines(stream: NodeJS.ReadableStream | null, prefix: string, log: (line: string) => void): void {
  if (stream === null) return
  let buffer = ''
  let windowStart = Date.now()
  let count = 0
  let dropped = 0
  stream.setEncoding('utf8')
  stream.on('data', (chunk: string) => {
    buffer += chunk
    let index = buffer.indexOf('\n')
    while (index >= 0) {
      const line = buffer.slice(0, index).trimEnd()
      buffer = buffer.slice(index + 1)
      index = buffer.indexOf('\n')
      if (line === '') continue
      const now = Date.now()
      if (now - windowStart > 60_000) {
        if (dropped > 0) log(`${prefix}… ${dropped} line(s) dropped`)
        windowStart = now
        count = 0
        dropped = 0
      }
      if (count < LOG_LINES_PER_MINUTE) {
        count += 1
        log(`${prefix}${line.slice(0, 2_000)}`)
      } else {
        dropped += 1
      }
    }
    if (buffer.length > 64_000) buffer = buffer.slice(-8_000)
  })
}

/** Exit code the helper uses when the bridge rejects its token (respawn with a fresh handshake). */
export const EXIT_UNAUTHORIZED = 77

export interface SuperviseOptions {
  signal: AbortSignal
  state: HelperState
  control: HelperControl
  isEnabled(): Promise<boolean>
  /** Builds (or reuses) the helper; `force` comes from a rebuild request. */
  resolveCommand(force: boolean): Promise<{ command: string; args: string[] }>
  handshake(): Promise<Handshake>
  pidFile: string
  log(line: string): void
  onError?(error: unknown): void
  onRunning?(): void
  /** SIGTERM → SIGKILL grace; with the 500 ms EOF wait the stop stays inside bb's 5 s service budget. */
  stopGraceMs?: number
  maxBackoffMs?: number
}

/**
 * Supervisor loop for bb.background.service: returns only after `signal` aborts
 * and the child is gone. Never throws.
 */
export async function superviseHelper(opts: SuperviseOptions): Promise<void> {
  const { signal, state, control } = opts
  const maxBackoff = opts.maxBackoffMs ?? 60_000
  let backoff = 1_000
  await cleanupStalePid(opts.pidFile, opts.log).catch(() => undefined)
  while (!signal.aborted) {
    control.clearPending()
    let enabled = true
    try {
      enabled = await opts.isEnabled()
    } catch {
      enabled = true
    }
    if (!enabled) {
      state.phase = 'disabled'
      await control.wait(signal)
      continue
    }
    let child: ChildProcess | null = null
    try {
      state.phase = 'building'
      const { command, args } = await opts.resolveCommand(control.takeRebuild())
      if (signal.aborted) break
      const handshake = await opts.handshake()
      state.phase = 'starting'
      child = spawn(command, args, { stdio: ['pipe', 'pipe', 'pipe'], detached: false })
      const spawned = child
      const spawnError = new Promise<{ error: Error }>((resolve) => spawned.once('error', (error) => resolve({ error })))
      state.pid = child.pid ?? null
      state.startedAt = Date.now()
      if (child.pid !== undefined) await writeFile(opts.pidFile, String(child.pid)).catch(() => undefined)
      // Token handover over stdin: never argv or env (both visible in `ps`).
      child.stdin?.on('error', () => undefined)
      child.stdin?.write(`${JSON.stringify(handshake)}\n`)
      pipeLines(child.stdout, 'helper: ', opts.log)
      pipeLines(child.stderr, 'helper stderr: ', opts.log)
      state.phase = 'running'
      opts.onRunning?.()

      const exited = waitForExit(child).then((exit) => ({ exit }))
      const raceAbort = new AbortController()
      const onAbort = () => raceAbort.abort()
      signal.addEventListener('abort', onAbort, { once: true })
      const woke = control.wait(raceAbort.signal).then((reason) => ({ reason: signal.aborted ? null : reason }))
      const outcome = await Promise.race([exited, spawnError, woke])
      raceAbort.abort()
      signal.removeEventListener('abort', onAbort)
      if ('error' in outcome) throw outcome.error
      if ('exit' in outcome) {
        const uptime = Date.now() - (state.startedAt ?? Date.now())
        state.lastExit = { ...outcome.exit, at: Date.now() }
        state.pid = null
        opts.log(`helper exited code=${outcome.exit.code} signal=${outcome.exit.signal} after ${uptime} ms`)
        await rm(opts.pidFile, { force: true }).catch(() => undefined)
        if (uptime > 30_000) backoff = 1_000
        state.restarts += 1
        state.phase = 'backoff'
        const delay = outcome.exit.code === EXIT_UNAUTHORIZED ? Math.min(backoff, 2_000) : backoff
        await sleepOrWake(delay, signal, control)
        backoff = Math.min(backoff * 2, maxBackoff)
        continue
      }
      // Restart / rebuild / settings change, or abort.
      await stopChild(child, opts.stopGraceMs)
      state.lastExit = { code: child.exitCode, signal: child.signalCode, at: Date.now() }
      state.pid = null
      await rm(opts.pidFile, { force: true }).catch(() => undefined)
      if (outcome.reason !== null && outcome.reason !== 'settings') {
        state.restarts += 1
        backoff = 1_000
      }
    } catch (error) {
      state.lastError = error instanceof Error ? error.message : String(error)
      state.lastErrorAt = Date.now()
      state.phase = 'error'
      opts.log(`helper start failed: ${state.lastError}`)
      opts.onError?.(error)
      if (child !== null) await stopChild(child, opts.stopGraceMs)
      state.pid = null
      await sleepOrWake(backoff, signal, control)
      backoff = Math.min(backoff * 2, maxBackoff)
    }
  }
  state.phase = 'stopped'
  state.pid = null
  await rm(opts.pidFile, { force: true }).catch(() => undefined)
}

/** Runs the built helper offscreen with `--selftest` (no handshake) and returns its output. */
export async function runSelftest(
  executable: string,
  timeoutMs = 15_000,
): Promise<{ ok: boolean; exitCode: number | null; output: string }> {
  return new Promise((resolve) => {
    const child = spawn(executable, ['--selftest'], { stdio: ['ignore', 'pipe', 'pipe'] })
    let output = ''
    const append = (chunk: Buffer) => {
      if (output.length < 64_000) output += chunk.toString('utf8')
    }
    child.stdout?.on('data', append)
    child.stderr?.on('data', append)
    const timer = setTimeout(() => child.kill('SIGKILL'), timeoutMs)
    child.once('error', (error) => {
      clearTimeout(timer)
      resolve({ ok: false, exitCode: null, output: error.message })
    })
    child.once('exit', (code) => {
      clearTimeout(timer)
      resolve({ ok: code === 0, exitCode: code, output: output.trim() })
    })
  })
}
