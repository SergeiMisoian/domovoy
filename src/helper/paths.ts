// Paths of the plugin and its native helper (SPEC §1.2, §10.2, §10.9). Owned by WP-2 (plugin-server).
import { existsSync } from 'node:fs'
import { readdir } from 'node:fs/promises'
import { dirname, join } from 'node:path'

/** Walks up from `fromDir` to the plugin root (works for server.ts and dist/server.js) [V sdk.md]. */
export function pluginRoot(fromDir: string): string {
  let dir = fromDir
  for (let i = 0; i < 8; i += 1) {
    if (existsSync(join(dir, 'package.json')) && existsSync(join(dir, 'native', 'Sources'))) return dir
    const parent = dirname(dir)
    if (parent === dir) break
    dir = parent
  }
  throw new Error(`native/Sources not found above ${fromDir}`)
}

/** Plain code-unit order (never locale order), so TS and `LC_ALL=C sort` in native/build.sh agree. */
export function byteOrder(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0
}

/**
 * Every `*.swift` under `sourcesDir`, recursive, as POSIX paths relative to it, sorted by byte order of the whole
 * relative path. Hidden entries (".…") are skipped. This list is both the compile order and the hash input.
 */
export async function sortedSwiftFiles(sourcesDir: string): Promise<string[]> {
  const out: string[] = []
  const walk = async (dir: string, prefix: string): Promise<void> => {
    for (const entry of await readdir(dir, { withFileTypes: true })) {
      if (entry.name.startsWith('.')) continue
      const rel = prefix === '' ? entry.name : `${prefix}/${entry.name}`
      if (entry.isDirectory()) await walk(join(dir, entry.name), rel)
      else if (entry.isFile() && entry.name.endsWith('.swift')) out.push(rel)
    }
  }
  await walk(sourcesDir, '')
  return out.sort(byteOrder)
}

/** Files of the helper inside the plugin's storage directory (SPEC §1.2). */
export function helperFiles(filesDir: string): { cacheDir: string; pidFile: string; lockFile: string } {
  return {
    cacheDir: join(filesDir, 'native'),
    pidFile: join(filesDir, 'helper.pid'),
    lockFile: join(filesDir, 'helper.lock'),
  }
}
