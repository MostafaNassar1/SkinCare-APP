import { Alert } from '@mantine/core'
import type { ReactNode } from 'react'
import { colors } from '../theme/theme'

/** A message inside a page: amber = needs attention, teal = information. Red is for safety only. */
export function Notice({
  title, children, tone = 'warn',
}: { title?: string; children?: ReactNode; tone?: 'warn' | 'info' }) {
  const [background, text] =
    tone === 'warn' ? [colors.warnSoft, '#6E440A'] : [colors.mist, colors.ink]
  return (
    <Alert
      title={title} mb="md" role={tone === 'warn' ? 'alert' : 'status'}
      styles={{
        root: { background, border: 0 },
        title: { color: text },
        message: { color: text },
      }}
    >
      {children}
    </Alert>
  )
}
