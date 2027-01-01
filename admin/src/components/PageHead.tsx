import { Group, Text, Title } from '@mantine/core'
import type { ReactNode } from 'react'
import { colors } from '../theme/theme'

export function PageHead({
  title, subtitle, action,
}: { title: string; subtitle: string; action?: ReactNode }) {
  return (
    <Group justify="space-between" align="flex-start" mb="lg">
      <div style={{ minWidth: 0, overflowWrap: 'anywhere' }}>
        <title>{`${title} · SkinCare Admin`}</title>
        <Title order={1} fz={28}>{title}</Title>
        <Text c={colors.muted}>{subtitle}</Text>
      </div>
      {action}
    </Group>
  )
}
