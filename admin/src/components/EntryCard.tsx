import { Group, Paper, Text } from '@mantine/core'
import type { ReactNode } from 'react'
import { colors } from '../theme/theme'

/** The centred card of the pages outside the menu (login, server off). */
export function EntryCard({ children }: { children: ReactNode }) {
  return (
    <main className="entry">
      <Paper withBorder radius="lg" p={34} w="100%" maw={400}>
        <Group gap="sm" mb="lg">
          <span
            style={{
              background: colors.teal, borderRadius: 10, width: 38, height: 38,
              display: 'grid', placeItems: 'center',
            }}
          >
            <img src="/leaves.png" alt="" width={26} />
          </span>
          <Text ff="heading" fz={22}>SkinCare Admin</Text>
        </Group>
        {children}
      </Paper>
    </main>
  )
}
