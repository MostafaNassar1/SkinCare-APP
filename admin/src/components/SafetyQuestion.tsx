import { Button, Group, Stack, Text } from '@mantine/core'
import type { ReactNode } from 'react'
import type { SafetyImpact } from '../api/types'
import { count } from '../format'
import { colors } from '../theme/theme'

/** Before a change that pauses or brings back steps in saved routines: the number first (design
 * page 6). Nothing is saved until the admin says so. */
export function SafetyQuestion({ impact, saving, onBack, onConfirm, children }: {
  impact: SafetyImpact; saving: boolean; onBack: () => void; onConfirm: () => void
  children: ReactNode
}) {
  // under 5 users the server gives no number, so it cannot point at a person
  const routines = impact.users ?? 'fewer than 5'
  const steps = impact.steps === null ? 'the steps' : count(impact.steps, 'step')
  const words = {
    pause: `Save and pause ${steps}`,
    resume: `Save and bring back ${steps}`,
    both: 'Save the change',
  }
  return (
    <Stack>
      <Text ff="heading" fz={20}>This change affects {routines} routines</Text>
      {children}
      <Group justify="flex-end">
        <Button variant="default" onClick={onBack} disabled={saving} autoFocus>Go back</Button>
        <Button color={colors.alert} onClick={onConfirm} loading={saving}>{words[impact.effect]}</Button>
      </Group>
    </Stack>
  )
}
