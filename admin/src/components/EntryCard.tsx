import { Group, Paper, Text } from '@mantine/core'
import type { ReactNode } from 'react'
import { Logo } from './Logo'

/** The centred card of the pages outside the menu (login, server off). */
export function EntryCard({ children }: { children: ReactNode }) {
  return (
    <main className="entry">
      <Paper withBorder radius="lg" p={{ base: 24, xs: 34 }} w="100%" maw={400}>
        <Group gap="sm" mb="lg">
          <Logo />
          <Text ff="heading" fz={22}>SkinCare Admin</Text>
        </Group>
        {children}
      </Paper>
    </main>
  )
}
