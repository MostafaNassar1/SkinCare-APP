import { expect, test } from 'vitest'
import { colors } from './theme'

function luminance(hex: string) {
  const [r, g, b] = [1, 3, 5].map((i) => {
    const c = parseInt(hex.slice(i, i + 2), 16) / 255
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  })
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

function contrast(a: string, b: string) {
  const [light, dark] = [luminance(a), luminance(b)].sort((x, y) => y - x)
  return (light + 0.05) / (dark + 0.05)
}

const white = '#FFFFFF'

test.each([
  ['button text', white, colors.teal],
  ['text on the page', colors.ink, colors.background],
  ['muted text on the page', colors.muted, colors.background],
  ['chosen menu row', colors.tealDark, colors.mist],
  ['warning', colors.warn, colors.warnSoft],
  ['safety alert', colors.alert, colors.alertSoft],
  ['active tag', colors.success, colors.successSoft],
])('%s is readable (at least 4.5 : 1)', (_name, text, background) => {
  expect(contrast(text, background)).toBeGreaterThanOrEqual(4.5)
})
