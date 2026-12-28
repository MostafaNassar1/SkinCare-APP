import { Group, Text, UnstyledButton } from '@mantine/core'
import { colors } from '../theme/theme'
import type { pageOf } from './paging'

export function Pager({ page, onPage }: {
  page: ReturnType<typeof pageOf>; onPage: (page: number) => void
}) {
  const { current, start, rows, total } = page
  return (
    <Group mt="md" gap="md">
      <Text fz={14} c={colors.muted} role="status">
        {total === 0 ? 'Nothing found' : `Showing ${start + 1} to ${start + rows.length} of ${total}`}
      </Text>
      {current > 0 && (
        <UnstyledButton className="link" onClick={() => onPage(current - 1)}>Previous page</UnstyledButton>
      )}
      {start + rows.length < total && (
        <UnstyledButton className="link" onClick={() => onPage(current + 1)}>Next page</UnstyledButton>
      )}
    </Group>
  )
}
