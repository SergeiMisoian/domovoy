// Logging (SPEC §10.12): plugin lines `[domovoy] <area>: …` with debug gated by `debugLog`; helper JSON lines re-logged
// as `[domovoy:helper] <area>: …`; the in-memory tail for `bb domovoy logs`; the token never reaches the log.
import assert from 'node:assert/strict'
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { describe, it } from 'node:test'
import { PluginLog, parseHelperLine, pluginLogPath, tailHelperLines } from '../../src/helper/logs.ts'

function sink() {
  const lines: Array<[string, string]> = []
  return {
    lines,
    log: {
      debug: (m: string) => lines.push(['debug', m]),
      info: (m: string) => lines.push(['info', m]),
      warn: (m: string) => lines.push(['warn', m]),
      error: (m: string) => lines.push(['error', m]),
    },
  }
}

describe('parseHelperLine', () => {
  it('reads {"lvl","area","msg"} and passes anything else through as info', () => {
    assert.deepEqual(parseHelperLine('{"lvl":"warn","area":"bridge","msg":"reconnecting in 0.5 s"}'), { level: 'warn', area: 'bridge', msg: 'reconnecting in 0.5 s' })
    assert.deepEqual(parseHelperLine('{"lvl":"loud","msg":"x"}'), { level: 'info', area: 'helper', msg: 'x' })
    assert.deepEqual(parseHelperLine('plain text'), { level: 'info', area: 'out', msg: 'plain text' })
    assert.deepEqual(parseHelperLine('{broken'), { level: 'info', area: 'out', msg: '{broken' })
  })
})

describe('PluginLog', () => {
  it('prefixes areas, gates debug lines on the setting, re-logs helper lines and keeps the tail', () => {
    const s = sink()
    let debug = false
    const logs = new PluginLog(s.log, () => debug, () => Date.UTC(2026, 11, 11, 17, 42))
    const bridge = logs.area('bridge')
    bridge.debug('hidden')
    bridge.info('hello')
    debug = true
    bridge.debug('shown')
    logs.helper({ level: 'warn', area: 'shell', msg: 'hotkey taken' })
    debug = false
    logs.helper({ level: 'debug', area: 'shell', msg: 'quiet detail' })
    assert.deepEqual(s.lines, [
      ['info', '[domovoy] bridge: hello'],
      ['debug', '[domovoy] bridge: shown'],
      ['warn', '[domovoy:helper] shell: hotkey taken'],
    ])
    assert.deepEqual(logs.recent(5), ['2026-12-11T17:42:00.000Z warn  shell: hotkey taken', '2026-12-11T17:42:00.000Z debug shell: quiet detail'])
    assert.deepEqual(logs.recent(1).length, 1)
  })

  it('never logs the token', () => {
    const s = sink()
    const logs = new PluginLog(s.log, () => true)
    logs.setSecrets(['tok-secret-123456'])
    logs.helper({ level: 'info', area: 'bridge', msg: 'header x-bb-plugin-token: tok-secret-123456' })
    logs.area('helper').info('handshake tok-secret-123456')
    assert.ok(s.lines.every(([, m]) => !m.includes('tok-secret-123456')))
    assert.ok(logs.recent(1)[0]?.includes('***'))
  })

  it('names an area once even when the message already carries it', () => {
    const s = sink()
    const logs = new PluginLog(s.log, () => false)
    logs.area('model').warn('model: initial sweep failed')
    logs.area('model').warn('sweep failed')
    assert.deepEqual(s.lines, [
      ['warn', '[domovoy] model: initial sweep failed'],
      ['warn', '[domovoy] model: sweep failed'],
    ])
  })
})

describe('tailHelperLines (bb domovoy logs)', () => {
  it('reads the helper lines back from bb\'s plugin log next to the storage dir', async () => {
    const root = await mkdtemp(join(tmpdir(), 'domovoy-logs-'))
    const filesDir = join(root, 'domovoy', 'files')
    const path = pluginLogPath(filesDir)
    assert.equal(path, join(root, 'domovoy', 'logs', 'plugin.log'))
    assert.equal(await tailHelperLines(path, 10), null, 'missing file → null (the CLI falls back to memory)')
    await mkdir(join(root, 'domovoy', 'logs'), { recursive: true })
    const at = Date.UTC(2026, 11, 11, 17, 42)
    const entries = [
      { ts: at, level: 'info', message: '[domovoy] model: swept 315 threads' },
      { ts: at, level: 'warn', message: '[domovoy:helper] shell: hotkey taken' },
      { ts: at + 1_000, level: 'info', message: '[domovoy:helper] bridge: connected' },
      { ts: at + 2_000, level: 'error', message: '[domovoy:helper] shell: crashed' },
    ]
    await writeFile(path, `${entries.map((e) => JSON.stringify(e)).join('\n')}\n`)
    assert.deepEqual(await tailHelperLines(path, 2), [
      '2026-12-11T17:42:01.000Z info  bridge: connected',
      '2026-12-11T17:42:02.000Z error shell: crashed',
    ])
    assert.equal((await tailHelperLines(path, 200))?.length, 3)
    await rm(root, { recursive: true, force: true })
  })
})
