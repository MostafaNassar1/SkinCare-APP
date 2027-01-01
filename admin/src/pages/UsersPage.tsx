import { Center, Group, Loader, Select, Table, TextInput } from '@mantine/core'
import { useDebouncedValue } from '@mantine/hooks'
import { useState } from 'react'
import { Link } from 'react-router'
import { signUpNames } from '../api/types'
import { USERS_PER_PAGE, useUsers } from '../api/useUsers'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { Problem } from '../components/Problem'
import { UserStatus } from '../components/UserStatus'
import { count, dayText } from '../format'

const statuses = [
  { value: '', label: 'All accounts' },
  { value: 'active', label: 'Active' },
  { value: 'disabled', label: 'Disabled' },
]

/** Design page 15. */
export function UsersPage() {
  const [text, setText] = useState('')
  const [search] = useDebouncedValue(text.trim(), 300)
  const [status, setStatus] = useState('')
  const [page, setPage] = useState(0)
  const users = useUsers({ text: search, status, page })
  const { users: rows = [], total = 0 } = users.data ?? {}

  // the last page may have emptied since (an account was deleted): show the one that is now last
  const last = Math.max(0, Math.ceil(total / USERS_PER_PAGE) - 1)
  if (users.data && page > last) setPage(last)

  return (
    <>
      <PageHead
        title="Users"
        subtitle={`${users.data && !search && !status ? `${count(total, 'account')}. ` : ''}Account data only: photos and health data never reach this website.`}
      />
      <Group mb="md" gap="sm" className="filters">
        <TextInput
          aria-label="Search" placeholder="Name, email or #number" maxLength={100} w={300}
          value={text} onChange={(event) => { setText(event.currentTarget.value); setPage(0) }}
        />
        <Select
          aria-label="Status" w={170} value={status} allowDeselect={false} data={statuses}
          onChange={(value) => { setStatus(value ?? ''); setPage(0) }}
        />
      </Group>
      {users.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the users" /></Center>
      ) : users.isError ? (
        <Problem
          error={users.error} onRetry={() => void users.refetch()} retrying={users.isFetching}
        />
      ) : (
        <>
          {rows.length > 0 && (
            <ListTable minWidth={820}>
                <Table.Thead>
                  <Table.Tr>
                    <Table.Th>Name</Table.Th><Table.Th>Email</Table.Th><Table.Th>Signed up</Table.Th>
                    <Table.Th>With</Table.Th><Table.Th>Scans</Table.Th><Table.Th>Status</Table.Th>
                    <Table.Th aria-label="Actions" />
                  </Table.Tr>
                </Table.Thead>
                <Table.Tbody>
                  {rows.map((user) => (
                    <Table.Tr key={user.id}>
                      <Table.Td fw={700} className="long">{user.full_name}</Table.Td>
                      <Table.Td data-label="Email" className="long">{user.email}</Table.Td>
                      <Table.Td data-label="Signed up" style={{ whiteSpace: 'nowrap' }}>{dayText(user.created_at)}</Table.Td>
                      <Table.Td data-label="With">{signUpNames[user.signed_up_with]}</Table.Td>
                      <Table.Td data-label="Scans">{user.scans}</Table.Td>
                      <Table.Td data-label="Status"><UserStatus user={user} /></Table.Td>
                      <Table.Td className="actions">
                        <Link
                          className="link" to={`/users/${user.id}`}
                          aria-label={`Open ${user.full_name}, ${user.email}`}
                        >
                          Open
                        </Link>
                      </Table.Td>
                    </Table.Tr>
                  ))}
                </Table.Tbody>
              </ListTable>
          )}
          <Pager
            page={{ current: page, start: page * USERS_PER_PAGE, rows, total }} onPage={setPage}
          />
        </>
      )}
    </>
  )
}
