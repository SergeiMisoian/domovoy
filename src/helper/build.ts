// Native helper build (SPEC §10.9): compile native/Sources/**/*.swift once per source hash into an ad-hoc signed
// LSUIElement Domovoy.app. Build errors are kept (per-hash log + memo) and never crash the server.
// Owned by WP-2 (plugin-server). native/build.sh mirrors the flags and the file order for local builds.
import { execFile, spawn } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync } from 'node:fs'
import { mkdir, readFile, readdir, rename, rm, stat, symlink, writeFile } from 'node:fs/promises'
import { basename, dirname, join, resolve } from 'node:path'
import { DISPLAY_NAME, HELPER_BUNDLE_ID, HELPER_NAME } from '../shared/brand.ts'
import { sortedSwiftFiles } from './paths.ts'

export const SWIFT_TARGET = 'arm64-apple-macos14.0'
export const MIN_MACOS = '14.0'
/** Everything but -module-cache-path / -o / the file list; part of the hash. Keep in step with native/build.sh. */
export const SWIFT_FLAGS = ['-O', '-swift-version', '5', '-parse-as-library', '-target', SWIFT_TARGET, '-whole-module-optimization', '-num-threads', '3'] as const
const BUILD_TIMEOUT_MS = 20 * 60_000
/** Build logs kept in the cache dir (SPEC §10.9). */
const KEEP_LOGS = 3

export class ToolchainMissingError extends Error {
  name = 'ToolchainMissingError'
}

export class HelperBuildError extends Error {
  name = 'HelperBuildError'
  readonly hash: string
  readonly logPath: string | null
  /** The last lines of the build log (status / doctor / bb.log.error). */
  tail: string[] = []
  constructor(message: string, hash: string, logPath: string | null) {
    super(message)
    this.hash = hash
    this.logPath = logPath
  }
}

/** Lines of the build log kept on a failure. */
const TAIL_LINES = 20
/** A `.tmp-*` build dir older than this, or owned by a dead process, is scratch left by an interrupted build. */
const SCRATCH_MAX_AGE_MS = BUILD_TIMEOUT_MS + 60_000

interface RunResult {
  stdout: string
  stderr: string
}

export function run(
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

const BUILD_WATCHDOG = `
exec 3<&0
(IFS= read -r line <&3 || kill -KILL -- "-$$") &
watcher=$!
"$@" </dev/null 3<&-
result=$?
kill "$watcher" 2>/dev/null
wait "$watcher" 2>/dev/null
exit "$result"
`

export async function runBuildProcess(
  command: string, args: readonly string[], cwd: string, signal?: AbortSignal, timeoutMs = BUILD_TIMEOUT_MS,
): Promise<RunResult> {
  signal?.throwIfAborted()
  return new Promise((resolve, reject) => {
    const child = spawn('/bin/sh', ['-c', BUILD_WATCHDOG, 'domovoy-build', command, ...args], {
      cwd, detached: true, stdio: ['pipe', 'pipe', 'pipe'],
    })
    let stdout = ''
    let stderr = ''
    let failure: Error | undefined
    const stop = (error: Error) => {
      if (failure) return
      failure = error
      if (!child.pid) return
      try { process.kill(-child.pid, 'SIGKILL') } catch { child.kill('SIGKILL') }
    }
    const abort = () => stop(Object.assign(new Error('Build cancelled'), { name: 'AbortError' }))
    const timer = setTimeout(() => stop(new Error('Swift build timed out after ' + timeoutMs + ' ms')), timeoutMs)
    signal?.addEventListener('abort', abort, { once: true })
    child.stdout.setEncoding('utf8').on('data', (data) => { stdout = (stdout + data).slice(-1_000_000) })
    child.stderr.setEncoding('utf8').on('data', (data) => { stderr = (stderr + data).slice(-1_000_000) })
    child.once('error', (error) => { failure ??= error })
    child.once('close', (code, killedBy) => {
      clearTimeout(timer)
      signal?.removeEventListener('abort', abort)
      if (failure || code !== 0) {
        reject(Object.assign(failure ?? new Error('swiftc exited with ' + (killedBy ?? code)), { stdout, stderr }))
      } else resolve({ stdout, stderr })
    })
  })
}

let compilerIdentityMemo: Promise<string> | null = null

function firstLine(error: unknown): string {
  const detail = (error as { stderr?: string }).stderr?.trim() || (error instanceof Error ? error.message : String(error))
  return detail.split('\n')[0] ?? detail
}

/**
 * Preflight (SPEC §10.9), memoised per process (a failure is not memoised, so installing the Command Line Tools fixes
 * it without a reload):
 *   1. `xcode-select -p` — no developer directory means no Command Line Tools. Checked first because `xcrun` without
 *      them may pop up the system's install dialog, which a background retry must never do;
 *   2. `xcrun --find swiftc`;
 *   3. `xcrun swiftc --version` → the compiler identity (part of the source hash).
 */
export function compilerIdentity(signal?: AbortSignal): Promise<string> {
  if (compilerIdentityMemo === null) {
    const missing = (error: unknown): never => {
      // An aborted service (reload, disable) is not a missing toolchain.
      if (signal?.aborted || (error as { name?: string }).name === 'AbortError') throw error
      throw new ToolchainMissingError(`Swift toolchain not available (${firstLine(error)}). Install Xcode Command Line Tools: xcode-select --install`)
    }
    compilerIdentityMemo = run('xcode-select', ['-p'], { signal, timeoutMs: 10_000 })
      .catch(missing)
      .then(() => run('xcrun', ['--find', 'swiftc'], { signal, timeoutMs: 30_000 }).catch(missing))
      .then(() => run('xcrun', ['swiftc', '--version'], { signal, timeoutMs: 30_000 }).catch(missing))
      .then(({ stdout, stderr }) => (stdout || stderr).trim())
      .catch((error: unknown) => {
        compilerIdentityMemo = null
        throw error
      })
  }
  return compilerIdentityMemo
}

/** Swift ≥ 5.10 (SPEC §10.9 preflight); `swift-driver … Apple Swift version 6.3.3 …`. */
export function swiftVersionOk(identity: string): boolean {
  const match = /Swift version (\d+)\.(\d+)/.exec(identity)
  if (match === null) return true
  const major = Number(match[1])
  const minor = Number(match[2])
  return major > 5 || (major === 5 && minor >= 10)
}

/** The Swift files that make up the helper: absolute paths, recursive, stable byte order of the relative path. */
export async function swiftSources(nativeDir: string): Promise<string[]> {
  const sourcesDir = join(resolve(nativeDir), 'Sources')
  return (await sortedSwiftFiles(sourcesDir)).map((file) => join(sourcesDir, file))
}

/** First 16 hex of sha256(compiler identity + plist + flags + every source path and bytes), recursive. */
export async function sourceHash(nativeDir: string, compilerVersion: string, plist: string): Promise<string> {
  const sourcesDir = join(nativeDir, 'Sources')
  const hash = createHash('sha256').update(compilerVersion).update('\0').update(plist).update('\0').update(SWIFT_FLAGS.join(' '))
  for (const file of await sortedSwiftFiles(sourcesDir)) {
    hash.update('\0').update(file).update('\0').update(await readFile(join(sourcesDir, file)))
  }
  return hash.digest('hex').slice(0, 16)
}

function xml(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
}

/** Generated Info.plist (SPEC §10.9). No microphone / speech usage strings in P0. */
export function infoPlist(version: string): string {
  const entries: Array<[string, string]> = [
    ['CFBundleIdentifier', HELPER_BUNDLE_ID],
    ['CFBundleName', HELPER_NAME],
    ['CFBundleDisplayName', DISPLAY_NAME],
    ['CFBundleExecutable', HELPER_NAME],
    ['CFBundlePackageType', 'APPL'],
    ['CFBundleShortVersionString', version],
    ['CFBundleVersion', version],
    ['CFBundleInfoDictionaryVersion', '6.0'],
    ['LSMinimumSystemVersion', MIN_MACOS],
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

export function buildLogPath(cacheDir: string, hash: string): string {
  return join(cacheDir, `build-${hash}.log`)
}

/** Current hash and whether a built bundle exists for it (no compiling). */
export async function inspectBuild(opts: Pick<BuildOptions, 'nativeDir' | 'cacheDir' | 'version' | 'signal'>): Promise<{
  hash: string
  built: boolean
  appPath: string
  executable: string
  sources: number
  logPath: string
}> {
  const compiler = await compilerIdentity(opts.signal)
  const hash = await sourceHash(opts.nativeDir, compiler, infoPlist(opts.version))
  const paths = bundlePaths(opts.cacheDir, hash)
  return {
    hash,
    built: existsSync(paths.executable),
    ...paths,
    sources: (await swiftSources(opts.nativeDir)).length,
    logPath: buildLogPath(opts.cacheDir, hash),
  }
}

/** The swiftc arguments for one build (after `xcrun`). */
export function swiftcArgs(sources: readonly string[], output: string, moduleCache: string): string[] {
  return ['swiftc', ...SWIFT_FLAGS, '-module-cache-path', moduleCache, '-o', output, ...sources]
}

/**
 * Compiles native/Sources/**\/*.swift into <cacheDir>/<hash>/Domovoy.app, ad-hoc signs and verifies it, and publishes
 * it atomically. A matching hash skips the compile; a hash that failed before fails fast unless forced.
 * Every compile writes <cacheDir>/build-<hash>.log (the last 3 logs are kept).
 */
export async function ensureHelperBuilt(opts: BuildOptions): Promise<BuildResult> {
  const started = Date.now()
  const compiler = await compilerIdentity(opts.signal)
  if (!swiftVersionOk(compiler)) throw new ToolchainMissingError(`Swift ≥ 5.10 required (${compiler.split('\n')[0]})`)
  const plist = infoPlist(opts.version)
  const hash = await sourceHash(opts.nativeDir, compiler, plist)
  const finalDir = join(opts.cacheDir, hash)
  const { appPath, executable } = bundlePaths(opts.cacheDir, hash)
  const logPath = buildLogPath(opts.cacheDir, hash)
  if (!opts.force) {
    if (existsSync(executable)) return { appPath, executable, hash, cached: true, ms: Date.now() - started, logPath }
    const failed = failedBuilds.get(hash)
    if (failed !== undefined) throw failed
  }
  failedBuilds.delete(hash)
  await mkdir(opts.cacheDir, { recursive: true })
  await cleanScratch(opts.cacheDir).catch(() => 0)
  const tmpDir = join(opts.cacheDir, `.tmp-${hash}-${process.pid}-${Date.now()}`)
  const tmpApp = join(tmpDir, `${HELPER_NAME}.app`)
  const tmpExecutable = join(tmpApp, 'Contents', 'MacOS', HELPER_NAME)
  await mkdir(dirname(tmpExecutable), { recursive: true })
  const sources = await swiftSources(opts.nativeDir)
  const args = swiftcArgs(sources, tmpExecutable, join(opts.cacheDir, '.mcache'))
  const logLines = [`# ${new Date().toISOString()} build ${hash}`, `# ${compiler.split('\n')[0]}`, `$ xcrun ${args.join(' ')}`]
  try {
    await writeFile(logPath, logLines.join('\n') + '\n')
    const pendingLink = join(tmpDir, 'current.log')
    await symlink(basename(logPath), pendingLink)
    await rename(pendingLink, buildLogPath(opts.cacheDir, 'current'))
    if (sources.length === 0) throw new HelperBuildError('no Swift sources in native/Sources', hash, null)
    opts.log(`compiling ${sources.length} Swift file(s) for ${hash}`)
    try {
      const out = await runBuildProcess('xcrun', args, opts.nativeDir, opts.signal)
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
    if (error instanceof HelperBuildError) {
      error.tail = logLines
        .filter((line) => line !== '')
        .join('\n')
        .split('\n')
        .filter((line) => line.trim() !== '' && !line.startsWith('$ '))
        .slice(-TAIL_LINES)
      failedBuilds.set(hash, error)
    }
    throw error
  } finally {
    await writeFile(logPath, `${logLines.filter((line) => line !== '').join('\n')}\n`).catch(() => undefined)
    await pruneLogs(opts.cacheDir).catch(() => undefined)
  }
  await pruneCache(opts.cacheDir, hash)
  return { appPath, executable, hash, cached: false, ms: Date.now() - started, logPath }
}

function pidAlive(pid: number): boolean {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

/** True for a dead owner or a scratch directory older than the compiler deadline plus cleanup grace. */
export function isStaleScratch(name: string, now: number): boolean {
  const match = /^\.tmp-[0-9a-f]+-(\d+)-(\d+)$/.exec(name)
  if (match === null) return name.startsWith('.tmp-')
  const pid = Number(match[1])
  const started = Number(match[2])
  return now - started > SCRATCH_MAX_AGE_MS || (pid !== process.pid && !pidAlive(pid))
}

/** Keeps only the current hash directory, the module cache, live builds' scratch and the last 3 build logs. */
async function pruneCache(cacheDir: string, hash: string): Promise<void> {
  const now = Date.now()
  for (const entry of await readdir(cacheDir, { withFileTypes: true })) {
    if (entry.name === hash || entry.name === '.mcache') continue
    if (entry.name === 'build-current.log' && entry.isSymbolicLink()) continue
    if (entry.isFile() && /^build-[0-9a-f]+\.log$/.test(entry.name)) continue
    if (entry.name.startsWith('.tmp-') && !isStaleScratch(entry.name, now)) continue
    await rm(join(cacheDir, entry.name), { recursive: true, force: true })
  }
  await pruneLogs(cacheDir)
}

/** The build logs, newest first. */
export async function buildLogs(cacheDir: string): Promise<Array<{ path: string; mtime: number }>> {
  const logs: Array<{ path: string; mtime: number }> = []
  let entries: string[]
  try {
    entries = await readdir(cacheDir)
  } catch {
    return []
  }
  for (const name of entries) {
    if (!/^build-[0-9a-f]+\.log$/.test(name)) continue
    try {
      logs.push({ path: join(cacheDir, name), mtime: (await stat(join(cacheDir, name))).mtimeMs })
    } catch {
      // removed meanwhile
    }
  }
  return logs.sort((a, b) => b.mtime - a.mtime)
}

async function pruneLogs(cacheDir: string): Promise<void> {
  for (const old of (await buildLogs(cacheDir)).slice(KEEP_LOGS)) await rm(old.path, { force: true })
}

/** Removes scratch left by interrupted builds (called before a build starts). */
export async function cleanScratch(cacheDir: string): Promise<number> {
  let removed = 0
  const now = Date.now()
  let entries: string[]
  try {
    entries = await readdir(cacheDir)
  } catch {
    return 0
  }
  for (const name of entries) {
    if (!name.startsWith('.tmp-') || !isStaleScratch(name, now)) continue
    await rm(join(cacheDir, name), { recursive: true, force: true })
    removed += 1
  }
  return removed
}

/** Runs the built helper offscreen with `--selftest` (no handshake) and returns its output. */
export async function runSelftest(
  executable: string,
  timeoutMs = 30_000,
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
