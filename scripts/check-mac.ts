import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import type { Geometry } from '../src/contract/v1.ts'
import { MIN_MACOS, swiftVersionOk } from '../src/helper/build.ts'

// Compare the camera reservation reported by AppKit with the helper's public geometry.
// This is a read-only check. StageGeometry owns placement, including its safety limits.
export interface Display {
  builtIn: boolean
  w: number
  h: number
  scale: number
  visibleTop: number
  safeTop: number
  leftEnd?: number
  rightStart?: number
}

export function displayProfile(screens: Display[]) {
  const primary = screens[0]
  if (!primary) throw new Error('NSScreen не видит дисплеев. Запусти проверку в графическом сеансе на целевом Mac.')
  for (const screen of screens) {
    const { builtIn, safeTop, leftEnd, rightStart } = screen
    if (!builtIn || safeTop <= 0 || leftEnd == null || rightStart == null || rightStart - leftEnd <= 40) continue
    // Mirror StageGeometry.init and compactBottom. Only physical space can host the strip.
    const measuredNotch = { w: rightStart - leftEnd, h: safeTop }
    const notch = { w: Math.min(measuredNotch.w, screen.w * 0.45), h: Math.min(64, Math.max(18, safeTop)) }
    const menuBar = screen.visibleTop || Math.max(notch.h + 1, 24)
    const lineHeight = Math.min(1, Math.max(0, screen.visibleTop - notch.h))
    return { screen, mode: 'notch', measuredNotch, notch, menuBar, lineHeight }
  }
  return { screen: primary, mode: 'capsule', measuredNotch: null, notch: null, menuBar: primary.visibleTop || 24, lineHeight: null }
}

export type Report = Pick<Geometry, 'mode' | 'screen' | 'notch' | 'menuBar'>
interface Status {
  helper: { phase: string; build: { hash: string } | null }
  bridge: { sockets: number; hello: { contract: string; helper: string; geometry: Report | null } | null }
}

export function verifyDisplay(profile: ReturnType<typeof displayProfile>, { helper, bridge }: Status) {
  const hello = bridge?.hello
  if (helper?.phase !== 'running' || bridge?.sockets !== 1 || !hello?.geometry ||
      hello.contract !== 'domovoy.v1' || !helper.build?.hash || hello.helper !== helper.build.hash) {
    throw new Error('Нет подтверждённого подключения Домового. Проверь bb domovoy doctor и дождись завершения сборки.')
  }
  const actual = hello.geometry
  const { screen, mode, notch, menuBar } = profile
  const differences: string[] = []
  if (actual.mode !== mode) differences.push('mode')
  if (actual.screen?.w !== screen.w || actual.screen?.h !== screen.h) differences.push('screen')
  if (actual.screen?.scale !== screen.scale) differences.push('scale')
  if (notch ? actual.notch?.w !== notch.w || actual.notch?.h !== notch.h : actual.notch !== null) differences.push('notch')
  if (actual.menuBar !== menuBar) differences.push('menuBar')
  if (differences.length) {
    throw new Error(`Данные при подключении расходятся с расчётом по AppKit (${differences.join(', ')}). См. docs/INSTALL.md.`)
  }
}

function read(command: string, ...args: string[]) {
  return execFileSync(command, args, { encoding: 'utf8', timeout: 60_000, stdio: ['ignore', 'pipe', 'inherit'] }).trim()
}

function checkMac(args: string[]) {
  if (args.length && (args.length !== 1 || args[0] !== '--verify')) {
    throw new Error('npm run check:mac [-- --verify]')
  }
  if (process.platform !== 'darwin') throw new Error('Запусти проверку на Mac, где работает сервер BB.')
  const macOS = read('sw_vers', '-productVersion')
  if (parseInt(macOS, 10) < Number(MIN_MACOS) || read('sysctl', '-n', 'hw.optional.arm64') !== '1') {
    throw new Error(`Домовой требует Apple Silicon и macOS ${MIN_MACOS} или новее.`)
  }
  const swift = read('xcrun', 'swiftc', '--version')
  if (!swiftVersionOk(swift)) throw new Error('Нужны Command Line Tools со Swift 5.10 или новее.')
  const bb = read('bb', '--version')
  const screens: Display[] = JSON.parse(read('xcrun', 'swift', fileURLToPath(new URL('./displays.swift', import.meta.url))))
  const profile = displayProfile(screens)
  const { screen, ...layout } = profile
  console.log(JSON.stringify({
    model: read('sysctl', '-n', 'hw.model'), chip: read('sysctl', '-n', 'machdep.cpu.brand_string'),
    macOS, bb, swift: swift.split('\n')[0], screens, selected: screens.indexOf(screen), ...layout,
  }, null, 2))
  if (args[0] === '--verify') {
    verifyDisplay(profile, JSON.parse(read('bb', 'domovoy', 'status', '--json')))
    console.log('Домовой подключён. Геометрия при подключении совпадает с расчётом по AppKit.')
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    checkMac(process.argv.slice(2))
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Не удалось проверить Mac.')
    process.exitCode = 1
  }
}
