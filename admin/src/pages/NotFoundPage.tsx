import { Anchor, Stack, Title } from '@mantine/core'
import { Link } from 'react-router'
import { EntryCard } from '../components/EntryCard'

export function NotFoundPage() {
  return (
    <EntryCard>
      <Stack gap="xs">
        <Title order={1} fz={24}>This page does not exist</Title>
        <Anchor component={Link} to="/">Go to the start page</Anchor>
      </Stack>
    </EntryCard>
  )
}
