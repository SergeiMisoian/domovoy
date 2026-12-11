// Interaction mapping for every kind, approval resolutions, answer validation.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import {
  approvalResolution,
  fileChangeItemId,
  fileDiffsFromItem,
  interactionAlertBody,
  mapInteraction,
  validateAnswers,
} from '../../src/model/derive.ts'
import type { PendingInteraction } from '../../src/shared/sdk-types.ts'
import { FILE_ITEM, interactions } from '../support/fixtures.ts'

describe('mapInteraction', () => {
  it('maps a command approval', () => {
    const mapped = mapInteraction(interactions.command(), { lang: 'ru' })
    assert.equal(mapped?.kind, 'command')
    assert.equal(mapped?.title, 'npm test')
    assert.equal(mapped?.command, 'npm test\n--watch')
    assert.equal(mapped?.cwd, '/repo')
    assert.equal(mapped?.reason, 'needs network')
    assert.deepEqual(mapped?.decisions, ['allow_once', 'allow_for_session', 'deny'])
    assert.deepEqual(mapped?.questions, [])
    assert.equal(interactionAlertBody(mapped!), 'npm test --watch')
  })

  it('maps a file change with diffs read from its timeline item', () => {
    const raw = interactions.fileChange()
    assert.equal(fileChangeItemId(raw), 'item_file')
    const files = fileDiffsFromItem(FILE_ITEM, '/repo')
    assert.deepEqual(
      files.map((f) => [f.path, f.kind, f.additions, f.deletions]),
      [
        ['src/a.ts', 'update', 2, 1],
        ['src/b.ts', 'add', 1, 0],
      ],
    )
    const mapped = mapInteraction(raw, { lang: 'en', files })
    assert.equal(mapped?.kind, 'file_change')
    assert.equal(mapped?.title, 'Edit src/a.ts +1')
    assert.equal(mapped?.files.length, 2)
    assert.deepEqual(mapped?.decisions, ['allow_once', 'deny'])
    // Without diffs yet: a generic headline.
    assert.equal(mapInteraction(raw, { lang: 'ru' })?.title, 'Изменение файлов')
  })

  it('caps huge diffs and reports moves', () => {
    const files = fileDiffsFromItem(
      { changes: [{ path: 'a', kind: 'update', movePath: 'b', diff: `+${'x'.repeat(30_000)}`, truncation: { diffStats: { added: 900, removed: 3 } } }] },
      null,
    )
    assert.equal(files[0]?.kind, 'move')
    assert.equal(files[0]?.movePath, 'b')
    assert.ok((files[0]?.diff ?? '').length < 20_100)
    assert.equal(files[0]?.additions, 900)
    assert.equal(files[0]?.deletions, 3)
  })

  it('maps a permission grant with what it asks for', () => {
    const mapped = mapInteraction(interactions.permission(), { lang: 'en' })
    assert.equal(mapped?.kind, 'permission')
    assert.equal(mapped?.title, 'Permission request: Bash')
    assert.deepEqual(mapped?.grant, { read: ['/repo'], write: ['/repo/src'], network: true })
  })

  it('maps a plan review', () => {
    const mapped = mapInteraction(interactions.plan(), { lang: 'ru' })
    assert.equal(mapped?.kind, 'plan')
    assert.equal(mapped?.title, 'Проверка плана')
    assert.equal(mapped?.plan, '# Plan\n\n1. Read\n2. Write')
    assert.deepEqual(mapped?.decisions, ['allow_once', 'deny'])
  })

  it('maps a tool approval', () => {
    const mapped = mapInteraction(interactions.tool(), { lang: 'ru' })
    assert.equal(mapped?.kind, 'tool')
    assert.equal(mapped?.title, 'Create Asana task')
    assert.equal(mapped?.reason, 'in Ops')
  })

  it('maps a user question', () => {
    const mapped = mapInteraction(interactions.question(), { lang: 'ru' })
    assert.equal(mapped?.kind, 'question')
    assert.equal(mapped?.title, 'Env')
    assert.deepEqual(mapped?.decisions, [])
    assert.equal(mapped?.questions.length, 2)
    assert.deepEqual(mapped?.questions[0], {
      id: 'q1',
      prompt: 'Which environment?',
      shortLabel: 'Env',
      multiSelect: false,
      allowFreeText: true,
      required: true,
      options: [
        { label: 'Staging', value: 'staging', description: 'safe' },
        { label: 'Prod', value: 'prod', description: null },
      ],
    })
    assert.equal(mapped?.questions[1]?.required, false)
    assert.equal(interactionAlertBody(mapped!), 'Which environment?')
  })

  it('maps provider-defined requests and plugin forms to other', () => {
    assert.deepEqual(
      [mapInteraction(interactions.providerRequest(), { lang: 'en' })?.kind, mapInteraction(interactions.providerRequest(), { lang: 'en' })?.title],
      ['other', 'Fill the form'],
    )
    assert.deepEqual(
      [mapInteraction(interactions.pluginForm(), { lang: 'en' })?.kind, mapInteraction(interactions.pluginForm(), { lang: 'en' })?.title],
      ['other', 'Pick a date'],
    )
  })

  it('keeps only pending interactions', () => {
    for (const status of ['resolving', 'resolved', 'interrupted']) {
      const raw = { ...interactions.command(), status } as PendingInteraction
      assert.equal(mapInteraction(raw, { lang: 'en' }), null, status)
    }
  })
})

describe('approvalResolution', () => {
  it('allow_once carries no grant, except a permission request which grants what it asked', () => {
    assert.deepEqual(approvalResolution(interactions.command(), 'allow_once'), {
      ok: true,
      resolution: { decision: 'allow_once', grantedPermissions: null },
    })
    const permission = approvalResolution(interactions.permission(), 'allow_once')
    assert.equal(permission.ok, true)
    assert.deepEqual(permission.ok && permission.resolution, {
      decision: 'allow_once',
      grantedPermissions: { fileSystem: { read: ['/repo'], write: ['/repo/src'] }, network: { enabled: true } },
    })
  })
  it('allow_for_session carries the session grant', () => {
    const result = approvalResolution(interactions.command(), 'allow_for_session')
    assert.equal(result.ok && (result.resolution as { grantedPermissions: unknown }).grantedPermissions !== null, true)
  })
  it('refuses decisions bb did not offer and non-approvals', () => {
    assert.equal(approvalResolution(interactions.plan(), 'allow_for_session').ok, false)
    assert.equal(approvalResolution(interactions.question(), 'deny').ok, false)
    assert.deepEqual(approvalResolution(interactions.plan(), 'deny'), { ok: true, resolution: { decision: 'deny' } })
  })
})

describe('validateAnswers', () => {
  const questions = mapInteraction(interactions.question(), { lang: 'en' })?.questions ?? []
  it('accepts a valid answer set', () => {
    assert.equal(validateAnswers(questions, { q1: { selected: ['prod'] } }), null)
    assert.equal(validateAnswers(questions, { q1: { selected: [], freeText: 'local' }, q2: { selected: ['ops', 'dev'] } }), null)
  })
  it('rejects missing required, unknown ids, multi on single, unknown options, disallowed free text', () => {
    assert.match(validateAnswers(questions, {}) ?? '', /q1 needs an answer/)
    assert.match(validateAnswers(questions, { q1: { selected: ['prod'] }, q9: { selected: [] } }) ?? '', /unknown question q9/)
    assert.match(validateAnswers(questions, { q1: { selected: ['prod', 'staging'] } }) ?? '', /takes one option/)
    assert.match(validateAnswers(questions, { q1: { selected: ['qa'] } }) ?? '', /no option qa/)
    assert.match(validateAnswers(questions, { q1: { selected: ['prod'] }, q2: { selected: [], freeText: 'x' } }) ?? '', /free text/)
  })
})
