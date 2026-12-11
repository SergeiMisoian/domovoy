import { mock } from 'node:test'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../../server.ts'
import { fakeSdk, makeRow, interactions } from '../support/fixtures.ts'

const T0 = Date.UTC(2026, 11, 11, 14, 0, 0)
mock.timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'], now: T0 })
const flush = () => new Promise<void>((r) => setImmediate(r))
async function advance(ms: number, step = 50) {
  for (let t = 0; t < ms; t += step) { mock.timers.tick(Math.min(step, ms - t)); for (let i = 0; i < 5; i++) await flush() }
}
const t = Date.now()
console.log('now', new Date(t).toISOString())
const fake = fakeSdk({ rows: [makeRow('thr_a', { displayStatus: 'active', updatedAt: t, latestAttentionAt: t, statusChangedAt: t, lastReadAt: t })], interactions: [] })
const subs: Record<string, (m: unknown) => void> = {}
;(fake.sdk as any).subscribe = (a: any) => { subs[a.event] = a.callback; return () => {} }
const host = createFakePluginHost({ pluginId: 'domovoy', settings: { enabled: false }, sdk: fake.sdk as never })
await plugin(host.bb)
const svc = host.harness.behavior.runService('model')
await advance(500)
const ws = await host.harness.behavior.experimental_openWebSocket('/v1/stream', { headers: { 'x-bb-plugin-token': 'tok-123' } })
await advance(500)
console.log('sent', ws.sent.length, ws.sent.map((s) => String(s).slice(0, 80)))
svc.controller.abort()
await advance(6000)
await host.harness.lifecycle.dispose()
mock.timers.reset()
console.log('done')
