// `bb domovoy status|doctor|restart|rebuild|snapshot|quiet|present` — for people and agents (SPEC §10.10).
// Every command returns quickly: restart / rebuild only signal the helper service. Owned by WP-2 (plugin-server);
// still to add: logs, demo, doctor checks for island / banners / hotkey clash / geometry (TODO(WP-2)).
import { existsSync } from 'node:fs'
import { cliCommand, defineCli } from '@get-bb/plugin-sdk'
import type { BridgeStats } from './bridge/http.ts'
import type { ModelCounters, SessionInputs } from './contract/seams.ts'
import { CONTRACT, type Family, type Snapshot } from './contract/v1.ts'
import { inspectBuild, runSelftest } from './helper/build.ts'
import type { HelperControl, HelperState } from './helper/supervise.ts'
import { nextMorning } from './actions/intents.ts'
import { BB_APP_BUNDLE_ID, CLI_NAME, DISPLAY_NAME, DISPLAY_NAME_EN, HELPER_NAME } from './shared/brand.ts'

export interface CliDeps {
  helperState: HelperState
  control: HelperControl
  counters(): ModelCounters
  bridgeStats(): BridgeStats
  snapshot(): Promise<Snapshot>
  helperEnabled(): boolean
  /** Paths for doctor; null when native sources are missing. */
  nativePaths(): { nativeDir: string; cacheDir: string; version: string } | null
  tokenAvailable(): Promise<boolean>
  bbVersion(): Promise<string | null>
  setSession(patch: Partial<SessionInputs>): Promise<SessionInputs>
  session(): SessionInputs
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
  const m = deps.counters()
  const b = deps.bridgeStats()
  const s = deps.session()
  const lines: string[] = []
  const build = h.build === null ? 'not built yet' : `build ${h.build.hash}${h.build.cached ? '' : ` (${h.build.ms} ms)`}`
  if (!deps.helperEnabled()) lines.push(`${HELPER_NAME}: disabled (setting enabled = false)`)
  else if (h.pid !== null) {
    lines.push(`${HELPER_NAME}: running pid ${h.pid}, up ${duration(now - (h.startedAt ?? now))}, ${build}, restarts ${h.restarts}`)
  } else lines.push(`${HELPER_NAME}: ${h.phase}, ${build}, restarts ${h.restarts}`)
  if (h.lastExit !== null) {
    lines.push(`  last exit: code ${h.lastExit.code ?? '-'} signal ${h.lastExit.signal ?? '-'} ${ago(h.lastExit.at, now)}`)
  }
  if (h.lastError !== null) lines.push(`  last error (${ago(h.lastErrorAt, now)}): ${h.lastError}`)
  if (h.build?.logPath) lines.push(`  build log: ${h.build.logPath}`)
  lines.push(`contract: ${CONTRACT}${b.hello === null ? '' : ` · helper ${b.hello.helper} says ${b.hello.contract}`}`)
  lines.push(
    `bridge: ${b.sockets} helper connection(s), ${b.intents} intent(s), ${b.intentErrors} refused, ${b.unauthorized} unauthorized, last ping ${ago(b.lastPingAt, now)}`,
  )
  if (b.hotkey !== null) lines.push(`hotkey: ${b.hotkey.chord} ${b.hotkey.ok ? 'registered' : `NOT registered (${b.hotkey.error ?? 'unknown'})`}`)
  if (b.hello?.geometry) {
    const g = b.hello.geometry
    lines.push(`geometry: ${g.mode}, screen ${g.screen.w}×${g.screen.h}, notch ${g.notch ? `${g.notch.w}×${g.notch.h}` : '—'}, menu bar ${g.menuBar}, ear ${g.ear}`)
  }
  lines.push(
    `model: ${m.ready ? 'ready' : 'starting'}, ${m.realtimeLive ? 'realtime live' : 'realtime reconnecting'}, rev ${m.rev}, ${m.threads} threads, ${m.families} families, ${m.requests} request(s); last sweep ${ago(m.lastSweepAt, now)}`,
  )
  if (m.lastSweepError !== null) lines.push(`  sweep error: ${m.lastSweepError}`)
  lines.push(
    `load: ${m.eventsPerSec.toFixed(2)} events/s, ${m.detailReadsPerSec.toFixed(2)} reads/s (${m.detailReadsQueued} queued, ${m.detailReadsDropped} dropped), ${m.patchesPerSec.toFixed(2)} patches/s`,
  )
  lines.push(`quiet: ${s.quietUntil ?? 'off'} · presenting: ${s.presenting ? 'on' : 'off'} · pinned: ${s.pinned ? 'on' : 'off'}`)
  return lines.join('\n')
}

function titleText(t: { tag: string | null; text: string }): string {
  return t.tag === null ? t.text : `${t.tag}: ${t.text}`
}

export function snapshotText(snapshot: Snapshot, limit: number): string {
  const lines: string[] = []
  const c = snapshot.counts
  lines.push(
    `rev ${snapshot.rev} · requests ${c.requests} · failed ${c.failed} · done ${c.done} · working ${c.working} (stalled ${c.stalled}) · idle ${c.idle}`,
  )
  const left = snapshot.ears.left
  const right = snapshot.ears.right
  lines.push(
    `ears: left ${left.kind}${'count' in left ? ` ${left.count}` : ''}${left.kind === 'needs' ? ` (${left.glyph})` : ''} · right ${right.kind}${'count' in right ? ` ${right.count}` : ''}${snapshot.ears.quiet ? ' · quiet' : ''}${snapshot.ears.fuel ? ` · fuel ${snapshot.ears.fuel}` : ''}`,
  )
  if (snapshot.requests.length > 0) {
    lines.push('requests (oldest first):')
    for (const r of snapshot.requests) {
      const from = r.breadcrumb.length > 0 ? ` ← ${r.breadcrumb.map((b) => titleText(b.title)).join(' › ')}` : ''
      const detail = r.kind === 'approval' ? ` ${r.approval.subject}${r.approval.danger ? ` DANGER:${r.approval.danger}` : ''}` : ''
      lines.push(`  [${r.kind}${detail}] ${titleText(r.title)}${from} (request ${r.id}, thread ${r.threadId})`)
    }
  }
  const families: Family[] = snapshot.families.slice(0, limit)
  if (families.length > 0) lines.push('families (ranked):')
  for (const f of families) {
    const parts = [f.project.name, f.lane]
    if (f.rollup !== null) parts.push(`${f.rollup.done}/${f.rollup.total}`)
    if (f.context !== null) parts.push(`ctx ${f.context}%`)
    lines.push(`  [${f.state}] ${titleText(f.title)} (${f.id}) — ${parts.join(' · ')}`)
    if (f.error !== null) lines.push(`    error: ${f.error.text}`)
    if (f.result !== null) lines.push(`    итог: ${f.result.line}`)
  }
  if (snapshot.families.length > families.length) lines.push(`… ${snapshot.families.length - families.length} more (use --limit)`)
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
        info.built ? info.appPath : `not built for ${info.hash} yet (the helper service builds it; log ${info.logPath})`,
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
  const m = deps.counters()
  check(m.ready ? true : 'warn', 'thread model', `${m.threads} threads, ${m.families} families, ${m.realtimeLive ? 'realtime live' : 'realtime reconnecting'}`)
  const b = deps.bridgeStats()
  check(b.sockets > 0 ? true : 'warn', 'bridge', `${b.sockets} helper connection(s)`)
  check(b.contractMismatches === 0 ? true : 'warn', 'contract', `${CONTRACT}${b.contractMismatches > 0 ? `, ${b.contractMismatches} mismatch(es) → rebuild` : ''}`)
  if (b.hotkey !== null && !b.hotkey.ok) check('warn', 'hotkey', `Сочетание ${b.hotkey.chord} занято — выберите другое в настройках`)

  if (executable !== null && existsSync(executable)) {
    const result = await runSelftest(executable)
    const last = result.output.split('\n').filter(Boolean).slice(-5).join('\n      ')
    check(result.ok, 'helper --selftest', last === '' ? `exit ${result.exitCode}` : last)
  } else {
    check('warn', 'helper --selftest', 'skipped: helper not built')
  }
  return { text: [`${DISPLAY_NAME} (${DISPLAY_NAME_EN}) doctor`, ...lines].join('\n'), ok }
}

export function createCli(deps: CliDeps) {
  return defineCli({
    name: CLI_NAME,
    summary: `Inspect and control ${DISPLAY_NAME_EN} («${DISPLAY_NAME}»), the notch companion, and its native helper`,
    commands: {
      status: cliCommand({
        summary: 'Show the helper process, contract, bridge, hotkey, geometry, model counters and quiet state',
        options: { json: { type: 'boolean', description: 'Print JSON' } },
        run: ({ options }) => {
          if (options.json) {
            return {
              exitCode: 0,
              stdout: JSON.stringify(
                {
                  contract: CONTRACT,
                  helper: { enabled: deps.helperEnabled(), ...deps.helperState },
                  bridge: deps.bridgeStats(),
                  model: deps.counters(),
                  session: deps.session(),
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
          return { exitCode: 0, stdout: 'Перезапускаю помощника' }
        },
      }),
      rebuild: cliCommand({
        summary: 'Recompile the native helper from source and restart it (returns at once)',
        run: () => {
          deps.control.request('rebuild')
          return { exitCode: 0, stdout: `Собираю помощника… проверка: bb ${CLI_NAME} status` }
        },
      }),
      snapshot: cliCommand({
        summary: 'Print what the helper sees: ears, pending requests and ranked families',
        options: {
          json: { type: 'boolean', description: 'Print the Snapshot JSON the helper receives' },
          limit: { type: 'integer', min: 1, max: 60, default: 30, description: 'Families to print (1-60)' },
        },
        run: async ({ options }) => {
          const snapshot = await deps.snapshot()
          if (options.json) {
            return { exitCode: 0, stdout: JSON.stringify({ ...snapshot, families: snapshot.families.slice(0, options.limit) }, null, 2) }
          }
          return { exitCode: 0, stdout: snapshotText(snapshot, options.limit) }
        },
      }),
      quiet: cliCommand({
        summary: 'Тишина: no sounds or signals for 1 hour, until 09:00, or off',
        positionals: [{ name: 'until', description: '1h | morning | off', required: true }],
        run: async ({ positionals }) => {
          const value = positionals.until
          if (!['1h', 'morning', 'off'].includes(value)) return { exitCode: 2, stdout: 'usage: quiet 1h|morning|off' }
          const now = deps.now?.() ?? Date.now()
          const until = value === 'off' ? null : value === '1h' ? now + 3_600_000 : nextMorning(now)
          await deps.setSession({ quietUntil: until === null ? null : new Date(until).toISOString() })
          return { exitCode: 0, stdout: until === null ? 'Тишина выключена' : `Тишина до ${new Date(until).toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit' })}` }
        },
      }),
      present: cliCommand({
        summary: 'Режим показа: hide thread texts in the notch (on|off)',
        positionals: [{ name: 'state', description: 'on | off', required: true }],
        run: async ({ positionals }) => {
          const value = positionals.state
          if (value !== 'on' && value !== 'off') return { exitCode: 2, stdout: 'usage: present on|off' }
          await deps.setSession({ presenting: value === 'on' })
          return { exitCode: 0, stdout: value === 'on' ? 'Режим показа: тексты скрыты' : 'Режим показа выключен' }
        },
      }),
      doctor: cliCommand({
        summary: 'Check toolchain, token, bb version, helper build, contract, bridge and the helper --selftest',
        run: async (_input, ctx) => {
          const result = await doctorText(deps, ctx.signal)
          return { exitCode: result.ok ? 0 : 1, stdout: result.text }
        },
      }),
    },
  })
}
