import assert from 'node:assert/strict'
import { it } from 'node:test'
import { displayProfile, verifyDisplay, type Display, type Report } from '../scripts/check-mac.ts'

const external = { builtIn: false, w: 1920, h: 1080, scale: 1, visibleTop: 25, safeTop: 0 }
const laptop = { builtIn: true, w: 1512, h: 982, scale: 2, visibleTop: 33, safeTop: 32, leftEnd: 663.5, rightStart: 848.5 }

it('uses the built-in camera gap in points even when the menu bar is on an external monitor', () => {
  const profile = displayProfile([external, laptop])
  assert.equal(profile.screen, laptop)
  assert.equal(profile.mode, 'notch')
  assert.deepEqual(profile.notch, { w: 185, h: 32 })
  assert.equal(profile.lineHeight, 1)
})

it('requires a real display and uses the menu-bar screen for a capsule without a usable built-in cutout', () => {
  assert.throws(() => displayProfile([]), /NSScreen/)
  const primary = { ...laptop, builtIn: false }
  const profile = displayProfile([primary, { ...external, builtIn: true }])
  assert.equal(profile.screen, primary)
  assert.equal(profile.mode, 'capsule')
  assert.equal(profile.notch, null)
  assert.equal(displayProfile([{ ...laptop, visibleTop: 0 }]).lineHeight, 0)
  assert.equal(displayProfile([{ ...laptop, visibleTop: 32.5 }]).lineHeight, 0.5)
})

const geometry = { mode: 'notch' as const, screen: { w: 1512, h: 982, scale: 2 }, notch: { w: 185, h: 32 }, menuBar: 33 }
const helper = { phase: 'running', build: { hash: 'a' } }
const bridge = { sockets: 1, hello: { helper: 'a', contract: 'domovoy.v1', geometry } }

it('requires a running helper and a connected, current hello before accepting a matching screen', () => {
  const profile = displayProfile([laptop])
  verifyDisplay(profile, { helper, bridge })
  assert.throws(() => verifyDisplay(profile, { helper: { ...helper, phase: 'building' }, bridge }))
  assert.throws(() => verifyDisplay(profile, { helper, bridge: { ...bridge, sockets: 0 } }))
  assert.throws(() => verifyDisplay(profile, { helper, bridge: { ...bridge, hello: null } }))
  assert.throws(() => verifyDisplay(profile, { helper, bridge: { ...bridge, hello: { ...bridge.hello, helper: 'b' } } }))
})

function verify(screen: Display, report: Report) {
  verifyDisplay(displayProfile([screen]), { helper, bridge: { ...bridge, hello: { ...bridge.hello, geometry: report } } })
}

it('rejects stale dimensions, scale, notch, menu band or mode and accepts a real capsule', () => {
  for (const screen of [
    { ...laptop, scale: 1 }, { ...laptop, w: 1728 }, { ...laptop, leftEnd: 670 },
    { ...laptop, safeTop: 30 }, { ...laptop, visibleTop: 34 }, { ...laptop, builtIn: false },
  ]) assert.throws(() => verify(screen, geometry), /AppKit/)
  verify(external, { mode: 'capsule', screen: { w: 1920, h: 1080, scale: 1 }, notch: null, menuBar: 25 })
})

it('checks the reported layout fallback when the menu bar is hidden, without inventing room for a line', () => {
  const hiddenExternal = { ...external, visibleTop: 0 }
  const hiddenLaptop = { ...laptop, visibleTop: 0 }
  const capsule = { mode: 'capsule' as const, screen: { w: 1920, h: 1080, scale: 1 }, notch: null, menuBar: 24 }
  verify(hiddenExternal, capsule)
  verify(hiddenLaptop, geometry)
  assert.throws(() => verify(hiddenExternal, { ...capsule, menuBar: 25 }), /menuBar/)
  assert.throws(() => verify(hiddenLaptop, { ...geometry, menuBar: 0 }), /menuBar/)
  assert.throws(() => verify(hiddenLaptop, { ...geometry, menuBar: 120 }), /menuBar/)
})

it('keeps raw camera measurements separate from the limits checked in ShellGeometrySuite', () => {
  const narrow = { ...laptop, w: 300, h: 400, leftEnd: 50, rightStart: 250, safeTop: 80, visibleTop: 30 }
  const profile = displayProfile([narrow])
  assert.deepEqual(profile.measuredNotch, { w: 200, h: 80 })
  assert.deepEqual(profile.notch, { w: 135, h: 64 })
  assert.equal(profile.lineHeight, 0)
  const low = displayProfile([{ ...laptop, safeTop: 12, visibleTop: 0 }])
  assert.equal(low.notch?.h, 18)
  assert.equal(low.menuBar, 24)
})
