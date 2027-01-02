import {
  Button, Center, Group, Loader, Modal, Select, Stack, Table, Text, Textarea, TextInput,
  UnstyledButton,
} from '@mantine/core'
import { useQuery } from '@tanstack/react-query'
import { useState, type FormEvent } from 'react'
import type { Conflict } from '../api/types'
import { useChange } from '../api/useChange'
import { useIngredients } from '../api/useIngredients'
import { useSession } from '../auth/useSession'
import { Notice } from '../components/Notice'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { ErrorNotice, Problem } from '../components/Problem'

const pairName = (conflict: Conflict) => `${conflict.first.name} + ${conflict.second.name}`
type Open = { view: 'add' } | { view: 'edit' | 'remove'; conflict: Conflict }

/** Design page 7. */
export function ConflictsPage() {
  const session = useSession()
  const conflicts = useQuery({
    queryKey: ['conflicts'],
    queryFn: () => session.request<Conflict[]>('GET', '/admin/conflicts'),
  })
  const [open, setOpen] = useState<Open | null>(null)
  const [text, setText] = useState('')
  const [page, setPage] = useState(0)

  const all = conflicts.data ?? []
  const search = text.trim().toLowerCase()
  const shown = pageOf(all.filter((c) =>
    [c.first, c.second].some((side) => side.name.toLowerCase().includes(search))), page)
  const close = () => setOpen(null)
  const titles = { add: 'Add a conflict', edit: 'Edit the reason', remove: 'Remove a conflict' }

  return (
    <>
      <PageHead
        title="Conflicts"
        subtitle={`${conflicts.data ? all.length : 'The'} pairs the app never puts at the same time of the same day. Users read the reason.`}
        action={<Button onClick={() => setOpen({ view: 'add' })}>Add conflict</Button>}
      />
      {conflicts.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the conflicts" /></Center>
      ) : conflicts.isError ? (
        <Problem
          error={conflicts.error} onRetry={() => void conflicts.refetch()}
          retrying={conflicts.isFetching}
        />
      ) : (
        <>
          <Group mb="md" className="filters">
            <TextInput
              aria-label="Search an ingredient" placeholder="Search an ingredient" w={300}
              value={text}
              onChange={(event) => { setText(event.currentTarget.value); setPage(0) }}
            />
          </Group>
          <ListTable minWidth={720}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th w="20%">Ingredient</Table.Th><Table.Th w="20%">Never with</Table.Th>
                  <Table.Th>Reason shown to users</Table.Th><Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((conflict) => (
                  <Table.Tr key={conflict.id}>
                    <Table.Td>{conflict.first.name}</Table.Td>
                    <Table.Td data-label="Never with" className="long">{conflict.second.name}</Table.Td>
                    <Table.Td data-label="Reason" className="long">{conflict.reason}</Table.Td>
                    <Table.Td className="actions">
                      <Group gap="md" justify="flex-end" wrap="nowrap">
                        <UnstyledButton
                          className="link" aria-label={`Edit ${pairName(conflict)}`}
                          onClick={() => setOpen({ view: 'edit', conflict })}
                        >
                          Edit
                        </UnstyledButton>
                        <UnstyledButton
                          className="link" aria-label={`Remove ${pairName(conflict)}`}
                          onClick={() => setOpen({ view: 'remove', conflict })}
                        >
                          Remove
                        </UnstyledButton>
                      </Group>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Pager page={shown} onPage={setPage} />
        </>
      )}
      <Modal
        opened={open !== null} onClose={close} centered title={open ? titles[open.view] : ''}
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        {open?.view === 'add' && <AddConflict onDone={close} />}
        {open?.view === 'edit' && <EditReason conflict={open.conflict} onDone={close} />}
        {open?.view === 'remove' && <RemoveConflict conflict={open.conflict} onDone={close} />}
      </Modal>
    </>
  )
}

const nextSave = 'It applies the next time a user saves a routine. Saved routines stay as they are.'

function ReasonField({ value, onChange, error }: {
  value: string; onChange: (value: string) => void; error: string | false
}) {
  return (
    <Textarea
      label="Reason shown to users" description="One sentence in plain words." autosize minRows={2}
      maxLength={300} required withAsterisk={false} value={value} error={error}
      onChange={(event) => onChange(event.currentTarget.value)}
    />
  )
}

function AddConflict({ onDone }: { onDone: () => void }) {
  const ingredients = useIngredients()
  const change = useChange(['conflicts'], onDone)
  const [first, setFirst] = useState<string | null>(null)
  const [second, setSecond] = useState<string | null>(null)
  const [reason, setReason] = useState('')
  const [checked, setChecked] = useState(false)
  const choices = (other: string | null) => (ingredients.data ?? [])
    .map((item) => ({ value: String(item.id), label: item.name }))
    .filter((item) => item.value !== other)

  const submit = (event: FormEvent) => {
    event.preventDefault()
    setChecked(true)
    if (change.isPending || !first || !second || !reason.trim()) return
    const body = { ingredient_ids: [Number(first), Number(second)], reason: reason.trim() }
    change.mutate({ method: 'POST', path: '/admin/conflicts', body })
  }
  return (
    <form onSubmit={submit} noValidate>
      <Stack>
        <ErrorNotice error={change.error ?? ingredients.error} />
        <Select
          label="Ingredient" placeholder="Choose" searchable data={choices(second)} value={first}
          onChange={setFirst} error={checked && !first && 'Choose an ingredient'}
          nothingFoundMessage="Nothing found"
        />
        <Select
          label="Never with" placeholder="Choose" searchable data={choices(first)} value={second}
          onChange={setSecond} error={checked && !second && 'Choose an ingredient'}
          nothingFoundMessage="Nothing found"
        />
        <ReasonField
          value={reason} onChange={setReason} error={checked && !reason.trim() && 'Write the reason'}
        />
        <Notice tone="info">{nextSave}</Notice>
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>Add conflict</Button>
        </Group>
      </Stack>
    </form>
  )
}

function EditReason({ conflict, onDone }: { conflict: Conflict; onDone: () => void }) {
  const change = useChange(['conflicts'], onDone)
  const [reason, setReason] = useState(conflict.reason)

  const submit = (event: FormEvent) => {
    event.preventDefault()
    if (change.isPending || !reason.trim()) return
    if (reason.trim() === conflict.reason) onDone()
    else change.mutate({
      method: 'PATCH', path: `/admin/conflicts/${conflict.id}`, body: { reason: reason.trim() },
    })
  }
  return (
    <form onSubmit={submit} noValidate>
      <Stack>
        <ErrorNotice error={change.error} />
        <Text fw={600}>{pairName(conflict)}</Text>
        <ReasonField
          value={reason} onChange={setReason} error={!reason.trim() && 'Write the reason'}
        />
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>Save</Button>
        </Group>
      </Stack>
    </form>
  )
}

function RemoveConflict({ conflict, onDone }: { conflict: Conflict; onDone: () => void }) {
  const change = useChange(['conflicts'], onDone)
  return (
    <Stack>
      <ErrorNotice error={change.error} />
      <Text>
        Remove <b>{pairName(conflict)}</b>? The app may then put both at the same time of the same
        day. {nextSave}
      </Text>
      <Group justify="flex-end">
        <Button variant="default" onClick={onDone}>Cancel</Button>
        <Button
          loading={change.isPending}
          onClick={() => change.mutate({ method: 'DELETE', path: `/admin/conflicts/${conflict.id}` })}
        >
          Remove conflict
        </Button>
      </Group>
    </Stack>
  )
}
