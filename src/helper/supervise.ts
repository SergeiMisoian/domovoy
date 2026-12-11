// Native helper supervision (SPEC §10.9): spawn with the stdin handshake, supervise with backoff, act on the exit
// codes, stop cleanly (stdin EOF + SIGTERM, SIGKILL after a grace period). Owned by WP-2 (plugin-server).
import { spawn, type ChildProcess } from 'node:child_process'
import { readFile, rm, writeFile } from 'node:fs/promises'
import { EXIT_CODES, type Handshake } from '../contract/v1.ts'
import { HELPER_NAME } from '../shared/brand.ts'
import { run, type BuildResult } from './build.ts'

export type { Handshake }
const LOG_LINES_PER_MINUTE = 120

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

/** Exit codes the supervisor acts on (SPEC §10.9): 65 → rebuild, 66 → respawn with a fresh token. */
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
        // 65: the helper speaks another contract major → rebuild from the current sources at once.
        if (outcome.exit.code === EXIT_CONTRACT_MISMATCH) control.request('rebuild')
        const delay =
          outcome.exit.code === EXIT_UNAUTHORIZED || outcome.exit.code === EXIT_CONTRACT_MISMATCH
            ? Math.min(backoff, 2_000)
            : outcome.exit.code === EXIT_ALREADY_RUNNING
              ? Math.max(backoff, 10_000)
              : backoff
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

