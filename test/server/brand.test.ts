// The names bb derives from the package must agree with src/shared/brand.ts and its Swift mirror (SPEC §1.2).
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, it } from 'node:test'
import { CONTRACT } from '../../src/contract/v1.ts'
import { CLI_NAME, HELPER_BUNDLE_ID, HELPER_NAME, PLUGIN_ID } from '../../src/shared/brand.ts'

const root = join(import.meta.dirname, '..', '..')
const pkg = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')) as {
  name: string
  engines: Record<string, string>
  bb: { name: string; server: string; skills: string[]; app?: string; branding: { icon: string } }
  dependencies: Record<string, string>
  devDependencies: Record<string, string>
}

describe('brand', () => {
  it('is Домовой / domovoy everywhere bb looks', () => {
    assert.equal(PLUGIN_ID, 'domovoy')
    assert.equal(pkg.name, `bb-plugin-${PLUGIN_ID}`)
    assert.equal(CLI_NAME, 'domovoy')
    assert.equal(HELPER_NAME, 'Domovoy')
    assert.equal(HELPER_BUNDLE_ID, 'local.domovoy.helper')
    assert.match(pkg.bb.name, /^Домовой/)
    assert.deepEqual(pkg.engines, { bb: '>=0.52', bbPluginSdk: '>=0.6.255' })
    assert.ok(existsSync(join(root, pkg.bb.branding.icon)), 'branding icon exists')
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
  it('keeps the Swift brand mirror in step (names and contract)', () => {
    const swift = readFileSync(join(root, 'native', 'Sources', 'App', 'Brand.swift'), 'utf8')
    const value = (name: string) => new RegExp(`static let ${name} = "([^"]*)"`).exec(swift)?.[1]
    assert.equal(value('pluginId'), PLUGIN_ID)
    assert.equal(value('helperName'), HELPER_NAME)
    assert.equal(value('bundleIdentifier'), HELPER_BUNDLE_ID)
    const contract = readFileSync(join(root, 'native', 'Sources', 'Model', 'Contract.swift'), 'utf8')
    assert.match(contract, new RegExp(`static let id = "${CONTRACT.replace('.', '\\.')}"`))
  })
})
