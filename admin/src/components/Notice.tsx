import { Alert } from '@mantine/core'
import type { ReactNode } from 'react'
import { colors } from '../theme/theme'

const tones = {
  warn: [colors.warnSoft, '#6E440A'],
  info: [colors.mist, colors.ink],
  alert: [colors.alertSoft, '#7A2A1D'],
}

/** A message inside a page: amber = needs attention, teal = information, red = safety only. */
export function Notice({
  title, children, tone = 'warn',
}: { title?: string; children?: ReactNode; tone?: keyof typeof tones }) {
  const [background, text] = tones[tone]
  return (
    <Alert
      title={title} mb="md" role={tone === 'info' ? 'status' : 'alert'}
      styles={{
        root: { background, border: 0 },
        title: { color: text },
        message: { color: text, overflowWrap: 'anywhere' },
      }}
    >
      {children}
    </Alert>
  )
}
