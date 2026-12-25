import { describe, expect, it } from 'vitest'
import { en } from '@/i18n/en'
import { formatTemplate, translate } from '@/i18n'
import { zhHans } from '@/i18n/zh-Hans'

describe('i18n localization', () => {
  it('maintains complete key parity between en and zh-Hans dictionaries', () => {
    const missingInZh = Object.keys(en).filter((k) => !(k in zhHans))
    const missingInEn = Object.keys(zhHans).filter((k) => !(k in en))
    expect(missingInZh).toEqual([])
    expect(missingInEn).toEqual([])
  })

  it('substitutes Apple positional and sequential format specifiers cleanly', () => {
    expect(translate('en', 'Step %lld of %lld', 2, 5)).toBe('Step 2 of 5')
    expect(translate('zh-Hans', 'Step %lld of %lld', 2, 5)).toBe('第 2 步，共 5 步')
    expect(translate('en', '%.2f ms', 1.843)).toBe('1.84 ms')
    expect(translate('zh-Hans', '%.2f ms', 1.843)).toBe('1.84 毫秒')
    expect(translate('zh-Hans', 'Downloading the model · %lld%%', 41)).toBe('正在下载模型 · 41%')
    expect(translate('en', 'Downloading the model · %lld%%', 41)).toBe('Downloading the model · 41%')
    expect(formatTemplate('%2$@ then %1$@', ['first', 'second'])).toBe('second then first')
  })
})
