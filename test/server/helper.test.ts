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
import { HelperBuildError, SWIFT_FLAGS, ensureHelperBuilt, runSelftest, swiftSources, swiftcArgs } from '../../src/helper/build.ts'
import { byteOrder, sortedSwiftFiles } from '../../src/helper/paths.ts'
import {
  EXIT_CONTRACT_MISMATCH,
  EXIT_UNAUTHORIZED,
  HelperControl,
  cleanupStalePid,
  initialHelperState,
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

function supervise(resolveCommand: (force: boolean) => Promise<{ command: string; args: string[] }>, name: string): Harness {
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
    assert.deepEqual(swiftcArgs(['x.swift'], '/o', '/m').slice(0, 7), ['swiftc', ...SWIFT_FLAGS])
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
