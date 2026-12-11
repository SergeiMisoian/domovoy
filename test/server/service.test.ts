// The `helper` service through the whole plugin in the fake host (SPEC §10.9, §10.11, P0-22, P0-31): the injected
// build step returns a shell script as the "helper", so nothing compiles and the real notch app never starts.
// Checks the stdin handshake the plugin hands over (loopback URL, token, contract, lang, log level), helper stderr
// JSON re-logged as `[domovoy:helper]`, status, restart, `enabled` off → bye + stop, the 5 s abort budget, and the
// Russian needsConfiguration message when the Command Line Tools are missing.
import assert from 'node:assert/strict'
import { chmod, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, describe, it } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { createDomovoyPlugin } from '../../server.ts'
import { Handshake, ServerMessage } from '../../src/contract/v1.ts'
import { ToolchainMissingError, type BuildResult } from '../../src/helper/build.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { makeRow, until } from '../support/fixtures.ts'
import { extendedSdk, stubModel } from './support.ts'

const auth = { headers: { 'x-bb-plugin-token': 'tok-123' } }

function alive(pid: number | null | undefined): boolean {
  if (pid === null || pid === undefined) return false
  try {
    process.kill(pid, 0)
    return true
  } catch {
    return false
  }
}

let dir: string
before(async () => {
  dir = await mkdtemp(join(tmpdir(), 'domovoy-service-'))
})
after(async () => {
  await rm(dir, { recursive: true, force: true })
})

/** A fake "helper": saves its handshake line, logs one JSON line on stderr, exits on stdin EOF. */
async function shellHelper(name: string): Promise<{ build: () => Promise<BuildResult>; handshakeFile: string; builds: () => number }> {
  const handshakeFile = join(dir, `${name}.handshake`)
  const executable = join(dir, `${name}.sh`)
  await writeFile(
    executable,
    `#!/bin/sh\nread -r line\nprintf '%s' "$line" > '${handshakeFile}'\necho '{"lvl":"warn","area":"shell","msg":"hotkey ctrl+option+k taken"}' >&2\ncat >/dev/null\n`,
  )
  await chmod(executable, 0o755)
  let count = 0
  return {
    handshakeFile,
    builds: () => count,
    build: async () => {
      count += 1
      return { appPath: dir, executable, hash: 'feedface00000000', cached: count > 1, ms: 1, logPath: join(dir, 'build-feedface00000000.log') }
    },
  }
}

const status = async (host: ReturnType<typeof createFakePluginHost>) =>
  JSON.parse((await host.harness.behavior.runCli(['status', '--json'])).stdout ?? '{}') as {
    helper: { phase: string; pid: number | null; restarts: number; build: { hash: string } | null }
  }

describe('helper service in the plugin', () => {
  it('hands over the handshake on stdin, re-logs helper JSON, restarts, stops on enabled=false and on abort', async () => {
    const helper = await shellHelper('ok')
    const fake = extendedSdk({ rows: [makeRow('thr_a')] })
    const host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: true }, sdk: fake.sdk as never })
    await createDomovoyPlugin({ createModel: () => stubModel(), buildHelper: helper.build })(host.bb)
    const service = host.harness.behavior.runService('helper')

    await until(async () => (await readFile(helper.handshakeFile, 'utf8').catch(() => '')).length > 0, 5_000, 'handshake written')
    const handshake = Handshake.parse(JSON.parse(await readFile(helper.handshakeFile, 'utf8')))
    assert.deepEqual(handshake, {
      baseUrl: 'http://127.0.0.1:38886/api/v1/plugins/domovoy/http',
      token: 'tok-123',
      pluginId: 'domovoy',
      contract: 'domovoy.v1',
      lang: 'ru',
      logLevel: 'info',
    })
    await until(
      () => host.harness.inspection.logEntries.some((e) => e.message.includes('[domovoy:helper] shell: hotkey ctrl+option+k taken')),
      3_000,
      'helper stderr re-logged',
    )
    assert.ok(
      host.harness.inspection.logEntries.every((e) => !e.message.includes('tok-123')),
      'the token never reaches the log',
    )
    const running = await status(host)
    assert.equal(running.helper.phase, 'running')
    assert.ok(alive(running.helper.pid))
    assert.equal(running.helper.build?.hash, 'feedface00000000')

    // restart → a new process
    const first = running.helper.pid
    assert.match((await host.harness.behavior.runCli(['restart'])).stdout ?? '', /Перезапускаю помощника/)
    await until(async () => {
      const s = await status(host)
      return s.helper.phase === 'running' && s.helper.pid !== first && alive(s.helper.pid)
    }, 6_000, 'respawned')
    assert.equal(alive(first), false)

    // enabled = false → bye "disabled" to the connected helper, the process stops, the service stays up
    const socket = await host.harness.behavior.experimental_openWebSocket('/v1/stream', auth)
    await until(() => socket.sent.length >= 2, 3_000, 'hello + snapshot')
    const second = (await status(host)).helper.pid
    await host.harness.behavior.setSettings({ enabled: false })
    await until(async () => (await status(host)).helper.phase === 'disabled', 6_000, 'disabled')
    assert.equal(alive(second), false)
    assert.ok(socket.sent.map((data) => ServerMessage.parse(JSON.parse(String(data)))).some((m) => m.type === 'bye' && m.reason === 'disabled'))

    // enabled again → running; abort (reload / disable / quit) → the service resolves within 5 s, no orphan
    await host.harness.behavior.setSettings({ enabled: true })
    await until(async () => {
      const s = await status(host)
      return s.helper.phase === 'running' && alive(s.helper.pid)
    }, 6_000, 're-enabled')
    const third = (await status(host)).helper.pid
    const started = Date.now()
    service.controller.abort()
    await service.done
    assert.ok(Date.now() - started < 5_000, `service stopped in ${Date.now() - started} ms`)
    assert.equal(alive(third), false, 'no orphan helper')
    assert.equal((await status(host)).helper.phase, 'stopped')
    await host.harness.lifecycle.dispose()
  })

  it('a missing toolchain marks the plugin unconfigured with the Russian message and does not spin', async () => {
    let attempts = 0
    const fake = extendedSdk()
    const host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: true }, sdk: fake.sdk as never })
    await createDomovoyPlugin({
      createModel: () => stubModel(),
      buildHelper: async () => {
        attempts += 1
        throw new ToolchainMissingError('Swift toolchain not available (xcode-select: error: unable to get active developer directory)')
      },
    })(host.bb)
    const service = host.harness.behavior.runService('helper')
    await until(() => host.harness.inspection.needsConfigurationMessages.length > 0, 3_000, 'needsConfiguration')
    assert.deepEqual(host.harness.inspection.needsConfigurationMessages, ['Нужны Command Line Tools: xcode-select --install'])
    await new Promise((resolve) => setTimeout(resolve, 300))
    assert.equal(attempts, 1, 'parked, no retry loop')
    const doctorStatus = await status(host)
    assert.equal(doctorStatus.helper.phase, 'error')
    service.controller.abort()
    await service.done
    await host.harness.lifecycle.dispose()
  })
})
