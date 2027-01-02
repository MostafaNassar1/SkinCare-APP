import { Button, Center, Group, Loader, Table, Text } from '@mantine/core'
import { Link } from 'react-router'
import { goalNames } from '../api/types'
import { useBadges } from '../api/useDaily'
import { BadgeCircle } from '../components/BadgePreview'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { count } from '../format'
import { colors } from '../theme/theme'

/** Design page 14. */
export function BadgesPage() {
  const badges = useBadges()
  const all = badges.data ?? []
  return (
    <>
      <PageHead
        title="Badges"
        subtitle={`${badges.data ? `${count(all.length, 'badge')}. ` : ''}A badge a user has earned is kept forever.`}
        action={<Button component={Link} to="/badges/new">Add badge</Button>}
      />
      {badges.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the badges" /></Center>
      ) : badges.isError ? (
        <Problem
          error={badges.error} onRetry={() => void badges.refetch()} retrying={badges.isFetching}
        />
      ) : (
        <>
          <ListTable minWidth={860}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Badge</Table.Th><Table.Th>Goal in words</Table.Th>
                  <Table.Th>Earned by</Table.Th><Table.Th>Goal</Table.Th>
                  <Table.Th>Users who have it</Table.Th><Table.Th>Status</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {all.map((badge) => (
                  <Table.Tr key={badge.id}>
                    <Table.Td>
                      <Group gap="sm" wrap="nowrap">
                        <BadgeCircle kind={badge.criteria_type} picture={badge.icon_url} size={40} />
                        <Text fz={14} fw={700}>{badge.title}</Text>
                      </Group>
                    </Table.Td>
                    <Table.Td data-label="Goal in words" className="long">{badge.description}</Table.Td>
                    <Table.Td data-label="Earned by">{goalNames[badge.criteria_type]}</Table.Td>
                    <Table.Td data-label="Goal">
                      {badge.criteria_type === 'streak_days'
                        ? count(badge.criteria_value, 'day') : badge.criteria_value}
                    </Table.Td>
                    <Table.Td data-label="Users who have it">{badge.users ?? 'Fewer than 5'}</Table.Td>
                    <Table.Td data-label="Status">
                      {badge.is_active ? <Tag tone="good">Active</Tag> : <Tag tone="plain">Off</Tag>}
                    </Table.Td>
                    <Table.Td className="actions">
                      <Link
                        className="link" to={`/badges/${badge.id}`} aria-label={`Edit ${badge.title}`}
                      >
                        Edit
                      </Link>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Text fz={14} c={colors.muted} mt="sm">
            Once somebody has earned a badge, its goal no longer changes: switch it off and add a new
            one. Its title and words can still be corrected.
          </Text>
        </>
      )}
    </>
  )
}
