import assert from 'node:assert/strict'
import { setTimeout as sleep } from 'node:timers/promises'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import { createDomovoyPlugin } from '../../server.ts'
import { Snapshot } from '../../src/contract/v1.ts'
import { FakeBb } from '../../src/demo/fake-bb.ts'
import { demoWiring } from '../../src/demo/wiring.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { evidenceFile } from './criteria.ts'

const criterion = evidenceFile(import.meta.filename)

criterion('P0-22', 'CLI schedules builds and swaps isolated scripted models without waiting for either', async ({ note }) => {
  const primary = new FakeBb()
  const host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: primary.sdk as never })
  await createDomovoyPlugin({ demo: demoWiring })(host.bb)
  const { behavior, lifecycle } = host.harness
  const service = behavior.runService('model')
  async function run(...args: string[]) {
    const start = performance.now()
    const result = await behavior.runCli(args)
    const elapsed = Math.ceil(performance.now() - start)
    note(args.join(' ') + ' ' + elapsed + ' ms')
    assert.equal(result.exitCode, 0)
    assert.ok(elapsed < (args[0] === 'rebuild' ? 1000 : 2000))
    return result.stdout ?? ''
  }
  async function snapshot() {
    return Snapshot.parse(JSON.parse(await run('snapshot', '--json')))
  }
  try {
    await run('status', '--json')
    assert.match(await run('rebuild'), /Собираю/)
    await run('demo', 'question')
    const deadline = performance.now() + 10_000
    let current = await snapshot()
    while (!current.families.length && performance.now() < deadline) {
      await sleep(50)
      current = await snapshot()
    }
    assert.equal(current.families[0]?.id, 'thr_deploy')
    assert.equal(primary.threads.size, 0)
    assert.notEqual((await behavior.runCli(['demo', 'missing'])).exitCode, 0)
    assert.match(await run('status'), /demo question/)
    await run('demo', 'meters')
    await run('demo', 'off')
    assert.deepEqual((await snapshot()).families, [])
  } finally {
    service.controller.abort()
    await service.done
    await lifecycle.dispose()
  }
})
