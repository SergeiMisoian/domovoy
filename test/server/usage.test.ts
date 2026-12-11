// Usage meters (SPEC §6.9, P0-27): provider-usage-local getUsage with force:false only, % used, label map, poll
// cadence, hidden when the plugin is missing. The fuel line itself is the model's (src/model/ears.ts, WP-1).
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { Meter } from '../../src/contract/v1.ts'
import {
  POLL_FAST_MS,
  POLL_SLOW_MS,
  USAGE_INPUT,
  USAGE_PLUGIN_ID,
  UsageMeters,
  pollDelay,
  toMeters,
  windowKeyOf,
} from '../../src/usage/meters.ts'
import { callsTo } from '../support/fixtures.ts'
import { extendedSdk, manualTimers, quietLog } from './support.ts'

const provider = (providerId: string, displayName: string, usage: unknown) => ({
  id: `${providerId}-acct`,
  providerId,
  accountLabel: null,
  displayName,
  logoUrl: null,
  icon: null,
  strings: {},
  signInHint: 'x',
  expiredHint: 'x',
  usage,
})

const OUTPUT = {
  machines: [
    {
      id: 'm1',
      displayName: 'This Mac',
      status: 'connected',
      error: null,
      providers: [
        provider('codex', 'Codex', {
          status: 'ok',
          accountEmail: null,
          planLabel: 'Pro',
          windows: [
            { label: 'Weekly limit', usedPercent: 58, resetsAt: '2026-12-17T09:00:00Z', cost: null },
            { label: '5-hour', usedPercent: 91.24, resetsAt: null, cost: null },
          ],
          observedAt: 1_765_000_000_000,
        }),
        provider('claude-code', 'Claude', {
          status: 'ok',
          accountEmail: null,
          planLabel: null,
          windows: [{ label: 'Weekly · opus', usedPercent: 120, resetsAt: 'not a date', cost: null }],
          observedAt: null,
        }),
        provider('gemini', 'Gemini', { status: 'unauthenticated' }),
        provider('pi', 'Pi', null),
        { broken: true },
      ],
    },
    {
      id: 'm2',
      displayName: 'Old Mac',
      status: 'disconnected',
      error: null,
      providers: [
        provider('codex', 'Codex', {
          status: 'ok',
          accountEmail: null,
          planLabel: 'Pro',
          windows: [{ label: 'Weekly limit', usedPercent: 10, resetsAt: null, cost: null }],
          observedAt: 1_700_000_000_000,
        }),
      ],
    },
  ],
}

describe('toMeters', () => {
  it('maps windows to contract meters, % used, newest observation per provider window, highest first', () => {
    const meters = toMeters(OUTPUT)
    for (const m of meters) Meter.parse(m)
    assert.deepEqual(
      meters.map((m) => [m.provider, m.window, m.windowKey, m.usedPercent, m.resetsAt]),
      [
        ['claude-code', 'Weekly · opus', 'week', 100, null],
        ['codex', '5-hour', '5h', 91.2, null],
        ['codex', 'Weekly limit', 'week', 58, '2026-12-17T09:00:00.000Z'],
      ],
    )
    assert.equal(meters[1]?.observedAt, 1_765_000_000_000)
    assert.deepEqual(toMeters({ nope: 1 }), [])
    assert.deepEqual(toMeters(null), [])
  })

  it('maps labels: Weekly limit / Weekly · model → week, 5-hour / 5h → 5h, others pass through', () => {
    assert.equal(windowKeyOf('Weekly limit'), 'week')
    assert.equal(windowKeyOf('Weekly · gpt-5.5'), 'week')
    assert.equal(windowKeyOf('5h'), '5h')
    assert.equal(windowKeyOf('5-hour'), '5h')
    assert.equal(windowKeyOf('Monthly credits'), null)
  })

  it('polls every 5 min with the panel open or any window ≥ 80 %, else every 15 min', () => {
    const m = (p: number): Meter => ({ provider: 'c', providerName: 'C', window: 'w', windowKey: null, usedPercent: p, resetsAt: null, observedAt: null })
    assert.equal(pollDelay(false, [m(10)]), POLL_SLOW_MS)
    assert.equal(pollDelay(false, null), POLL_SLOW_MS)
    assert.equal(pollDelay(true, null), POLL_FAST_MS)
    assert.equal(pollDelay(false, [m(79.9)]), POLL_SLOW_MS)
    assert.equal(pollDelay(false, [m(80)]), POLL_FAST_MS)
  })
})

describe('UsageMeters', () => {
  it('calls getUsage with force:false only and publishes meters; a missing plugin hides them (null)', async () => {
    const fake = extendedSdk()
    fake.state.usage = OUTPUT
    const usage = new UsageMeters({ sdk: fake.sdk, log: quietLog, enabled: true, timers: manualTimers() })
    const published: unknown[] = []
    usage.onChange((m) => published.push(m))
    await usage.pollOnce()
    assert.equal(usage.status().availability, 'ok')
    assert.equal(usage.current()?.length, 3)
    fake.state.usageError = new Error('plugin provider-usage-local not found')
    await usage.pollOnce()
    assert.equal(usage.current(), null)
    assert.equal(usage.status().availability, 'missing')
    const calls = callsTo(fake.state, 'plugins.callRpc') as Array<{ pluginId: string; method: string; input: typeof USAGE_INPUT }>
    assert.equal(calls.length, 2)
    for (const call of calls) {
      assert.equal(call.pluginId, USAGE_PLUGIN_ID)
      assert.equal(call.method, 'getUsage')
      assert.deepEqual(call.input, { force: false, machineIds: null, providerIds: [], maxAgeMs: 600_000 })
    }
    assert.equal(published.length, 2)
  })

  it('the meters setting off → null at once and no polling; a rate-limit failure polls at most once a minute', async () => {
    const fake = extendedSdk()
    fake.state.usage = OUTPUT
    const timers = manualTimers()
    const usage = new UsageMeters({ sdk: fake.sdk, log: quietLog, enabled: true, timers })
    const abort = new AbortController()
    const running = usage.run(abort.signal)
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(callsTo(fake.state, 'plugins.callRpc').length, 1)
    usage.onRateLimit()
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(callsTo(fake.state, 'plugins.callRpc').length, 1, 'too soon after the last poll')
    timers.advance(61_000)
    usage.onRateLimit()
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(callsTo(fake.state, 'plugins.callRpc').length, 2)
    usage.setEnabled(false)
    assert.equal(usage.current(), null)
    assert.equal(usage.status().availability, 'off')
    timers.advance(POLL_SLOW_MS * 2)
    await new Promise((resolve) => setImmediate(resolve))
    assert.equal(callsTo(fake.state, 'plugins.callRpc').length, 2)
    abort.abort()
    await running
  })
})
