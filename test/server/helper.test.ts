// Helper build + supervisor: build (real swiftc on trivial Swift files in nested folders) + sign + cache, spawn with
// the v1 stdin handshake, restart, disable, crash backoff, exit codes, clean stop. Never touches the real helper
// sources. Set DOMOVOY_SKIP_SWIFT=1 to skip the compile tests (no toolchain).
import assert from 'node:assert/strict'
import { execFile, spawn } from 'node:child_process'
import { existsSync } from 'node:fs'
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, describe, it } from 'node:test'
import { promisify } from 'node:util'
import { HELPER_BUNDLE_ID, HELPER_NAME, SKIP_SWIFT_ENV } from '../../src/shared/brand.ts'
import {
  HelperBuildError,
  SWIFT_FLAGS,
  ToolchainMissingError,
  cleanScratch,
  ensureHelperBuilt,
  isStaleScratch,
  runBuildProcess,
  runSelftest,
  swiftSources,
  swiftcArgs,
} from '../../src/helper/build.ts'
import { byteOrder, sortedSwiftFiles } from '../../src/helper/paths.ts'
import {
  EXIT_ALREADY_RUNNING,
  EXIT_BAD_HANDSHAKE,
  EXIT_CONTRACT_MISMATCH,
  EXIT_UNAUTHORIZED,
  HelperControl,
  RESTART_BUDGET,
  cleanupStalePid,
  initialHelperState,
  isOurHelper,
  superviseHelper,
  type Handshake,
  type HelperState,
} from '../../src/helper/supervise.ts'
import { delay, until } from '../support/fixtures.ts'

const exec = promisify(execFile)
const skipSwift = process.env[SKIP_SWIFT_ENV] === '1'

const handshake: Handshake = {
  baseUrl: 'http://127.0.0.1:1/api/v1/plugins/domovoy/http',
  token: 'secret-token',
  pluginId: 'domovoy',
  contract: 'domovoy.v1',
  lang: 'ru',
  logLevel: 'info',
}

const TRIVIAL_SWIFT = `import Foundation

@main
struct TrivialHelper {
    static func main() {
        if CommandLine.arguments.contains("--selftest") {
            print("{\\"screens\\":[]}")
            exit(0)
        }
        guard let line = readLine() else { exit(64) }
        print("\\(greetingPrefix) \\(line.count)")
        fflush(stdout)
        while readLine() != nil {}
        print("stdin closed")
        exit(0)
    }
}
`

let root: string
before(async () => {
  root = await mkdtemp(join(tmpdir(), 'domovoy-helper-test-'))
})
after(async () => {
  await rm(root, { recursive: true, force: true })
})

function alive(pid: number | null): boolean {
  if (pid === null) return false
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

interface Harness {
  state: HelperState
  control: HelperControl
  logs: string[]
  abort: AbortController
  done: Promise<void>
  enabled: { value: boolean }
  pidFile: string
}

function supervise(
  resolveCommand: (force: boolean) => Promise<{ command: string; args: string[] }>,
  name: string,
  extra: { minBackoffMs?: number; maxBackoffMs?: number; onLine?: (stream: 'stdout' | 'stderr', line: string) => void } = {},
): Harness {
  const state = initialHelperState()
  const control = new HelperControl()
  const logs: string[] = []
  const abort = new AbortController()
  const enabled = { value: true }
  const pidFile = join(root, `${name}.pid`)
  const done = superviseHelper({
    signal: abort.signal,
    state,
    control,
    isEnabled: async () => enabled.value,
    resolveCommand,
    handshake: async () => handshake,
    pidFile,
    log: (line) => logs.push(line),
    stopGraceMs: 1_000,
    ...extra,
  })
  return { state, control, logs, abort, done, enabled, pidFile }
}

// Reads the handshake, reports its length, exits on stdin EOF.
const SHELL_CHILD = 'read -r line; echo "ready ${#line}"; cat >/dev/null; echo bye'

describe('superviseHelper (shell child)', () => {
  it('spawns with the stdin handshake, restarts, honours disable, and stops cleanly', async () => {
    const h = supervise(async () => ({ command: '/bin/sh', args: ['-c', SHELL_CHILD] }), 'shell')
    await until(() => h.logs.some((l) => l === `helper: ready ${JSON.stringify(handshake).length}`), 3_000, 'handshake echo')
    const first = h.state.pid
    assert.ok(alive(first))
    assert.equal(h.state.phase, 'running')
    assert.equal((await readFile(h.pidFile, 'utf8')).trim(), String(first))
    // The token travels over stdin only.
    const { stdout } = await exec('ps', ['-o', 'args=', '-p', String(first)])
    assert.equal(stdout.includes('secret-token'), false)

    h.control.request('restart')
    await until(() => h.state.pid !== null && h.state.pid !== first, 3_000, 'restart')
    assert.equal(alive(first), false)
    assert.equal(h.state.restarts, 1)

    const second = h.state.pid
    h.enabled.value = false
    h.control.request('settings')
    await until(() => h.state.phase === 'disabled', 3_000, 'disabled')
    assert.equal(alive(second), false)
    assert.equal(h.state.pid, null)

    h.enabled.value = true
    h.control.request('settings')
    await until(() => h.state.phase === 'running' && alive(h.state.pid), 3_000, 're-enabled')

    const third = h.state.pid
    const stopAt = Date.now()
    h.abort.abort()
    await h.done
    assert.ok(Date.now() - stopAt < 5_000, 'service resolves within the 5 s budget')
    assert.equal(alive(third), false)
    assert.equal(existsSync(h.pidFile), false)
    assert.equal(h.state.phase, 'stopped')
    await until(() => h.logs.includes('helper: bye'), 2_000, 'child saw stdin EOF')
  })

  it('respawns after a crash with backoff and survives start failures', async () => {
    let attempts = 0
    const h = supervise(async () => {
      attempts += 1
      if (attempts === 1) throw new Error('first build failed')
      return { command: '/bin/sh', args: ['-c', attempts === 2 ? `read -r line; exit ${EXIT_UNAUTHORIZED}` : SHELL_CHILD] }
    }, 'crash')
    await until(() => h.state.lastError === 'first build failed', 2_000, 'start failure recorded')
    await until(() => h.state.lastExit?.code === 66, 4_000, 'unauthorized exit (66)')
    await until(() => h.state.phase === 'running' && alive(h.state.pid) && attempts >= 3, 6_000, 'respawn')
    assert.ok(h.state.restarts >= 1)
    h.abort.abort()
    await h.done
  })

  it('rebuilds after exit 65 (contract mismatch)', async () => {
    const forces: boolean[] = []
    const h = supervise(async (force) => {
      forces.push(force)
      return { command: '/bin/sh', args: ['-c', forces.length === 1 ? `read -r line; exit ${EXIT_CONTRACT_MISMATCH}` : SHELL_CHILD] }
    }, 'contract')
    await until(() => forces.length >= 2 && h.state.phase === 'running', 4_000, 'respawn after 65')
    assert.deepEqual(forces.slice(0, 2), [false, true])
    h.abort.abort()
    await h.done
  })
})

describe('superviseHelper: exit codes, crash record, restart budget', () => {
  const quick = { minBackoffMs: 5, maxBackoffMs: 10 }
  const exitWith = (code: number, note = '') => ({
    command: '/bin/sh',
    args: ['-c', `read -r line; echo '{"lvl":"error","area":"shell","msg":"bye ${code}${note}"}' >&2; exit ${code}`],
  })

  it('records the last stderr lines of a crash; > 5 restarts in 60 s → error until a request', async () => {
    let spawns = 0
    const lines: string[] = []
    const h = supervise(
      async () => {
        spawns += 1
        return exitWith(1, ` #${spawns}`)
      },
      'budget',
      { ...quick, onLine: (_stream, line) => lines.push(line) },
    )
    await until(() => h.state.phase === 'error', 8_000, 'restart budget exhausted')
    assert.equal(spawns, RESTART_BUDGET.restarts + 1)
    assert.match(h.state.lastError ?? '', /keeps exiting/)
    assert.deepEqual(h.state.lastExit?.stderr, [`{"lvl":"error","area":"shell","msg":"bye 1 #${spawns}"}`])
    assert.ok(lines.includes('{"lvl":"error","area":"shell","msg":"bye 1 #1"}'), 'stderr lines reach onLine')
    await delay(150)
    assert.equal(spawns, RESTART_BUDGET.restarts + 1, 'parked: no more spawns')
    h.control.request('restart')
    await until(() => spawns > RESTART_BUDGET.restarts + 1, 3_000, 'a restart request resumes')
    h.abort.abort()
    await h.done
  })

  for (const [code, phase, why] of [
    [0, 'stopped', /^$/],
    [EXIT_BAD_HANDSHAKE, 'error', /refused the handshake \(exit 64\)/],
    [EXIT_ALREADY_RUNNING, 'error', /holds files\/helper\.lock \(exit 73\)/],
  ] as const) {
    it(`exit ${code} → no respawn (phase ${phase}) until bb domovoy restart`, async () => {
      let spawns = 0
      const h = supervise(async () => {
        spawns += 1
        return spawns === 1 ? exitWith(code) : { command: '/bin/sh', args: ['-c', SHELL_CHILD] }
      }, `exit-${code}`, quick)
      await until(() => h.state.lastExit?.code === code && h.state.phase === phase, 3_000, `exit ${code}`)
      if (phase === 'error') assert.match(h.state.lastError ?? '', why)
      await delay(150)
      assert.equal(spawns, 1, 'not respawned')
      assert.equal(h.state.restarts, 0)
      h.control.request('restart')
      await until(() => h.state.phase === 'running' && alive(h.state.pid), 3_000, 'restarted on request')
      assert.equal(spawns, 2)
      h.abort.abort()
      await h.done
    })
  }

  it('a missing toolchain parks the service (no quick retries) until a request', async () => {
    let attempts = 0
    const h = supervise(async () => {
      attempts += 1
      if (attempts === 1) throw new ToolchainMissingError('Swift toolchain not available')
      return { command: '/bin/sh', args: ['-c', SHELL_CHILD] }
    }, 'toolchain', quick)
    await until(() => h.state.phase === 'error' && /toolchain/.test(h.state.lastError ?? ''), 2_000, 'toolchain error')
    await delay(150)
    assert.equal(attempts, 1, 'no retry loop while the Command Line Tools are missing')
    h.control.request('rebuild')
    await until(() => h.state.phase === 'running', 3_000, 'retried on request')
    h.abort.abort()
    await h.done
  })

  it('recognises only our binary in ps output', () => {
    assert.equal(isOurHelper('/Users/x/.bb/plugins/domovoy/files/native/abc/Domovoy.app/Contents/MacOS/Domovoy\n'), true)
    assert.equal(isOurHelper('Domovoy'), true)
    assert.equal(isOurHelper('/bin/sleep'), false)
    assert.equal(isOurHelper('/Applications/NotDomovoy'), false)
  })
})

describe('build scratch', () => {
  it('aborting the driver also stops its compiler subprocess', async () => {
    const controller = new AbortController()
    const marker = join(root, 'compiler.pid')
    const build = runBuildProcess('/bin/sh', ['-c', 'sleep 30 & echo $! > compiler.pid; wait'], root, controller.signal)
    const rejected = assert.rejects(build, { name: 'AbortError' })
    try {
      await until(() => existsSync(marker), 5_000, 'compiler started')
    } finally {
      controller.abort()
    }
    await rejected
    const pid = Number(await readFile(marker, 'utf8'))
    assert.ok(pid > 1)
    await until(() => {
      try { process.kill(pid, 0); return false } catch { return true }
    }, 3_000, 'compiler exited')
    await assert.rejects(runBuildProcess('/bin/sleep', ['10'], root, undefined, 50), /timed out/)
  })

  it('stops the detached compiler group if the service dies without aborting', async () => {
    const module = new URL('../../src/helper/build.ts', import.meta.url).href
    const script = `import { runBuildProcess } from ${JSON.stringify(module)}
      await runBuildProcess('/bin/sh', ['-c', 'sleep 30 & echo $! > orphan.pid; wait'], process.cwd())`
    const parent = spawn(process.execPath, ['--experimental-strip-types', '--input-type=module', '-e', script], {
      cwd: root, stdio: 'ignore',
    })
    const marker = join(root, 'orphan.pid')
    try {
      await until(() => existsSync(marker), 5_000, 'compiler started')
    } finally {
      parent.kill('SIGKILL')
    }
    const pid = Number(await readFile(marker, 'utf8'))
    assert.ok(pid > 1)
    await until(() => !alive(pid), 3_000, 'compiler exited on EOF')
  })

  it('keeps scratch while the compiler is within its deadline and removes stale builds', async () => {
    const cache = join(root, 'scratch')
    const now = Date.now()
    const live = `.tmp-abc-${process.pid}-${now}`
    const dead = `.tmp-abc-999999-${now}`
    const old = `.tmp-abc-${process.pid}-${now - 22 * 60_000}`
    assert.equal(isStaleScratch(old, now - 7 * 60_000), false)
    for (const name of [live, dead, old, 'keepme']) await mkdir(join(cache, name), { recursive: true })
    assert.equal(isStaleScratch(live, now), false)
    assert.equal(isStaleScratch(dead, now), true)
    assert.equal(isStaleScratch(old, now), true)
    assert.equal(await cleanScratch(cache), 2)
    const left = (await exec('ls', ['-a', cache])).stdout.split('\n').filter((n) => n !== '' && n !== '.' && n !== '..')
    assert.deepEqual(left.sort(), [live, 'keepme'].sort())
  })
})

describe('source list', () => {
  it('is recursive, .swift only, hidden entries skipped, in byte order of the relative path', async () => {
    const dir = join(root, 'order', 'Sources')
    for (const sub of ['Views/Deck', 'Views/Cards', 'App', 'Model', '.hidden']) await mkdir(join(dir, sub), { recursive: true })
    for (const file of ['App/main.swift', 'Model/Contract.swift', 'Views/Deck/b.swift', 'Views/Cards/a.swift', 'Z.swift', 'a.swift', 'App/notes.md', '.hidden/x.swift']) {
      await writeFile(join(dir, file), '// x\n')
    }
    const files = await sortedSwiftFiles(dir)
    assert.deepEqual(files, ['App/main.swift', 'Model/Contract.swift', 'Views/Cards/a.swift', 'Views/Deck/b.swift', 'Z.swift', 'a.swift'])
    assert.deepEqual([...files].sort(byteOrder), files)
    assert.deepEqual(await swiftSources(join(root, 'order')), files.map((f) => join(dir, f)))
    assert.deepEqual(swiftcArgs(['x.swift'], '/o', '/m').slice(0, 1 + SWIFT_FLAGS.length), ['swiftc', ...SWIFT_FLAGS])
    assert.ok(SWIFT_FLAGS.join(' ').includes('-swift-version 5'))
  })
})

describe('cleanupStalePid', () => {
  it('removes the pid file but never kills a process that is not the helper', async () => {
    const sleeper = spawn('/bin/sleep', ['30'])
    const pidFile = join(root, 'stale.pid')
    await writeFile(pidFile, String(sleeper.pid))
    await cleanupStalePid(pidFile, () => undefined)
    assert.equal(existsSync(pidFile), false)
    assert.ok(alive(sleeper.pid ?? null))
    sleeper.kill()
  })
})

describe('ensureHelperBuilt + supervise (trivial Swift)', { skip: skipSwift ? `${SKIP_SWIFT_ENV}=1` : false }, () => {
  it('compiles, signs, caches by source hash, spawns, self-tests and stops', async () => {
    const nativeDir = join(root, 'native-ok')
    await mkdir(join(nativeDir, 'Sources', 'App'), { recursive: true })
    await mkdir(join(nativeDir, 'Sources', 'Model'), { recursive: true })
    await writeFile(join(nativeDir, 'Sources', 'App', 'main.swift'), TRIVIAL_SWIFT)
    await writeFile(join(nativeDir, 'Sources', 'Model', 'Greeting.swift'), 'let greetingPrefix = "ready"\n')
    const cacheDir = join(root, 'cache-ok')
    const logs: string[] = []
    const build = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', log: (l) => logs.push(l) })
    assert.equal(build.cached, false)
    assert.ok(build.appPath.endsWith(`${build.hash}/${HELPER_NAME}.app`))
    assert.ok(existsSync(build.executable))
    assert.equal(await readFile(join(cacheDir, 'build-current.log'), 'utf8'), await readFile(build.logPath, 'utf8'))
    const plist = await readFile(join(build.appPath, 'Contents', 'Info.plist'), 'utf8')
    for (const needle of [
      `<string>${HELPER_BUNDLE_ID}</string>`,
      `<key>CFBundleExecutable</key><string>${HELPER_NAME}</string>`,
      '<key>LSUIElement</key><true/>',
    ]) {
      assert.ok(plist.includes(needle), needle)
    }
    assert.equal(plist.includes('NSMicrophoneUsageDescription'), false, 'no microphone usage string in P0')
    assert.match(build.logPath, new RegExp(`build-${build.hash}\\.log$`))
    assert.ok(existsSync(join(cacheDir, '.mcache')), 'module cache kept under the cache dir')
    await exec('codesign', ['--verify', '--strict', build.appPath])
    const { stderr } = await exec('codesign', ['-dv', build.appPath])
    assert.match(stderr, /Signature=adhoc/)
    assert.match(await readFile(build.logPath, 'utf8'), /# ok in/)

    const cached = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', log: () => undefined })
    assert.equal(cached.cached, true)
    assert.equal(cached.hash, build.hash)

    // A change in a nested folder gives a new hash; the old build is cleaned up.
    await writeFile(join(nativeDir, 'Sources', 'Model', 'Greeting.swift'), 'let greetingPrefix = "ready" // v2\n')
    const rebuilt = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', log: () => undefined })
    assert.notEqual(rebuilt.hash, build.hash)
    assert.equal(existsSync(build.appPath), false)

    const selftest = await runSelftest(rebuilt.executable)
    assert.deepEqual(selftest, { ok: true, exitCode: 0, output: '{"screens":[]}' })

    const h = supervise(async (force) => {
      const result = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', force, log: () => undefined })
      return { command: result.executable, args: [] }
    }, 'swift')
    await until(() => h.logs.includes(`helper: ready ${JSON.stringify(handshake).length}`), 10_000, 'swift handshake')
    const pid = h.state.pid
    assert.ok(alive(pid))
    h.abort.abort()
    await h.done
    assert.equal(alive(pid), false)
    await until(() => h.logs.includes('helper: stdin closed'), 2_000, 'helper exited on stdin EOF')
  })

  it('reports a compile error with its log and does not recompile the same broken source', async () => {
    const nativeDir = join(root, 'native-bad')
    await mkdir(join(nativeDir, 'Sources'), { recursive: true })
    await writeFile(join(nativeDir, 'Sources', 'main.swift'), '@main struct Broken { static func main() { let x: Int = "no" } }\n')
    const cacheDir = join(root, 'cache-bad')
    const error = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', log: () => undefined }).catch((e: unknown) => e)
    assert.ok(error instanceof HelperBuildError)
    assert.match(error.message, /Swift build failed: .*error:/)
    assert.ok(error.logPath !== null)
    assert.match(await readFile(error.logPath, 'utf8'), /cannot convert value|error:/)
    assert.ok(error.tail.length > 0 && error.tail.length <= 20, 'the log tail travels with the error')
    assert.ok(error.tail.some((line) => /error:/.test(line)))
    const started = Date.now()
    const again = await ensureHelperBuilt({ nativeDir, cacheDir, version: '0.0.1', log: () => undefined }).catch((e: unknown) => e)
    assert.equal(again, error, 'memoized failure')
    assert.ok(Date.now() - started < 1_000)
    // No half-built bundle is left behind.
    const leftovers = (await exec('ls', ['-a', cacheDir])).stdout.split('\n').filter((n) => n.startsWith('.tmp-'))
    assert.deepEqual(leftovers, [])
    await delay(10)
  })
})
