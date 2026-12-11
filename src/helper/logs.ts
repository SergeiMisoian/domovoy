// Logging (SPEC §10.12). Owned by WP-2 (plugin-server).
//   - plugin lines: `[domovoy] <area>: <msg>` through bb.log; debug lines only while the `debugLog` setting is on;
//   - helper lines: JSON `{"lvl","area","msg"}` on stderr / stdout and `log` WS messages, re-logged as
//     `[domovoy:helper] <area>: <msg>`; non-JSON lines pass through as info;
//   - `bb domovoy logs` reads the helper lines back from bb's plugin log (`logs/plugin.log` next to the storage dir),
//     falling back to the last lines kept in memory since this load;
//   - never logged: the token (redacted if the helper ever prints it), thread text beyond 80 characters, answers.
import { open, type FileHandle } from 'node:fs/promises'
import { dirname, join } from 'node:path'
import type { Logger } from '../contract/seams.ts'
import { HELPER_LOG_PREFIX, LOG_PREFIX } from '../shared/brand.ts'

export type Level = 'debug' | 'info' | 'warn' | 'error'
const LEVELS: readonly Level[] = ['debug', 'info', 'warn', 'error']
const RING_SIZE = 500
const MAX_LINE = 2_000

export interface HelperLine {
  level: Level
  area: string
  msg: string
}

/** One helper output line → level, area, message. */
export function parseHelperLine(line: string): HelperLine {
  const trimmed = line.trim()
  if (trimmed.startsWith('{')) {
    try {
      const value = JSON.parse(trimmed) as { lvl?: unknown; area?: unknown; msg?: unknown }
      if (typeof value.msg === 'string') {
        const level = LEVELS.includes(value.lvl as Level) ? (value.lvl as Level) : 'info'
        const area = typeof value.area === 'string' && value.area !== '' ? value.area.slice(0, 40) : 'helper'
        return { level, area, msg: value.msg }
      }
    } catch {
      // not JSON: pass through
    }
  }
  return { level: 'info', area: 'out', msg: trimmed }
}

export class PluginLog {
  private readonly base: Logger
  private readonly debugOn: () => boolean
  private readonly now: () => number
  private readonly ring: string[] = []
  private secrets: string[] = []

  constructor(base: Logger, debugOn: () => boolean, now: () => number = Date.now) {
    this.base = base
    this.debugOn = debugOn
    this.now = now
  }

  /** A logger whose lines read `[domovoy] <area>: …`. */
  area(name: string): Logger {
    const write = (level: Level, message: string) => {
      if (level === 'debug' && !this.debugOn()) return
      // Messages that already name their area (`model: …`) keep it once.
      const text = message.startsWith(`${name}: `) ? message : `${name}: ${message}`
      this.base[level](`${LOG_PREFIX} ${this.redact(text).slice(0, MAX_LINE)}`)
    }
    return {
      debug: (m) => write('debug', m),
      info: (m) => write('info', m),
      warn: (m) => write('warn', m),
      error: (m) => write('error', m),
    }
  }

  /** Values that must never reach the log (the current plugin token). */
  setSecrets(values: readonly string[]): void {
    this.secrets = values.filter((v) => v.length >= 8)
  }

  /** A helper line (already parsed); kept in the ring for `bb domovoy logs`. */
  helper(line: HelperLine): void {
    const text = `${line.area}: ${this.redact(line.msg).slice(0, MAX_LINE)}`
    this.ring.push(`${new Date(this.now()).toISOString()} ${line.level.padEnd(5)} ${text}`)
    if (this.ring.length > RING_SIZE) this.ring.splice(0, this.ring.length - RING_SIZE)
    if (line.level === 'debug' && !this.debugOn()) return
    this.base[line.level](`${HELPER_LOG_PREFIX} ${text}`)
  }

  /** The last `n` helper lines, oldest first. */
  recent(n: number): string[] {
    return this.ring.slice(-Math.max(0, n))
  }

  private redact(text: string): string {
    let out = text
    for (const secret of this.secrets) if (out.includes(secret)) out = out.split(secret).join('***')
    return out
  }
}

/** bb's per-plugin log next to the storage dir: `~/.bb/plugins/<id>/files` → `~/.bb/plugins/<id>/logs/plugin.log`. */
export function pluginLogPath(filesDir: string): string {
  return join(dirname(filesDir), 'logs', 'plugin.log')
}

const TAIL_BYTES = 2 * 1024 * 1024

/**
 * The last `n` helper lines (`[domovoy:helper] …`) from bb's plugin log (JSON lines `{"ts","level","message"}`),
 * oldest first. Reads at most the last 2 MB. null when the file is missing or unreadable.
 */
export async function tailHelperLines(path: string, n: number): Promise<string[] | null> {
  let handle: FileHandle
  try {
    handle = await open(path, 'r')
  } catch {
    return null
  }
  try {
    const { size } = await handle.stat()
    const length = Math.min(size, TAIL_BYTES)
    const buffer = Buffer.alloc(length)
    await handle.read(buffer, 0, length, size - length)
    const lines = buffer.toString('utf8').split('\n')
    if (size > length) lines.shift() // a partial first line
    const out: string[] = []
    for (const raw of lines) {
      if (!raw.includes(HELPER_LOG_PREFIX)) continue
      try {
        const entry = JSON.parse(raw) as { ts?: unknown; level?: unknown; message?: unknown }
        if (typeof entry.message !== 'string') continue
        const at = typeof entry.ts === 'number' ? new Date(entry.ts).toISOString() : '-'
        const level = typeof entry.level === 'string' ? entry.level : 'info'
        out.push(`${at} ${level.padEnd(5)} ${entry.message.slice(entry.message.indexOf(HELPER_LOG_PREFIX) + HELPER_LOG_PREFIX.length).trim()}`)
      } catch {
        out.push(raw.slice(0, MAX_LINE))
      }
    }
    return out.slice(-Math.max(0, n))
  } catch {
    return null
  } finally {
    await handle.close().catch(() => undefined)
  }
}
