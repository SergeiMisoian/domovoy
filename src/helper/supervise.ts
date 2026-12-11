// Native helper supervision (SPEC §10.9). Owned by WP-2 (plugin-server).
//   spawn: stdio pipes, the handshake as stdin line 1 (never argv or env), stdin kept open, pid file written;
//   exit codes (EXIT_CODES in the contract):
//     65 contract mismatch → rebuild from the current sources, respawn at once;
//     66 unauthorized      → respawn at once with a fresh token (the handshake re-reads it);
//     0 normal · 64 bad handshake · 73 already running (files/helper.lock held) → no respawn (SPEC: "—"): the phase
//       shows why, and `bb domovoy restart|rebuild` or an `enabled` change starts it again (73 also retries after
//       60 s, when the other helper may be gone);
//     anything else, or a signal → respawn with backoff 1 s → 60 s;
//   budget: at most 5 restarts per 60 s, then phase `error` with the last stderr lines until a restart / rebuild /
//     settings request (or 10 min pass);
//   start failures (build, toolchain) back off the same way; a missing toolchain parks for 10 min (or a request);
//   stop: stdin EOF + SIGTERM, SIGKILL after the grace period; resolves inside bb's 5 s abort budget;
//   orphans: a helper left by a previous server (pid file) is stopped on start, after `ps -o comm=` confirms it is
//     our binary.
import { spawn, type ChildProcess } from 'node:child_process'
import { readFile, rm, writeFile } from 'node:fs/promises'
import { EXIT_CODES, type Handshake } from '../contract/v1.ts'
import { HELPER_NAME } from '../shared/brand.ts'
import { ToolchainMissingError, run, type BuildResult } from './build.ts'

export type { Handshake }
/** Child output lines forwarded per stream and second (the rest are counted as dropped). */
const LINES_PER_SEC = 20
const STDERR_TAIL = 20
export const RESTART_BUDGET = { restarts: 5, windowMs: 60_000 } as const
const PARK_MS = 10 * 60_000
/** Exit 73: another helper holds the lock; try again after this long (or on a request). */
const LOCK_RETRY_MS = 60_000

export type HelperPhase = 'disabled' | 'building' | 'starting' | 'running' | 'backoff' | 'error' | 'stopped'

export interface HelperExitRecord {
  code: number | null
  signal: string | null
  at: number
  /** The last stderr lines before this exit (SPEC §10.12 crash record). */
  stderr: string[]
}

export interface HelperState {
  phase: HelperPhase
  pid: number | null
  startedAt: number | null
  restarts: number
  lastExit: HelperExitRecord | null
  build: BuildResult | null
  lastError: string | null
  lastErrorAt: number | null
  /** Lines dropped by the per-stream rate limit. */
  droppedLines: number
  /** The last failed compile (cleared by a successful build): message, log and its tail (status / doctor). */
  buildFailure: { message: string; logPath: string | null; tail: string[]; at: number } | null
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
    droppedLines: 0,
    buildFailure: null,
  }
}

export type WakeReason = 'restart' | 'rebuild' | 'settings'

/** Wake-up channel for the supervisor (CLI restart / rebuild, `enabled` changes). */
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

  /** A rebuild was requested and not yet taken (status: «Собираю…»). */
  rebuildPending(): boolean {
    return this.rebuild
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
 * Clean stop: stdin EOF (the helper exits on its own), SIGTERM after `eofWaitMs`, SIGKILL after `graceMs` more.
 * Resolves when the child is gone (≤ eofWaitMs + graceMs).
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

function alive(pid: number): boolean {
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

/** True when `ps -o comm=` names our helper binary (…/Domovoy.app/Contents/MacOS/Domovoy, or just Domovoy). */
export function isOurHelper(comm: string): boolean {
  const path = comm.trim()
  return path === HELPER_NAME || path.endsWith(`/${HELPER_NAME}.app/Contents/MacOS/${HELPER_NAME}`)
}

/** Stops a helper left behind by a previous server process (pid file + binary check), then removes the pid file. */
export async function cleanupStalePid(pidFile: string, log: (line: string) => void, waitMs = 2_000): Promise<void> {
  let pid: number
  try {
    pid = Number((await readFile(pidFile, 'utf8')).trim())
  } catch {
    return
  }
  await rm(pidFile, { force: true })
  if (!Number.isInteger(pid) || pid <= 1 || pid === process.pid || !alive(pid)) return
  let comm: string
  try {
    comm = (await run('ps', ['-p', String(pid), '-o', 'comm='], { timeoutMs: 2_000 })).stdout
  } catch {
    return
  }
  if (!isOurHelper(comm)) return
  log(`stopping stale helper pid ${pid}`)
  try {
    process.kill(pid, 'SIGTERM')
  } catch {
    return
  }
  // Wait for it to release files/helper.lock, or the new helper would exit 73.
  const deadline = Date.now() + waitMs
  while (alive(pid) && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 50))
  if (alive(pid)) {
    try {
      process.kill(pid, 'SIGKILL')
    } catch {
      // gone
    }
  }
}

/** Splits a stream into lines; at most LINES_PER_SEC per second reach `onLine`. */
function pipeLines(
  stream: NodeJS.ReadableStream | null,
  onLine: (line: string) => void,
  onDrop: () => void,
): void {
  if (stream === null) return
  let buffer = ''
  let windowStart = 0
  let count = 0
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
      if (now - windowStart >= 1_000) {
        windowStart = now
        count = 0
      }
      if (count < LINES_PER_SEC) {
        count += 1
        onLine(line.slice(0, 4_000))
      } else {
        onDrop()
      }
    }
    if (buffer.length > 64_000) buffer = buffer.slice(-8_000)
  })
}

/** Exit codes the supervisor acts on (SPEC §10.9). */
export const EXIT_BAD_HANDSHAKE = EXIT_CODES.badHandshake
export const EXIT_CONTRACT_MISMATCH = EXIT_CODES.contractMismatch
export const EXIT_UNAUTHORIZED = EXIT_CODES.unauthorized
export const EXIT_ALREADY_RUNNING = EXIT_CODES.alreadyRunning

export interface SuperviseOptions {
  signal: AbortSignal
  state: HelperState
  control: HelperControl
  isEnabled(): Promise<boolean>
  /** Builds (or reuses) the helper; `force` comes from a rebuild request. */
  resolveCommand(force: boolean): Promise<{ command: string; args: string[] }>
  handshake(): Promise<Handshake>
  pidFile: string
  /** Supervisor events (spawn, exit, failures). */
  log(line: string): void
  /** One line of helper output (JSON `{"lvl","area","msg"}` in practice). */
  onLine?(stream: 'stdout' | 'stderr', line: string): void
  onError?(error: unknown): void
  onRunning?(): void
  /** SIGTERM → SIGKILL grace; with the 500 ms EOF wait the stop stays inside bb's 5 s service budget. */
  stopGraceMs?: number
  minBackoffMs?: number
  maxBackoffMs?: number
}

/** Supervisor loop for bb.background.service: returns only after `signal` aborts and the child is gone. Never throws. */
export async function superviseHelper(opts: SuperviseOptions): Promise<void> {
  const { signal, state, control } = opts
  const minBackoff = opts.minBackoffMs ?? 1_000
  const maxBackoff = opts.maxBackoffMs ?? 60_000
  let backoff = minBackoff
  const restartTimes: number[] = []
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
      restartTimes.length = 0
      backoff = minBackoff
      continue
    }
    let child: ChildProcess | null = null
    try {
      state.phase = 'building'
      const { command, args } = await opts.resolveCommand(control.takeRebuild())
      if (signal.aborted) break
      const handshake = await opts.handshake()
      if (signal.aborted) break
      state.phase = 'starting'
      const stderrTail: string[] = []
      child = spawn(command, args, { stdio: ['pipe', 'pipe', 'pipe'], detached: false })
      const spawned = child
      const spawnError = new Promise<{ error: Error }>((resolve) => spawned.once('error', (error) => resolve({ error })))
      state.pid = child.pid ?? null
      state.startedAt = Date.now()
      if (child.pid !== undefined) await writeFile(opts.pidFile, String(child.pid)).catch(() => undefined)
      // Token handover over stdin: never argv or env (both visible in `ps`).
      child.stdin?.on('error', () => undefined)
      child.stdin?.write(`${JSON.stringify(handshake)}\n`)
      const drop = () => {
        state.droppedLines += 1
      }
      pipeLines(child.stdout, (line) => (opts.onLine ? opts.onLine('stdout', line) : opts.log(`helper: ${line}`)), drop)
      pipeLines(
        child.stderr,
        (line) => {
          stderrTail.push(line.slice(0, 500))
          if (stderrTail.length > STDERR_TAIL) stderrTail.shift()
          if (opts.onLine) opts.onLine('stderr', line)
          else opts.log(`helper stderr: ${line}`)
        },
        drop,
      )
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
        // Let the last stderr lines arrive before recording the crash.
        await new Promise((resolve) => setTimeout(resolve, 20))
        const now = Date.now()
        const uptime = now - (state.startedAt ?? now)
        state.lastExit = { ...outcome.exit, at: now, stderr: [...stderrTail] }
        state.pid = null
        opts.log(`helper exited code=${outcome.exit.code} signal=${outcome.exit.signal} after ${uptime} ms`)
        await rm(opts.pidFile, { force: true }).catch(() => undefined)
        if (uptime > 30_000) backoff = minBackoff
        const code = outcome.exit.code
        // Exits the supervisor does not answer with a respawn (SPEC §10.9: 0 / 64 / 73 → "—").
        if (outcome.exit.signal === null && (code === EXIT_CODES.ok || code === EXIT_BAD_HANDSHAKE || code === EXIT_ALREADY_RUNNING)) {
          if (code === EXIT_CODES.ok) {
            state.phase = 'stopped'
            opts.log('helper exited normally; it starts again on bb domovoy restart or an enabled change')
          } else {
            state.phase = 'error'
            state.lastError =
              code === EXIT_BAD_HANDSHAKE
                ? `helper refused the handshake (exit ${code}); last stderr: ${stderrTail.slice(-3).join(' | ') || '—'}`
                : `another helper holds files/helper.lock (exit ${code}); retrying in ${LOCK_RETRY_MS / 1_000} s`
            state.lastErrorAt = now
            opts.log(state.lastError)
            opts.onError?.(new Error(state.lastError))
          }
          if (code === EXIT_ALREADY_RUNNING) await sleepOrWake(LOCK_RETRY_MS, signal, control)
          else await control.wait(signal)
          restartTimes.length = 0
          backoff = minBackoff
          continue
        }
        state.restarts += 1
        restartTimes.push(now)
        while (restartTimes.length > 0 && (restartTimes[0] ?? 0) <= now - RESTART_BUDGET.windowMs) restartTimes.shift()
        if (restartTimes.length > RESTART_BUDGET.restarts) {
          state.phase = 'error'
          state.lastError = `helper keeps exiting (code ${outcome.exit.code ?? '-'}${outcome.exit.signal ? `, ${outcome.exit.signal}` : ''}); last stderr: ${stderrTail.slice(-3).join(' | ') || '—'}`
          state.lastErrorAt = now
          opts.log(`helper restarted ${restartTimes.length} times within ${RESTART_BUDGET.windowMs / 1_000} s; waiting for a restart request`)
          opts.onError?.(new Error(state.lastError))
          await sleepOrWake(PARK_MS, signal, control)
          restartTimes.length = 0
          backoff = minBackoff
          continue
        }
        state.phase = 'backoff'
        // 65: the helper speaks another contract major → rebuild from the current sources at once.
        if (outcome.exit.code === EXIT_CONTRACT_MISMATCH) control.request('rebuild')
        const delay =
          outcome.exit.code === EXIT_UNAUTHORIZED || outcome.exit.code === EXIT_CONTRACT_MISMATCH ? Math.min(backoff, 2_000) : backoff
        await sleepOrWake(delay, signal, control)
        backoff = Math.min(backoff * 2, maxBackoff)
        continue
      }
      // Restart / rebuild / settings change, or abort.
      await stopChild(child, opts.stopGraceMs)
      state.lastExit = { code: child.exitCode, signal: child.signalCode, at: Date.now(), stderr: [...stderrTail] }
      state.pid = null
      await rm(opts.pidFile, { force: true }).catch(() => undefined)
      if (outcome.reason !== null && outcome.reason !== 'settings') {
        state.restarts += 1
        backoff = minBackoff
      }
    } catch (error) {
      state.lastError = error instanceof Error ? error.message : String(error)
      state.lastErrorAt = Date.now()
      state.phase = 'error'
      opts.log(`helper start failed: ${state.lastError}`)
      opts.onError?.(error)
      if (child !== null) await stopChild(child, opts.stopGraceMs)
      state.pid = null
      if (signal.aborted) break
      // No toolchain: nothing to retry quickly (the user installs it; a request or 10 min tries again).
      await sleepOrWake(error instanceof ToolchainMissingError ? PARK_MS : backoff, signal, control)
      backoff = Math.min(backoff * 2, maxBackoff)
    }
  }
  state.phase = 'stopped'
  state.pid = null
  await rm(opts.pidFile, { force: true }).catch(() => undefined)
}
