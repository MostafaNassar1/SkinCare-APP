import {
  Button, Center, Group, Loader, Paper, Select, Table, Text, TextInput, UnstyledButton,
} from '@mantine/core'
import { useDebouncedValue } from '@mantine/hooks'
import { useInfiniteQuery, useQuery } from '@tanstack/react-query'
import { Fragment, useState } from 'react'
import type { Admin, AuditEntry } from '../api/types'
import { useSession } from '../auth/useSession'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Problem } from '../components/Problem'
import { colors } from '../theme/theme'
import { actionText, areaNames, changesOf, whenText } from './auditText'

const periods = [
  { value: '7', label: 'Last 7 days' },
  { value: '30', label: 'Last 30 days' },
  { value: '365', label: 'Last year' },
  { value: '', label: 'Since the start' },
]
const areas = Object.entries(areaNames).map(([value, label]) => ({ value, label }))

/** Design page 19. */
export function AuditPage() {
  const session = useSession()
  const [text, setText] = useState('')
  const [search] = useDebouncedValue(text.trim(), 300)
  const [adminId, setAdminId] = useState('')
  const [area, setArea] = useState('')
  const [days, setDays] = useState('30')
  const [shown, setShown] = useState<number | null>(null)

  const admins = useQuery({
    queryKey: ['admins'], queryFn: () => session.request<Admin[]>('GET', '/admin/admins'),
  })
  const filters = { q: search, admin_id: adminId, area, days }
  const log = useInfiniteQuery({
    queryKey: ['audit', filters],
    initialPageParam: '',
    queryFn: ({ pageParam }) => {
      const query = new URLSearchParams(
        Object.entries({ ...filters, before_id: pageParam }).filter(([, value]) => value),
      )
      return session.request<{ entries: AuditEntry[]; has_more: boolean }>(
        'GET', `/admin/audit-log?${query}`,
      )
    },
    getNextPageParam: (page) => (page.has_more ? String(page.entries.at(-1)!.id) : undefined),
  })
  const entries = log.data?.pages.flatMap((page) => page.entries) ?? []

  return (
    <>
      <PageHead
        title="Audit log"
        subtitle="Every change made here. Nobody can edit or delete it from this website."
      />
      <Group mb="md" gap="sm" className="filters">
        <TextInput
          aria-label="Search" placeholder="Search" maxLength={100} w={300} value={text}
          onChange={(event) => setText(event.currentTarget.value)}
        />
        <Select
          aria-label="Admin" w={170} value={adminId} allowDeselect={false}
          onChange={(value) => setAdminId(value ?? '')}
          data={[
            { value: '', label: 'All admins' },
            ...(admins.data ?? []).map((a) => ({ value: String(a.id), label: a.full_name })),
          ]}
        />
        <Select
          aria-label="Page" w={170} value={area} allowDeselect={false}
          onChange={(value) => setArea(value ?? '')}
          data={[{ value: '', label: 'All pages' }, ...areas]}
        />
        <Select
          aria-label="Period" w={160} value={days} allowDeselect={false} data={periods}
          onChange={(value) => setDays(value ?? '')}
        />
      </Group>
      {log.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the log" /></Center>
      ) : log.isError ? (
        <Problem error={log.error} onRetry={() => void log.refetch()} retrying={log.isFetching} />
      ) : entries.length === 0 ? (
        <Paper withBorder p="lg" radius="lg"><Text>No changes found.</Text></Paper>
      ) : (
        <>
          <ListTable minWidth={640}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>When</Table.Th><Table.Th>Who</Table.Th><Table.Th>What</Table.Th>
                  <Table.Th aria-label="Details" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {entries.map((entry) => (
                  <Row
                    key={entry.id} entry={entry} open={shown === entry.id}
                    onToggle={() => setShown(shown === entry.id ? null : entry.id)}
                  />
                ))}
              </Table.Tbody>
            </ListTable>
          {log.hasNextPage && (
            <Center mt="md">
              <Button
                variant="default" loading={log.isFetchingNextPage}
                onClick={() => void log.fetchNextPage()}
              >
                Show older changes
              </Button>
            </Center>
          )}
        </>
      )}
    </>
  )
}

function Row({ entry, open, onToggle }: {
  entry: AuditEntry; open: boolean; onToggle: () => void
}) {
  const changes = changesOf(entry)
  return (
    <Fragment>
      <Table.Tr>
        <Table.Td style={{ whiteSpace: 'nowrap' }}>{whenText(entry.at)}</Table.Td>
        <Table.Td data-label="Who" className="long">{entry.admin_name ?? 'On the server'}</Table.Td>
        <Table.Td data-label="What" className="long">{actionText(entry.action)} <b>{entry.label}</b></Table.Td>
        <Table.Td className="actions">
          {changes.length > 0 && (
            <UnstyledButton className="link" onClick={onToggle} aria-expanded={open}>
              {open ? 'Hide' : 'Show'}
            </UnstyledButton>
          )}
        </Table.Td>
      </Table.Tr>
      {open && (
        <Table.Tr>
          <Table.Td colSpan={4} bg={colors.background}>
            <ListTable minWidth={480} aria-label="Before and after">
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Field</Table.Th><Table.Th>Before</Table.Th><Table.Th>After</Table.Th>
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {changes.map((change) => (
                  <Table.Tr key={change.field}>
                    <Table.Td w="20%">{change.field}</Table.Td>
                    <Table.Td w="40%" data-label="Before" className="long">{change.before}</Table.Td>
                    <Table.Td data-label="After" className="long">{change.after}</Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          </Table.Td>
        </Table.Tr>
      )}
    </Fragment>
  )
}
