// `bb domovoy …` (SPEC §10.10): status · doctor · restart · rebuild · logs · quiet · present · snapshot · demo.
// For people and agents. Every handler answers within 2 s (P0-22): restart / rebuild only signal the helper service,
// doctor runs its checks in parallel, each under its own time budget. Copy follows the plugin language (§8 «CLI /
// doctor»). Owned by WP-2 (plugin-server).
import { readFile } from 'node:fs/promises'
import { cliCommand, defineCli } from '@get-bb/plugin-sdk'
import type { SessionStore } from './actions/session.ts'
import { hhmm } from './actions/session.ts'
import type { BridgeStats } from './bridge/http.ts'
import type { ModelCounters } from './contract/seams.ts'
import { CONTRACT, EXIT_CODES, type Family, type Lang, type Snapshot } from './contract/v1.ts'
import { buildLogPath, buildLogs, compilerIdentity, inspectBuild, swiftVersionOk } from './helper/build.ts'
import type { NativePaths } from './helper/service.ts'
import type { HelperControl, HelperState } from './helper/supervise.ts'
import { BB_APP_BUNDLE_ID, CLI_NAME, DISPLAY_NAME, DISPLAY_NAME_EN, HELPER_NAME } from './shared/brand.ts'
import { withTimeout } from './shared/schedule.ts'
import { plural } from './model/format.ts'
import type { UsageStatus } from './usage/meters.ts'

// ---------------------------------------------------------------------------------------------------------------
// Copy (SPEC §8 «CLI / doctor (TS side)» + the CLI's own confirmations)

const COPY = {
  'cli.building': ['Собираю помощника… журнал: {path}', 'Building the helper… log: {path}'],
  'cli.clt': ['Нужны Command Line Tools: xcode-select --install', 'Install Command Line Tools: xcode-select --install'],
  'cli.buildFailed': ['Сборка не удалась — журнал: {path}', 'Build failed — log: {path}'],
  'cli.running': ['Помощник работает · pid {pid} · {uptime}', 'Helper running · pid {pid} · {uptime}'],
  'cli.island': [
    'island тоже рисует в чёлке. Чтобы не было двух чёлок, отключите его на время пробы: bb plugin disable island',
    'island also draws in the notch. To avoid two notches, disable it during the trial: bb plugin disable island',
  ],
  'cli.bbBanners': [
    'Уведомления bb дублируют Домового. Можно понизить канал: bb push-notifications (вручную)',
    "bb's banners duplicate Domovoy. You can lower that channel manually",
  ],
  'cli.restarting': ['Перезапускаю помощника', 'Restarting the helper'],
  'quiet.until': ['Тишина до {time}', 'Quiet until {time}'],
  'quiet.offDone': ['Тишина выключена', 'Quiet is off'],
  'present.on': ['Режим показа: тексты скрыты', 'Presenting: text hidden'],
  'present.offDone': ['Режим показа выключен', 'Presenting mode is off'],
  'err.hotkeyTaken': ['Сочетание {chord} занято — выберите другое в настройках', '{chord} is taken — pick another in Settings'],
  'demo.on': ['Демо «{name}»: помощник показывает сценарий, настоящие треды не трогаются. Выключить: bb domovoy demo off', 'Demo "{name}": the helper shows a script; real threads are untouched. Stop: bb domovoy demo off'],
  'demo.off': ['Демо выключено', 'Demo is off'],
  'demo.unknown': ['Нет сценария «{name}». Есть: {list}', 'No scenario "{name}". Available: {list}'],
  'demo.missing': ['Демо-сценарии не подключены в этой сборке', 'Demo scenarios are not wired into this build'],
} as const satisfies Record<string, readonly [string, string]>

export type CopyKey = keyof typeof COPY

export function cliText(lang: Lang, key: CopyKey, args: Record<string, string | number> = {}): string {
  const template = COPY[key][lang === 'en' ? 1 : 0]
  return template.replace(/\{(\w+)\}/g, (match, name: string) => (name in args ? String(args[name]) : match))
}

// ---------------------------------------------------------------------------------------------------------------
// Dependencies

export interface DemoControl {
  actions?(): string[]
  scenarios(): Promise<readonly string[]>
  current(): string | null
  /** Starts a scenario; resolves false for an unknown name. */
  start(name: string): Promise<boolean>
  stop(): void
}

export interface CliDeps {
  lang(): Lang
  helperState: HelperState
  control: HelperControl
  helperEnabled(): boolean
  counters(): ModelCounters
  bridgeStats(): BridgeStats
  usageStatus(): UsageStatus
  /** The current snapshot (waits a bounded time for the first sweep). */
  snapshot(): Promise<Snapshot>
  session: SessionStore
  nativePaths(): NativePaths | null
  tokenAvailable(): Promise<boolean>
  bbVersion(): Promise<string | null>
  /** Installed plugins (id, enabled) for the island / banner recommendations. */
  plugins(): Promise<Array<{ id: string; enabled: boolean }>>
  /** The last `n` helper log lines (bb's plugin log, else the lines kept since this load). */
  helperLines(n: number): Promise<string[]>
  /** `bb domovoy demo` (WP-7's scenarios); null while no demo is wired into server.ts. */
  demo: DemoControl | null
  now?(): number
}

/** Each doctor check answers within this (they run in parallel), so `doctor` stays far below 2 s. */
const CHECK_BUDGET_MS = 900

function counted(lang: Lang, n: number, ru: [string, string, string], en: [string, string]): string {
  const category = plural(lang, n)
  const noun = lang === 'ru' ? ru[category === 'one' ? 0 : category === 'few' ? 1 : 2] : en[category === 'one' ? 0 : 1]
  return `${n} ${noun}`
}

function ago(lang: Lang, at: number | null, now: number): string {
  if (at === null) return lang === 'en' ? 'never' : 'никогда'
  const seconds = Math.max(0, Math.round((now - at) / 1000))
  if (seconds < 90) return lang === 'en' ? `${seconds} s ago` : `${seconds} с назад`
  const minutes = Math.round(seconds / 60)
  if (minutes < 90) return lang === 'en' ? `${minutes} min ago` : `${minutes} мин назад`
  return lang === 'en' ? `${Math.round(minutes / 60)} h ago` : `${Math.round(minutes / 60)} ч назад`
}

function duration(lang: Lang, ms: number): string {
  const seconds = Math.round(ms / 1000)
  if (seconds < 90) return lang === 'en' ? `${seconds} s` : `${seconds} с`
  const minutes = Math.round(seconds / 60)
  if (minutes < 90) return lang === 'en' ? `${minutes} min` : `${minutes} мин`
  const hours = Math.floor(minutes / 60)
  return lang === 'en' ? `${hours} h ${minutes % 60} min` : `${hours} ч ${minutes % 60} мин`
}

// ---------------------------------------------------------------------------------------------------------------
// status

export function statusJson(deps: CliDeps): Record<string, unknown> {
  const h = deps.helperState
  const now = deps.now?.() ?? Date.now()
  return {
    contract: CONTRACT,
    helper: {
      enabled: deps.helperEnabled(),
      phase: h.phase,
      pid: h.pid,
      uptimeMs: h.pid === null || h.startedAt === null ? null : now - h.startedAt,
      restarts: h.restarts,
      build: h.build === null ? null : { hash: h.build.hash, cached: h.build.cached, ms: h.build.ms, logPath: h.build.logPath },
      lastExit: h.lastExit,
      lastError: h.lastError,
      lastErrorAt: h.lastErrorAt,
      buildFailure: h.buildFailure,
      droppedLines: h.droppedLines,
      rebuildRequested: deps.control.rebuildPending(),
    },
    bridge: deps.bridgeStats(),
    model: deps.counters(),
    usage: deps.usageStatus(),
    session: deps.session.get(),
    demo: deps.demo?.current() ?? null,
    demoActions: deps.demo?.actions?.() ?? [],
  }
}

export function statusText(deps: CliDeps): string {
  const lang = deps.lang()
  const L = (ru: string, en: string) => (lang === 'en' ? en : ru)
  const now = deps.now?.() ?? Date.now()
  const h = deps.helperState
  const m = deps.counters()
  const b = deps.bridgeStats()
  const u = deps.usageStatus()
  const s = deps.session.get()
  const lines: string[] = []
  const build = h.build === null ? L('ещё не собран', 'not built yet') : `${L('сборка', 'build')} ${h.build.hash}`
  if (!deps.helperEnabled()) lines.push(L(`${HELPER_NAME}: выключен (настройка «Показывать Домового в чёлке»)`, `${HELPER_NAME}: off (setting enabled = false)`))
  else if (h.pid !== null) {
    lines.push(`${cliText(lang, 'cli.running', { pid: h.pid, uptime: duration(lang, now - (h.startedAt ?? now)) })} · ${build} · ${L('перезапусков', 'restarts')} ${h.restarts}`)
  } else lines.push(`${HELPER_NAME}: ${h.phase} · ${build} · ${L('перезапусков', 'restarts')} ${h.restarts}`)
  if (h.lastExit !== null) {
    lines.push(`  ${L('последний выход', 'last exit')}: code ${h.lastExit.code ?? '-'} signal ${h.lastExit.signal ?? '-'} ${ago(lang, h.lastExit.at, now)}`)
    for (const line of h.lastExit.stderr.slice(-5)) lines.push(`    ${line.slice(0, 200)}`)
  }
  if (h.lastError !== null) lines.push(`  ${L('последняя ошибка', 'last error')} (${ago(lang, h.lastErrorAt, now)}): ${h.lastError}`)
  if (h.buildFailure !== null) {
    lines.push(`  ${cliText(lang, 'cli.buildFailed', { path: h.buildFailure.logPath ?? '—' })}`)
    for (const line of h.buildFailure.tail.slice(-5)) lines.push(`    ${line.slice(0, 200)}`)
  } else if (h.build?.logPath) lines.push(`  ${L('журнал сборки', 'build log')}: ${h.build.logPath}`)
  lines.push(`${L('контракт', 'contract')}: ${CONTRACT}${b.hello === null ? '' : ` · ${L('помощник', 'helper')} ${b.hello.helper} ${b.hello.contract}`}`)
  lines.push(
    `${L('мост', 'bridge')}: ${counted(lang, b.sockets, ['подключение', 'подключения', 'подключений'], ['connection', 'connections'])} · ${counted(lang, b.intents, ['намерение', 'намерения', 'намерений'], ['intent', 'intents'])} (${counted(lang, b.intentErrors, ['отказ', 'отказа', 'отказов'], ['refused', 'refused'])}) · 401: ${b.unauthorized + 0} · ping ${ago(lang, b.lastPingAt, now)}${deps.demo?.current() ? ` · demo ${deps.demo.current()}` : ''}`,
  )
  if (b.hotkey !== null) {
    lines.push(
      `${L('горячая клавиша', 'hotkey')}: ${b.hotkey.chord} ${b.hotkey.ok ? L('зарегистрирована', 'registered') : `— ${cliText(lang, 'err.hotkeyTaken', { chord: b.hotkey.chord })}${b.hotkey.error ? ` (${b.hotkey.error})` : ''}`}`,
    )
  }
  if (b.hello?.geometry) {
    const g = b.hello.geometry
    lines.push(
      `${L('геометрия', 'geometry')}: ${g.mode}, ${L('экран', 'screen')} ${g.screen.w}×${g.screen.h}@${g.screen.scale}x, ${L('чёлка', 'notch')} ${g.notch ? `${g.notch.w}×${g.notch.h}` : '—'}, M ${g.menuBar}, G ${g.gap ?? '—'}, E ${g.ear}`,
    )
  }
  lines.push(
    `${L('модель', 'model')}: ${m.ready ? L('готова', 'ready') : L('запускается', 'starting')}, ${m.realtimeLive ? 'realtime live' : 'realtime reconnecting'}, rev ${m.rev}, ${counted(lang, m.threads, ['тред', 'треда', 'тредов'], ['thread', 'threads'])}, ${counted(lang, m.families, ['семья', 'семьи', 'семей'], ['family', 'families'])}, ${counted(lang, m.requests, ['запрос', 'запроса', 'запросов'], ['request', 'requests'])}; ${L('обход', 'sweep')} ${ago(lang, m.lastSweepAt, now)}`,
  )
  if (m.lastSweepError !== null) lines.push(`  ${L('ошибка обхода', 'sweep error')}: ${m.lastSweepError}`)
  lines.push(
    `${L('нагрузка', 'load')}: ${m.eventsPerSec.toFixed(2)} events/s · ${m.detailReadsPerSec.toFixed(2)} reads/s (${m.detailReadsQueued} queued, ${m.detailReadsDropped} dropped) · ${m.patchesPerSec.toFixed(2)} patches/s · wire ${b.wirePatchesPerSec.toFixed(2)}/s`,
  )
  lines.push(`${L('лимиты', 'meters')}: ${u.availability}${u.availability === 'ok' ? ` (${u.meters})` : ''}${u.lastError ? ` — ${u.lastError.slice(0, 120)}` : ''}`)
  const quiet = s.quietUntil === null ? L('выкл', 'off') : cliText(lang, 'quiet.until', { time: hhmm(Date.parse(s.quietUntil)) })
  lines.push(`${L('тишина', 'quiet')}: ${quiet} · ${L('режим показа', 'presenting')}: ${s.presenting ? L('вкл', 'on') : L('выкл', 'off')} · ${L('не закрывать', 'pinned')}: ${s.pinned ? L('вкл', 'on') : L('выкл', 'off')}`)
  return lines.join('\n')
}

// ---------------------------------------------------------------------------------------------------------------
// snapshot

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
    const parts: string[] = [f.project.name, f.lane]
    if (f.rollup !== null) parts.push(`${f.rollup.done}/${f.rollup.total}`)
    if (f.context !== null) parts.push(`ctx ${f.context}%`)
    lines.push(`  [${f.state}] ${titleText(f.title)} (${f.id}) — ${parts.join(' · ')}`)
    if (f.error !== null) lines.push(`    error: ${f.error.text.slice(0, 200)}`)
    if (f.result !== null) lines.push(`    итог: ${f.result.line}`)
  }
  if (snapshot.families.length > families.length) lines.push(`… ${snapshot.families.length - families.length} more (use --limit)`)
  if (snapshot.usage !== null && snapshot.usage.length > 0) {
    lines.push(`usage: ${snapshot.usage.slice(0, 4).map((u) => `${u.providerName} ${u.window} ${u.usedPercent}%`).join(' · ')}`)
  }
  return lines.join('\n')
}

// ---------------------------------------------------------------------------------------------------------------
// doctor

type Mark = 'ok' | 'warn' | 'fail' | 'note'
interface Check {
  mark: Mark
  label: string
  detail: string
}

async function budget<T>(work: () => Promise<T>, fallback: T, ms = CHECK_BUDGET_MS): Promise<T> {
  try {
    return await withTimeout(work(), ms, 'check')
  } catch {
    return fallback
  }
}

export async function doctorChecks(deps: CliDeps): Promise<Check[]> {
  const lang = deps.lang()
  const L = (ru: string, en: string) => (lang === 'en' ? en : ru)
  const pending = L('не успел проверить за отведённое время', 'no answer in time')

  const [bbVersion, token, toolchain, build, plugins] = await Promise.all([
    budget(() => deps.bbVersion(), null),
    budget(() => deps.tokenAvailable(), false),
    budget<{ ok: boolean; version: string | null }>(
      async () => {
        try {
          const identity = await compilerIdentity()
          return { ok: swiftVersionOk(identity), version: identity.split('\n')[0] ?? identity }
        } catch {
          return { ok: false, version: '' }
        }
      },
      { ok: false, version: null },
    ),
    budget(async () => {
      const paths = deps.nativePaths()
      if (paths === null) return null
      const info = await inspectBuild(paths)
      const logs = await buildLogs(paths.cacheDir)
      return { ...info, lastLog: logs[0]?.path ?? null }
    }, undefined),
    budget(() => deps.plugins(), null),
  ])

  const checks: Check[] = []
  const add = (mark: Mark, label: string, detail: string) => checks.push({ mark, label, detail })

  add(bbVersion === null ? 'warn' : 'ok', 'bb', bbVersion === null ? L('версия неизвестна', 'version unknown') : `${bbVersion} (${BB_APP_BUNDLE_ID})`)
  add(token ? 'ok' : 'fail', L('токен плагина', 'plugin token'), L('читается через bb.sdk.plugins.token (значение не показываю)', 'readable via bb.sdk.plugins.token (value not shown)'))
  add(
    toolchain.ok ? 'ok' : toolchain.version === null ? 'warn' : 'fail',
    'Command Line Tools / Swift',
    toolchain.ok
      ? (toolchain.version ?? '')
      : toolchain.version === null
        ? pending
        : toolchain.version === ''
          ? cliText(lang, 'cli.clt')
          : `${toolchain.version} — Swift ≥ 5.10`,
  )

  const h = deps.helperState
  if (deps.nativePaths() === null) add('fail', L('исходники помощника', 'helper sources'), 'native/Sources not found')
  else if (build === undefined) add('warn', L('сборка помощника', 'helper build'), pending)
  else if (build !== null) {
    add(
      build.built ? 'ok' : 'warn',
      L('сборка помощника', 'helper build'),
      build.built
        ? `${build.hash} · ${build.sources} Swift · ${build.appPath}`
        : L(`для ${build.hash} ещё не собран (служба соберёт; журнал ${build.logPath})`, `not built for ${build.hash} yet (the service builds it; log ${build.logPath})`),
    )
    if (build.lastLog !== null) add('note', L('журнал сборки', 'build log'), build.lastLog)
    // The connected helper names its build hash in hello; a different one means it runs older sources.
    const running = deps.bridgeStats().hello?.helper ?? null
    if (running !== null && running !== 'dev' && running !== build.hash) {
      add(
        'warn',
        L('версия помощника', 'helper version'),
        L(
          `работает сборка ${running}, исходники уже ${build.hash} — bb domovoy rebuild`,
          `running build ${running}, sources are at ${build.hash} — bb domovoy rebuild`,
        ),
      )
    }
  }
  if (h.buildFailure !== null) {
    const tail = h.buildFailure.tail.filter((line) => /error:/.test(line)).slice(0, 2)
    add(
      'fail',
      L('последняя сборка', 'last build'),
      `${cliText(lang, 'cli.buildFailed', { path: h.buildFailure.logPath ?? '—' })}${tail.length > 0 ? ` · ${tail.join(' | ').slice(0, 300)}` : ''}`,
    )
  }

  const now = deps.now?.() ?? Date.now()
  if (!deps.helperEnabled()) add('warn', L('помощник', 'helper'), L('выключен в настройках', 'off in settings'))
  else if (h.pid !== null) add('ok', L('помощник', 'helper'), cliText(lang, 'cli.running', { pid: h.pid, uptime: duration(lang, now - (h.startedAt ?? now)) }))
  else {
    const tail = h.lastExit?.stderr.slice(-2).join(' | ')
    add('fail', L('помощник', 'helper'), `${h.phase}${h.lastError ? ` — ${h.lastError}` : ''}${tail ? ` · stderr: ${tail.slice(0, 300)}` : ''}`)
  }

  const b = deps.bridgeStats()
  add(b.sockets > 0 ? 'ok' : 'warn', L('мост (WebSocket)', 'bridge (WebSocket)'), `${counted(lang, b.sockets, ['подключение', 'подключения', 'подключений'], ['connection', 'connections'])}`)
  const helperContract = b.hello?.contract ?? null
  // P0-23: a helper on another contract major gets `bye`, exits 65 and is rebuilt; doctor says so.
  const exited65 = h.lastExit?.code === EXIT_CODES.contractMismatch
  const contractOk = helperContract === null || helperContract === CONTRACT
  add(
    contractOk && !exited65 && b.contractMismatches === 0 ? 'ok' : contractOk ? 'warn' : 'fail',
    L('контракт', 'contract'),
    `${CONTRACT}${helperContract === null ? '' : ` · ${L('помощник', 'helper')}: ${helperContract}`}${
      b.contractMismatches > 0 || exited65
        ? ` · ${L('помощник говорил на другом контракте (выход 65) → пересобран', 'the helper spoke another contract (exit 65) → rebuilt')}${b.contractMismatches > 0 ? ` ×${b.contractMismatches}` : ''}`
        : ''
    }`,
  )
  if (b.hotkey === null) add('warn', L('горячая клавиша', 'hotkey'), L('помощник ещё не сообщил', 'not reported by the helper yet'))
  else if (b.hotkey.ok) add('ok', L('горячая клавиша', 'hotkey'), `${b.hotkey.chord} ${L('зарегистрирована', 'registered')}`)
  else add('fail', L('горячая клавиша', 'hotkey'), cliText(lang, 'err.hotkeyTaken', { chord: b.hotkey.chord }))
  const g = b.hello?.geometry ?? null
  if (g === null) add('warn', L('геометрия', 'geometry'), L('помощник ещё не сообщил', 'not reported by the helper yet'))
  else {
    add(
      'ok',
      L('геометрия', 'geometry'),
      `${g.mode} · ${L('чёлка', 'notch')} ${g.notch ? `${g.notch.w}×${g.notch.h}` : '—'} · M ${g.menuBar} · G ${g.gap ?? L('неизвестно (P0)', 'unknown (P0)')} · E ${g.ear}`,
    )
  }

  const u = deps.usageStatus()
  add(
    u.availability === 'ok' ? 'ok' : u.availability === 'off' ? 'note' : 'warn',
    'provider-usage-local',
    u.availability === 'ok'
      ? counted(lang, u.meters, ['окно лимитов', 'окна лимитов', 'окон лимитов'], ['usage window', 'usage windows'])
      : u.availability === 'off'
        ? L('лимиты выключены в настройках', 'meters are off in settings')
        : u.availability === 'unknown'
          ? L('ещё не опрашивался', 'not polled yet')
          : L(`недоступен — лимиты скрыты (${u.lastError?.slice(0, 120) ?? ''})`, `unavailable — meters hidden (${u.lastError?.slice(0, 120) ?? ''})`),
  )

  const m = deps.counters()
  add(
    m.ready && m.realtimeLive ? 'ok' : 'warn',
    L('события bb', 'bb events'),
    `${m.realtimeLive ? 'thread:changed live' : L('подписка переподключается (работает обход раз в 5 мин)', 'subscription reconnecting (5-min sweep keeps it fresh)')} · ${m.eventsPerSec.toFixed(2)} events/s · ${L('обход', 'sweep')} ${ago(lang, m.lastSweepAt, now)}`,
  )

  if (plugins === null) add('note', L('другие плагины', 'other plugins'), pending)
  else {
    if (plugins.some((p) => p.id === 'island' && p.enabled)) add('warn', 'island', cliText(lang, 'cli.island'))
    if (plugins.some((p) => p.id === 'push-notifications' && p.enabled)) add('note', L('уведомления bb', 'bb banners'), cliText(lang, 'cli.bbBanners'))
  }
  return checks
}

export async function doctorText(deps: CliDeps): Promise<{ text: string; ok: boolean }> {
  const lang = deps.lang()
  const checks = await doctorChecks(deps)
  const marks: Record<Mark, string> = { ok: 'ok  ', warn: 'warn', fail: 'FAIL', note: '·   ' }
  const lines = checks.map((c) => `${marks[c.mark]}  ${c.label}: ${c.detail}`)
  const footer =
    lang === 'en'
      ? 'Doctor only recommends; it changes no plugin and no bb setting.'
      : 'Доктор только советует: он не меняет ни плагины, ни настройки bb.'
  return {
    text: [`${DISPLAY_NAME} (${DISPLAY_NAME_EN}) — doctor`, ...lines, footer].join('\n'),
    ok: !checks.some((c) => c.mark === 'fail'),
  }
}

// ---------------------------------------------------------------------------------------------------------------
// commands

export function createCli(deps: CliDeps) {
  return defineCli({
    name: CLI_NAME,
    summary: `${DISPLAY_NAME_EN} («${DISPLAY_NAME}»), the bb notch companion: status, diagnostics and the native helper`,
    commands: {
      status: cliCommand({
        summary: 'Helper process, build, contract, bridge, hotkey, geometry, model load counters, meters, quiet state',
        options: { json: { type: 'boolean', description: 'Print JSON (counters for P0-24 load checks)' } },
        run: ({ options }) =>
          options.json ? { exitCode: 0, stdout: JSON.stringify(statusJson(deps), null, 2) } : { exitCode: 0, stdout: statusText(deps) },
      }),
      doctor: cliCommand({
        summary: 'Check toolchain, build log, helper, contract, socket, hotkey, geometry, meters, events, island; recommends only',
        run: async () => {
          const result = await doctorText(deps)
          return { exitCode: result.ok ? 0 : 1, stdout: result.text }
        },
      }),
      restart: cliCommand({
        summary: 'Respawn the native helper (async; no rebuild unless the sources changed)',
        run: () => {
          deps.control.request('restart')
          return { exitCode: 0, stdout: cliText(deps.lang(), 'cli.restarting') }
        },
      }),
      rebuild: cliCommand({
        summary: 'Recompile the native helper from source and restart it (returns at once; see the build log)',
        run: async () => {
          deps.control.request('rebuild')
          const paths = deps.nativePaths()
          const path = paths === null ? '—' : buildLogPath(paths.cacheDir, 'current')
          return { exitCode: 0, stdout: cliText(deps.lang(), 'cli.building', { path }) }
        },
      }),
      logs: cliCommand({
        summary: 'Recent helper log lines (kept in memory), or the last build log with --build',
        options: {
          n: { type: 'integer', short: 'n', min: 1, max: 2000, default: 200, description: 'Lines to print (1-2000)' },
          build: { type: 'boolean', description: 'Print the newest build log instead' },
        },
        run: async ({ options }) => {
          if (options.build) {
            const paths = deps.nativePaths()
            const newest = paths === null ? undefined : (await buildLogs(paths.cacheDir))[0]
            if (newest === undefined) return { exitCode: 1, stdout: deps.lang() === 'en' ? 'No build log yet' : 'Журнала сборки пока нет' }
            const text = await readFile(newest.path, 'utf8').catch(() => '')
            return { exitCode: 0, stdout: [`# ${newest.path}`, ...text.split('\n').slice(-options.n)].join('\n') }
          }
          const lines = await deps.helperLines(options.n)
          return { exitCode: 0, stdout: lines.length > 0 ? lines.join('\n') : deps.lang() === 'en' ? 'No helper lines yet' : 'Строк помощника пока нет' }
        },
      }),
      quiet: cliCommand({
        summary: 'Тишина: no sounds, nods, alerts or toasts for 1 hour, until 09:00, or off (the ears keep updating)',
        positionals: [{ name: 'until', description: '1h | morning | off', required: true }],
        run: async ({ positionals }) => {
          const value = positionals.until
          if (value !== '1h' && value !== 'morning' && value !== 'off') return { exitCode: 2, stdout: 'usage: bb domovoy quiet 1h|morning|off' }
          const { until } = await deps.session.setQuiet(value)
          const lang = deps.lang()
          return { exitCode: 0, stdout: until === null ? cliText(lang, 'quiet.offDone') : cliText(lang, 'quiet.until', { time: hhmm(until) }) }
        },
      }),
      present: cliCommand({
        summary: 'Режим показа: hide thread texts in the notch (on|off); cues are muted',
        positionals: [{ name: 'state', description: 'on | off', required: true }],
        run: async ({ positionals }) => {
          const value = positionals.state
          if (value !== 'on' && value !== 'off') return { exitCode: 2, stdout: 'usage: bb domovoy present on|off' }
          await deps.session.update({ presenting: value === 'on' })
          return { exitCode: 0, stdout: cliText(deps.lang(), value === 'on' ? 'present.on' : 'present.offDone') }
        },
      }),
      snapshot: cliCommand({
        summary: 'What the helper sees: ears, pending requests (ids for agents), ranked families',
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
      demo: cliCommand({
        summary: 'QA only: feed the helper a scripted scenario (no real threads are touched), or "off"',
        positionals: [{ name: 'scenario', description: 'a scenario name, or off', required: true }],
        run: async ({ positionals }) => {
          const lang = deps.lang()
          const demo = deps.demo
          if (demo === null) return { exitCode: 1, stdout: cliText(lang, 'demo.missing') }
          const name = positionals.scenario
          if (name === 'off') {
            const changed = demo.current() !== null
            demo.stop()
            if (changed && deps.helperState.phase === 'running') deps.control.request('restart')
            return { exitCode: 0, stdout: cliText(lang, 'demo.off') }
          }
          if (!(await demo.start(name))) {
            return { exitCode: 2, stdout: cliText(lang, 'demo.unknown', { name, list: (await demo.scenarios()).join(', ') }) }
          }
          if (deps.helperState.phase === 'running') deps.control.request('restart')
          return { exitCode: 0, stdout: cliText(lang, 'demo.on', { name }) }
        },
      }),
    },
  })
}
