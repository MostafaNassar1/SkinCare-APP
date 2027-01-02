import { Button, Center, Group, Loader, Select, Table, Text, TextInput } from '@mantine/core'
import { useState } from 'react'
import { Link } from 'react-router'
import { stepNames, type Suggestion } from '../api/types'
import { useChange } from '../api/useChange'
import { useSuggestions } from '../api/useProducts'
import { Notice } from '../components/Notice'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { ErrorNotice, Problem } from '../components/Problem'
import { count, dayText } from '../format'

/** Design page 10. */
export function ReviewListPage() {
  const suggestions = useSuggestions()
  const change = useChange(['suggestions'])
  const [text, setText] = useState('')
  const [status, setStatus] = useState<Suggestion['status']>('pending')
  const [page, setPage] = useState(0)

  const all = suggestions.data ?? []
  const having = (wanted: Suggestion['status']) => all.filter((item) => item.status === wanted)
  const shown = pageOf(having(status).filter((item) =>
    item.name.toLowerCase().includes(text.trim().toLowerCase())), page)
  const decide = (item: Suggestion, next: 'pending' | 'rejected') => change.mutate({
    method: 'PATCH', path: `/admin/suggestions/${item.id}`, body: { status: next },
  })

  return (
    <>
      <PageHead
        title="Review list"
        subtitle="Products users typed themselves. Check each one on its official page before adding it."
      />
      {suggestions.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the review list" /></Center>
      ) : suggestions.isError ? (
        <Problem
          error={suggestions.error} onRetry={() => void suggestions.refetch()}
          retrying={suggestions.isFetching}
        />
      ) : (
        <>
          <ErrorNotice error={change.error} />
          <Group mb="md" gap="sm" className="filters">
            <TextInput
              aria-label="Search a name" placeholder="Search" w={300} value={text}
              onChange={(event) => { setText(event.currentTarget.value); setPage(0) }}
            />
            <Select
              aria-label="Status" w={170} value={status} allowDeselect={false}
              onChange={(value) => { setStatus(value as Suggestion['status']); setPage(0) }}
              data={[
                { value: 'pending', label: `Waiting (${having('pending').length})` },
                { value: 'rejected', label: `Rejected (${having('rejected').length})` },
                { value: 'added', label: `Added (${having('added').length})` },
              ]}
            />
          </Group>
          <ListTable minWidth={760}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Name typed by the user</Table.Th><Table.Th>Step</Table.Th>
                  <Table.Th>Sent</Table.Th><Table.Th>Asked by</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((item) => (
                  <Table.Tr key={item.id}>
                    <Table.Td fw={600} style={{ overflowWrap: 'anywhere' }}>{item.name}</Table.Td>
                    <Table.Td data-label="Step">{stepNames[item.step_category]}</Table.Td>
                    <Table.Td data-label="Sent" style={{ whiteSpace: 'nowrap' }}>{dayText(item.sent_at)}</Table.Td>
                    <Table.Td data-label="Asked by">{count(item.users, 'user')}</Table.Td>
                    <Table.Td className="actions">
                      {item.status === 'added' ? (
                        <Text fz={14}>Added as <b>{item.product ?? 'a product'}</b></Text>
                      ) : (
                        <Group gap="xs" wrap="nowrap" justify="flex-end">
                          <Button
                            size="xs" component={Link} to={`/products/new?suggestion=${item.id}`}
                            aria-label={`Add ${item.name} to products`}
                          >
                            Add to products
                          </Button>
                          <Button
                            size="xs" variant="outline" disabled={change.isPending}
                            aria-label={`${item.status === 'pending' ? 'Reject' : 'Put back'} ${item.name}`}
                            onClick={() => decide(item, item.status === 'pending' ? 'rejected' : 'pending')}
                          >
                            {item.status === 'pending' ? 'Reject' : 'Put back'}
                          </Button>
                        </Group>
                      )}
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Pager page={shown} onPage={setPage} />
          <div style={{ marginTop: 16 }}>
            <Notice tone="info">
              “Add to products” opens a new product with the name already filled in. The suggestion is
              marked as added only when that product is saved. No medicines: the app recommends
              cosmetics only.
            </Notice>
          </div>
        </>
      )}
    </>
  )
}
