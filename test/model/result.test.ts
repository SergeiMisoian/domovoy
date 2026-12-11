// SPEC §6.8 Итог extraction: lead paragraph (RU / EN, heading or bold), else the first sentence of the last paragraph;
// Markdown stripped, ≤ 160 characters on a word boundary; PR / MR links; «В ответе есть вопрос».
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { extractResult, hasQuestion, prLink, resultLine } from '../../src/model/result.ts'

describe('resultLine', () => {
  it('takes the first paragraph starting with Итог / Итого / Результат / Готово (RU)', () => {
    const text = [
      'Разобрал логи и поправил импорт.',
      '',
      '**Итог:** 6 встреч, 3 решения и 2 новые задачи в `Asana`; письмо Kalinka ждёт вашего согласования.',
      '',
      'Детали ниже.',
    ].join('\n')
    assert.equal(resultLine(text), 'Итог: 6 встреч, 3 решения и 2 новые задачи в Asana; письмо Kalinka ждёт вашего согласования.')
    assert.equal(resultLine('Сделал.\n\nИтого — 3 файла поправлено.'), 'Итого — 3 файла поправлено.')
    assert.equal(resultLine('Готово: ветка пересобрана, тесты зелёные.'), 'Готово: ветка пересобрана, тесты зелёные.')
  })

  it('takes the English lead words and a heading form; a lone heading uses the paragraph under it', () => {
    assert.equal(resultLine('Some context.\n\n## Summary\n\nMerged the fix and the [PR](https://x) is green.'), 'Merged the fix and the PR is green.')
    assert.equal(resultLine('Done — all 24 judges ran.'), 'Done — all 24 judges ran.')
    assert.equal(resultLine('### Result: 22 green, 2 empty answers'), 'Result: 22 green, 2 empty answers')
  })

  it('does not take a word that merely starts with a lead word', () => {
    assert.equal(resultLine('Готовность 80 %.\n\nПоследний абзац. Второе предложение.'), 'Последний абзац.')
  })

  it('falls back to the first sentence of the last paragraph (code fences skipped)', () => {
    const text = 'Первый абзац.\n\n```ts\nconst x = 1\n```\n\nКонфликт разрешён. Тесты зелёные! Ещё что-то.'
    assert.equal(resultLine(text), 'Конфликт разрешён.')
    assert.equal(resultLine(''), '')
    assert.equal(resultLine(null), '')
  })

  it('cuts to ≤ 160 characters on a word boundary with «…»', () => {
    const long = `Итог: ${'очень длинная строка результата '.repeat(10)}`
    const line = resultLine(long)
    assert.ok(line.length <= 160, String(line.length))
    assert.ok(line.endsWith('…'))
    assert.ok(!/\s…$/.test(line))
  })
})

describe('facts', () => {
  it('finds the first GitHub PR or GitLab MR link', () => {
    assert.deepEqual(prLink('см. https://github.com/example/bb-plugins/pull/412.'), {
      label: 'PR #412',
      url: 'https://github.com/example/bb-plugins/pull/412',
    })
    assert.deepEqual(prLink('MR: https://gitlab.com/alpina/ai/-/merge_requests/57 и ещё https://github.com/a/b/pull/1'), {
      label: 'MR !57',
      url: 'https://gitlab.com/alpina/ai/-/merge_requests/57',
    })
    assert.equal(prLink('https://github.com/a/b/issues/3'), null)
  })

  it('flags a question: last paragraph ends with «?», or a «Нужно от вас» / Questions / Next steps title', () => {
    assert.equal(hasQuestion('Сделал.\n\nПоднять таймаут до 120 с?'), true)
    assert.equal(hasQuestion('Сделал.\n\n## Нужно от вас\n- согласовать письмо'), true)
    assert.equal(hasQuestion('Done.\n\n**Questions:**\n1. Ship it'), true)
    assert.equal(hasQuestion('Done.\n\nNext steps:\n- deploy'), true)
    assert.equal(hasQuestion('Done. All good.'), false)
    assert.equal(hasQuestion('Вопрос решён, всё работает.'), false)
  })

  it('builds the full Result', () => {
    const result = extractResult('Итог: прогон 24 судей завершён.\n\nhttps://github.com/x/y/pull/9', {
      durationMs: 63 * 60_000,
      children: { done: 22, total: 24, failed: 2 },
    })
    assert.deepEqual(result, {
      line: 'Итог: прогон 24 судей завершён.',
      facts: { durationMs: 3_780_000, children: { done: 22, total: 24, failed: 2 }, link: { label: 'PR #9', url: 'https://github.com/x/y/pull/9' } },
      hasQuestion: false,
    })
  })
})
