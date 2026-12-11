// The names bb derives from the package must agree with src/brand.ts.
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, it } from 'node:test'
import { CLI_NAME, HELPER_BUNDLE_ID, HELPER_NAME, PLUGIN_ID } from '../src/brand.ts'
import { PROTOCOL_VERSION } from '../src/contract.ts'

const root = join(import.meta.dirname, '..')
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')) as {
  name: string
  bb: { server: string; skills: string[]; app?: string }
  dependencies: Record<string, string>
  devDependencies: Record<string, string>
}

describe('brand', () => {
  it('matches the package name bb derives the plugin id from', () => {
    assert.equal(pkg.name, `bb-plugin-${PLUGIN_ID}`)
  })
  it('ships the agent skill under the plugin id', () => {
    const skill = readFileSync(join(root, 'skills', PLUGIN_ID, 'SKILL.md'), 'utf8')
    assert.match(skill, new RegExp(`^---\\nname: ${PLUGIN_ID}\\n`))
    assert.match(skill, new RegExp(`bb ${CLI_NAME} status`))
  })
  it('uses names the CLI and macOS accept', () => {
    assert.match(CLI_NAME, /^[a-z0-9-]+$/)
    assert.match(HELPER_NAME, /^[A-Za-z0-9]+$/)
    assert.match(HELPER_BUNDLE_ID, /^[a-z0-9.-]+$/i)
  })
  it('is headless: no app entry, the SDK stays an exact devDependency', () => {
    assert.equal(pkg.bb.app, undefined)
    assert.equal(pkg.bb.server, './server.ts')
    assert.deepEqual(pkg.bb.skills, ['skills'])
    assert.match(pkg.devDependencies['@get-bb/plugin-sdk'] ?? '', /^\d+\.\d+\.\d+$/)
    assert.equal(pkg.dependencies['@get-bb/plugin-sdk'], undefined)
  })
  it('keeps the Swift protocol constant in step when the mirror exists', () => {
    const brandSwift = join(root, 'native', 'Sources', 'Brand.swift')
    if (!existsSync(brandSwift)) return
    const match = /protocolVersion\s*=\s*(\d+)/.exec(readFileSync(brandSwift, 'utf8'))
    assert.equal(Number(match?.[1]), PROTOCOL_VERSION)
  })
})
