// `bb domovoy …` timing (SPEC §10.10, P0-22): no handler blocks for more than 2 s, even when everything it asks
// hangs — bb, the token, the plugin list, the model's first sweep. `rebuild` only signals the service and answers in
// < 1 s with the build log path. Also the text of `status` / `snapshot` / `logs` and the RU / EN copy.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { SessionStore } from '../../src/actions/session.ts'
import type { BridgeStats } from '../../src/bridge/http.ts'
import { cliText, createCli, snapshotText, type CliDeps } from '../../src/cli.ts'
import { snapshotBusy } from '../../src/contract/fixtures.ts'
import { HelperControl, initialHelperState } from '../../src/helper/supervise.ts'
import { CLI_NAME, PLUGIN_ID } from '../../src/shared/brand.ts'
import type { UsageStatus } from '../../src/usage/meters.ts'
import { memoryKv, stubModel } from './support.ts'

const never = <T>(): Promise<T> => new Promise<T>(() => undefined)

const bridgeStats: BridgeStats = {
  sockets: 0,
  messagesSent: 0,
  unauthorized: 0,
  contractMismatches: 0,
  helperLogDropped: 0,
  lastPingAt: null,
  hello: null,
  hotkey: { chord: 'ctrl+option+k', ok: false, error: 'taken' },
  presence: null,
  viewport: null,
  patchesSent: 0,
  patchesMerged: 0,
  snapshotsSent: 0,
  transientsSent: 0,
  wirePatchesPerSec: 0,
  connectedAt: null,
  intents: 0,
  intentErrors: 0,
  lastIntentAt: null,
}
const usage: UsageStatus = { availability: 'missing', meters: 0, lastPollAt: null, lastError: 'plugin not found', polls: 1 }

async function setup(overrides: Partial<CliDeps> = {}) {
  const host = createFakePluginHost({ pluginId: PLUGIN_ID })
  const session = new SessionStore(memoryKv())
  await session.load()
  const control = new HelperControl()
  const helperState = initialHelperState()
  const model = stubModel()
  let lang: 'ru' | 'en' = 'ru'
  const deps: CliDeps = {
    lang: () => lang,
    helperState,
    control,
    helperEnabled: () => true,
    counters: () => model.counters(),
    bridgeStats: () => bridgeStats,
    usageStatus: () => usage,
    snapshot: async () => model.snapshot(),
    session,
    nativePaths: () => ({ nativeDir: '/nonexistent/native', cacheDir: '/nonexistent/cache', version: '0.1.0' }),
    tokenAvailable: async () => true,
    bbVersion: async () => '0.52.0',
    plugins: async () => [
      { id: 'domovoy', enabled: true },
      { id: 'island', enabled: true },
    ],
    helperLines: async () => [],
    demo: null,
    ...overrides,
  }
  host.bb.cli.register(createCli(deps))
  const run = async (argv: string[]) => {
    const started = Date.now()
    const result = await host.harness.behavior.runCli(argv)
    return { ...result, ms: Date.now() - started }
  }
  return { host, run, control, helperState, session, setLang: (l: 'ru' | 'en') => (lang = l) }
}

describe('CLI timing (P0-22: no handler > 2 s)', () => {
  it('doctor answers within 2 s while bb, the token check and the plugin list all hang', async () => {
    const t = await setup({ bbVersion: never, tokenAvailable: never, plugins: never })
    const result = await t.run(['doctor'])
    assert.ok(result.ms < 2_000, `doctor took ${result.ms} ms`)
    assert.match(result.stdout ?? '', /не успел проверить|версия неизвестна/)
    assert.match(result.stdout ?? '', /Сочетание ctrl\+option\+k занято — выберите другое в настройках/)
    assert.match(result.stdout ?? '', /Доктор только советует/)
    await t.host.harness.lifecycle.dispose()
  })

  it('snapshot gives up waiting for a slow first sweep within 2 s (the server bounds it at 1.5 s)', async () => {
    const t = await setup({
      snapshot: async () => {
        await new Promise((resolve) => setTimeout(resolve, 1_500))
        return snapshotBusy
      },
    })
    const result = await t.run(['snapshot', '--limit', '3'])
    assert.ok(result.ms < 2_000, `snapshot took ${result.ms} ms`)
    assert.equal(result.exitCode, 0)
    await t.host.harness.lifecycle.dispose()
  })

  it('discards the previous helper presentation when the data source changes', async () => {
    let current: string | null = null
    const t = await setup({
      demo: {
        current: () => current, scenarios: async () => ['question'],
        async start(name) { current = name; return true },
        stop() { current = null },
      },
    })
    try {
      t.helperState.phase = 'running'
      for (const name of ['question', 'off']) {
        assert.equal((await t.run(['demo', name])).exitCode, 0)
        assert.equal(await t.control.wait(AbortSignal.timeout(500)), 'restart')
      }
    } finally {
      await t.host.harness.lifecycle.dispose()
    }
  })

  it('every other command answers at once; rebuild and restart only signal the helper service', async () => {
    const t = await setup()
    const timings: Record<string, number> = {}
    for (const argv of [
      ['status'],
      ['status', '--json'],
      ['snapshot', '--json', '--limit', '1'],
      ['logs', '-n', '5'],
      ['logs', '--build'],
      ['quiet', '1h'],
      ['quiet', 'off'],
      ['present', 'on'],
      ['present', 'off'],
      ['restart'],
      ['rebuild'],
      ['demo', 'question'],
    ]) {
      const result = await t.run(argv)
      timings[argv.join(' ')] = result.ms
      assert.ok(result.ms < 2_000, `bb ${CLI_NAME} ${argv.join(' ')} took ${result.ms} ms`)
    }
    assert.ok((timings.rebuild ?? Infinity) < 1_000, `rebuild took ${timings.rebuild} ms (P0-22: < 1 s)`)
    assert.equal(t.control.takeRebuild(), true, 'rebuild was requested from the service')
    await t.host.harness.lifecycle.dispose()
  })
})

describe('CLI copy', () => {
  it('inflects the connection and action counts in status and doctor', async () => {
    const t = await setup({ bridgeStats: () => ({ ...bridgeStats, sockets: 1, intents: 22, intentErrors: 11 }) })
    try {
      assert.match((await t.run(['status'])).stdout ?? '', /1 подключение · 22 намерения \(11 отказов\)/)
      assert.match((await t.run(['doctor'])).stdout ?? '', /1 подключение/)
      t.setLang('en')
      assert.match((await t.run(['status'])).stdout ?? '', /1 connection · 22 intents/)
    } finally {
      await t.host.harness.lifecycle.dispose()
    }
  })

  it('reports an incompatible contract and a taken shortcut in doctor', async () => {
    const t = await setup()
    try {
      t.helperState.lastExit = { at: Date.now(), code: 65, signal: null, stderr: [] }
      const result = await t.run(['doctor'])
      assert.match(result.stdout ?? '', /другом контракте \(выход 65\)/)
      assert.match(result.stdout ?? '', /Сочетание ctrl\+option\+k занято/)
      assert.notEqual(result.exitCode, 0)
    } finally {
      await t.host.harness.lifecycle.dispose()
    }
  })

  it('rebuild prints the build log path; quiet / present confirm in Russian; English when the language is en', async () => {
    const t = await setup()
    assert.equal((await t.run(['rebuild'])).stdout, 'Собираю помощника… журнал: /nonexistent/cache/build-current.log')
    assert.match((await t.run(['quiet', 'morning'])).stdout ?? '', /^Тишина до 09:00$/)
    assert.equal((await t.run(['quiet', 'off'])).stdout, 'Тишина выключена')
    assert.equal((await t.run(['present', 'on'])).stdout, 'Режим показа: тексты скрыты')
    assert.notEqual((await t.run(['quiet', 'forever'])).exitCode, 0)
    assert.equal((await t.run(['demo', 'question'])).stdout, 'Демо-сценарии не подключены в этой сборке')
    assert.equal((await t.run(['logs'])).stdout, 'Строк помощника пока нет')
    t.setLang('en')
    assert.equal((await t.run(['restart'])).stdout, 'Restarting the helper')
    assert.equal(cliText('en', 'cli.clt'), 'Install Command Line Tools: xcode-select --install')
    assert.equal(cliText('ru', 'cli.clt'), 'Нужны Command Line Tools: xcode-select --install')
    await t.host.harness.lifecycle.dispose()
  })

  it('status shows a crash record and the failed build with its log tail', async () => {
    const t = await setup()
    t.helperState.phase = 'error'
    t.helperState.lastExit = { code: 66, signal: null, at: Date.now() - 5_000, stderr: ['{"lvl":"error","area":"bridge","msg":"401"}'] }
    t.helperState.buildFailure = {
      message: 'Swift build failed: main.swift:1: error: x',
      logPath: '/c/build-abc.log',
      tail: ['main.swift:1:5: error: cannot convert value'],
      at: Date.now(),
    }
    const out = (await t.run(['status'])).stdout ?? ''
    assert.match(out, /последний выход: code 66/)
    assert.match(out, /Сборка не удалась — журнал: \/c\/build-abc\.log/)
    assert.match(out, /cannot convert value/)
    const doctor = (await t.run(['doctor'])).stdout ?? ''
    assert.match(doctor, /FAIL {2}последняя сборка: Сборка не удалась — журнал: \/c\/build-abc\.log/)
    assert.match(doctor, /island тоже рисует в чёлке/)
    await t.host.harness.lifecycle.dispose()
  })

  it('snapshot text lists requests with ids for agents and ranked families', () => {
    const text = snapshotText(snapshotBusy, 3)
    assert.match(text, /^rev \d+ · requests \d+/)
    assert.match(text, /requests \(oldest first\):/)
    for (const r of snapshotBusy.requests.slice(0, 3)) assert.ok(text.includes(`request ${r.id}`), r.id)
    assert.match(text, /families \(ranked\):/)
    assert.match(text, /more \(use --limit\)/)
  })
})
