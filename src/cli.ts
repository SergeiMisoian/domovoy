// `bb <CLI_NAME> status|restart|rebuild|snapshot|doctor` — for people and agents.
// Every command returns quickly: restart/rebuild only signal the helper service.
import { existsSync } from 'node:fs'
import { cliCommand, defineCli } from '@get-bb/plugin-sdk'
import { BB_APP_BUNDLE_ID, CLI_NAME, DISPLAY_NAME, HELPER_NAME } from './brand.ts'
import type { BridgeStats } from './bridge.ts'
import type { Counts, NotchThread, Snapshot } from './contract.ts'
import { compareThreads } from './derive.ts'
import { inspectBuild, runSelftest, type HelperControl, type HelperState } from './helper.ts'
import type { ModelStats } from './model.ts'

export interface CliDeps {
  helperState: HelperState
  control: HelperControl
  modelStats(): ModelStats
  bridgeStats(): BridgeStats
  counts(): Counts
  snapshot(): Promise<Snapshot>
  helperEnabled(): boolean
  /** Paths for doctor; null when native sources are missing. */
  nativePaths(): { nativeDir: string; cacheDir: string; version: string } | null
  tokenAvailable(): Promise<boolean>
  bbVersion(): Promise<string | null>
  now?(): number
}

function ago(at: number | null, now: number): string {
  if (at === null) return 'never'
  const seconds = Math.max(0, Math.round((now - at) / 1000))
  if (seconds < 90) return `${seconds} s ago`
  const minutes = Math.round(seconds / 60)
  if (minutes < 90) return `${minutes} min ago`
  return `${Math.round(minutes / 60)} h ago`
}

function duration(ms: number): string {
  const seconds = Math.round(ms / 1000)
  if (seconds < 90) return `${seconds} s`
  const minutes = Math.round(seconds / 60)
  return minutes < 90 ? `${minutes} min` : `${Math.round(minutes / 60)} h`
}

export function statusText(deps: CliDeps): string {
  const now = deps.now?.() ?? Date.now()
  const h = deps.helperState
  const m = deps.modelStats()
  const b = deps.bridgeStats()
  const lines: string[] = []
  const build = h.build === null ? 'not built yet' : `build ${h.build.hash}${h.build.cached ? '' : ` (${h.build.ms} ms)`}`
  if (!deps.helperEnabled()) lines.push(`${HELPER_NAME}: disabled (setting helperEnabled)`)
  else if (h.pid !== null) {
    lines.push(`${HELPER_NAME}: running pid ${h.pid}, up ${duration(now - (h.startedAt ?? now))}, ${build}, restarts ${h.restarts}`)
  } else lines.push(`${HELPER_NAME}: ${h.phase}, ${build}, restarts ${h.restarts}`)
  if (h.lastExit !== null) {
    lines.push(`  last exit: code ${h.lastExit.code ?? '-'} signal ${h.lastExit.signal ?? '-'} ${ago(h.lastExit.at, now)}`)
  }
  if (h.lastError !== null) lines.push(`  last error (${ago(h.lastErrorAt, now)}): ${h.lastError}`)
  if (h.build?.logPath) lines.push(`  build log: ${h.build.logPath}`)
  lines.push(
    `bridge: ${b.sockets} helper connection(s), last pong ${ago(b.lastPongAt, now)}, ${b.commands} command(s), ${b.commandErrors} refused, ${b.unauthorized} unauthorized`,
  )
  lines.push(
    `model: ${m.ready ? 'ready' : 'starting'}, ${m.live ? 'live' : 'realtime reconnecting'}, ${m.rows} threads, ${m.visible} shown, ${m.interactions} request(s); last sweep ${ago(m.lastSweepAt, now)}${m.lastSweepMs === null ? '' : ` (${m.lastSweepMs} ms)`}`,
  )
  if (m.lastSweepError !== null) lines.push(`  sweep error: ${m.lastSweepError}`)
  const c = deps.counts()
  lines.push(`counts: needs ${c.needs} · error ${c.error} · done ${c.done} · running ${c.running} · queued ${c.queued}`)
  lines.push(`reads: ${m.rowReads} row page(s), ${m.detailReads} detail read(s); ${m.realtimeMessages} realtime + ${m.lifecycleEvents} lifecycle event(s)`)
  return lines.join('\n')
}

const STATE_LABEL: Record<NotchThread['state'], string> = {
  needs: 'NEEDS',
  error: 'ERROR',
  done: 'done',
  running: 'run',
  queued: 'queue',
  idle: 'idle',
}

export function snapshotText(snapshot: Snapshot, limit: number): string {
  const lines: string[] = []
  const c = snapshot.counts
  lines.push(
    `${snapshot.threads.length} thread(s) shown · needs ${c.needs} · error ${c.error} · done ${c.done} · running ${c.running} · queued ${c.queued}${snapshot.live ? '' : ' · OFFLINE'}`,
  )
  const byId = new Map(snapshot.threads.map((thread) => [thread.id, thread]))
  // Families in attention order: a root, then its shown descendants.
  const roots = snapshot.threads.filter((thread) => !byId.has(thread.parentId ?? '')).sort(compareThreads)
  const childrenOf = new Map<string, NotchThread[]>()
  for (const thread of snapshot.threads) {
    if (thread.parentId !== null && byId.has(thread.parentId)) {
      const list = childrenOf.get(thread.parentId) ?? []
      list.push(thread)
      childrenOf.set(thread.parentId, list)
    }
  }
  let printed = 0
  const print = (thread: NotchThread, indent: number) => {
    if (printed >= limit) return
    printed += 1
    const tag = thread.tag === null ? '' : `${thread.tag}: `
    const parts = [thread.projectName ?? thread.projectId, thread.providerLabel]
    if (thread.nowDoing !== null) parts.push(`${thread.nowDoing.kind} ${thread.nowDoing.subject}`.trim())
    if (thread.children.total > 0) {
      parts.push(`children ${thread.children.done}/${thread.children.total} done, ${thread.children.running} running, ${thread.children.needs} need you`)
    }
    if (thread.contextPercent !== null) parts.push(`ctx ${thread.contextPercent}%`)
    lines.push(`${'  '.repeat(indent)}[${STATE_LABEL[thread.state]}] ${tag}${thread.title} (${thread.id}) — ${parts.join(' · ')}`)
    const detail = thread.error ?? thread.preview
    if (detail !== null) lines.push(`${'  '.repeat(indent + 1)}${detail}`)
    for (const child of (childrenOf.get(thread.id) ?? []).sort(compareThreads)) print(child, indent + 1)
  }
  for (const root of roots) print(root, 0)
  if (printed < snapshot.threads.length) lines.push(`… ${snapshot.threads.length - printed} more (use --limit)`)
  if (snapshot.interactions.length > 0) {
    lines.push('requests:')
    for (const interaction of snapshot.interactions) {
      lines.push(`  ${interaction.kind} ${interaction.title} (thread ${interaction.threadId}, ${interaction.id})`)
    }
  }
  return lines.join('\n')
}

export async function doctorText(deps: CliDeps, signal?: AbortSignal): Promise<{ text: string; ok: boolean }> {
  const lines: string[] = []
  let ok = true
  const check = (good: boolean | 'warn', label: string, detail: string) => {
    if (good === false) ok = false
    lines.push(`${good === true ? 'ok  ' : good === 'warn' ? 'warn' : 'FAIL'}  ${label}: ${detail}`)
  }
  const version = await deps.bbVersion().catch(() => null)
  check(version !== null ? true : 'warn', 'bb', version === null ? 'version unknown' : `${version} (${BB_APP_BUNDLE_ID})`)
  check(await deps.tokenAvailable().catch(() => false), 'plugin token', 'readable via bb.sdk.plugins.token (value not shown)')

  const paths = deps.nativePaths()
  let executable: string | null = null
  if (paths === null) {
    check(false, 'native sources', 'native/Sources not found next to the plugin')
  } else {
    try {
      const info = await inspectBuild({ ...paths, signal })
      check(true, 'Swift toolchain', 'xcrun swiftc available')
      check(info.sources > 0, 'native sources', `${info.sources} Swift file(s), hash ${info.hash}`)
      check(
        info.built ? true : 'warn',
        'helper build',
        info.built ? info.appPath : `not built for ${info.hash} yet (the helper service builds it; see status)`,
      )
      if (info.built) executable = info.executable
    } catch (error) {
      check(false, 'Swift toolchain', error instanceof Error ? error.message : String(error))
    }
  }
  const h = deps.helperState
  check(
    !deps.helperEnabled() ? 'warn' : h.pid !== null ? true : 'warn',
    'helper process',
    !deps.helperEnabled() ? 'disabled in settings' : h.pid !== null ? `pid ${h.pid}` : `${h.phase}${h.lastError ? ` — ${h.lastError}` : ''}`,
  )
  const m = deps.modelStats()
  check(m.ready ? true : 'warn', 'thread model', `${m.rows} threads, ${m.visible} shown, ${m.live ? 'realtime live' : 'realtime reconnecting'}`)
  const b = deps.bridgeStats()
  check(b.sockets > 0 ? true : 'warn', 'bridge', `${b.sockets} helper connection(s)`)

  if (executable !== null && existsSync(executable)) {
    const result = await runSelftest(executable)
    let detail = result.output.split('\n').slice(0, 40).join('\n      ')
    try {
      const parsed = JSON.parse(result.output) as { screens?: unknown }
      if (Array.isArray(parsed.screens)) detail = `${parsed.screens.length} screen(s): ${JSON.stringify(parsed.screens)}`
    } catch {
      // plain text output
    }
    check(result.ok, 'selftest (notch screens)', detail === '' ? `exit ${result.exitCode}` : detail)
  } else {
    check('warn', 'selftest (notch screens)', 'skipped: helper not built')
  }
  return { text: [`${DISPLAY_NAME} doctor`, ...lines].join('\n'), ok }
}

export function createCli(deps: CliDeps) {
  return defineCli({
    name: CLI_NAME,
    summary: `Inspect and control the ${DISPLAY_NAME} notch companion and its native helper`,
    commands: {
      status: cliCommand({
        summary: 'Show the helper process, bridge connections, counts and realtime state',
        options: { json: { type: 'boolean', description: 'Print JSON' } },
        run: ({ options }) => {
          if (options.json) {
            return {
              exitCode: 0,
              stdout: JSON.stringify(
                {
                  helper: { enabled: deps.helperEnabled(), ...deps.helperState },
                  bridge: deps.bridgeStats(),
                  model: deps.modelStats(),
                  counts: deps.counts(),
                  live: deps.modelStats().live && deps.modelStats().ready,
                },
                null,
                2,
              ),
            }
          }
          return { exitCode: 0, stdout: statusText(deps) }
        },
      }),
      restart: cliCommand({
        summary: 'Restart the native helper (no rebuild unless the sources changed)',
        run: () => {
          deps.control.request('restart')
          return { exitCode: 0, stdout: `restart requested; check with: bb ${CLI_NAME} status` }
        },
      }),
      rebuild: cliCommand({
        summary: 'Recompile the native helper from source and restart it (returns at once)',
        run: () => {
          deps.control.request('rebuild')
          return {
            exitCode: 0,
            stdout: `rebuild requested; the helper restarts when the compile finishes. Follow with: bb ${CLI_NAME} status`,
          }
        },
      }),
      snapshot: cliCommand({
        summary: 'Print what the notch shows: threads in attention order and pending requests',
        options: {
          json: { type: 'boolean', description: 'Print the Snapshot JSON the helper receives' },
          limit: { type: 'integer', min: 1, max: 500, default: 30, description: 'Threads to print (1-500)' },
        },
        run: async ({ options }) => {
          const snapshot = await deps.snapshot()
          if (options.json) {
            return {
              exitCode: 0,
              stdout: JSON.stringify({ ...snapshot, threads: snapshot.threads.slice(0, options.limit) }, null, 2),
            }
          }
          return { exitCode: 0, stdout: snapshotText(snapshot, options.limit) }
        },
      }),
      doctor: cliCommand({
        summary: 'Check toolchain, token, bb version, helper build and notch screens (helper --selftest)',
        run: async (_input, ctx) => {
          const result = await doctorText(deps, ctx.signal)
          return { exitCode: result.ok ? 0 : 1, stdout: result.text }
        },
      }),
    },
  })
}
