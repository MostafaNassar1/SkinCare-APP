import {
  Button, Center, Group, Loader, Modal, Paper, Select, Stack, Table, Text, TextInput,
  UnstyledButton,
} from '@mantine/core'
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { useState, type FormEvent } from 'react'
import { roleNames, type Admin, type Role } from '../api/types'
import { newPasswordProblem, PASSWORD_MIN_LENGTH } from '../auth/passwordRules'
import { useAdmin, useSession } from '../auth/useSession'
import { PageHead } from '../components/PageHead'
import { PasswordField } from '../components/PasswordField'
import { ErrorNotice, Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { colors } from '../theme/theme'

const roles = Object.entries(roleNames).map(([value, label]) => ({ value, label }))

const abilities: [string, boolean, boolean][] = [
  ['Ingredients, products, rules, tips, badges', true, true],
  ['Dashboard and reports', true, true],
  ['Look up a user account', true, true],
  ['Disable a user account', true, false],
  ['Admin accounts and audit log', true, false],
]

/** Design page 18. */
export function AdminsPage() {
  const session = useSession()
  const me = useAdmin()
  const [open, setOpen] = useState<'add' | Admin | null>(null)
  const admins = useQuery({
    queryKey: ['admins'], queryFn: () => session.request<Admin[]>('GET', '/admin/admins'),
  })

  return (
    <>
      <PageHead
        title="Admin accounts" subtitle="Who can use this website"
        action={<Button onClick={() => setOpen('add')}>Add admin</Button>}
      />
      {admins.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the admins" /></Center>
      ) : admins.isError ? (
        <Problem
          error={admins.error} onRetry={() => void admins.refetch()} retrying={admins.isFetching}
        />
      ) : (
        <Table.ScrollContainer type="native" minWidth={640} className="table">
          <Table verticalSpacing="sm" horizontalSpacing="md">
            <Table.Thead>
              <Table.Tr>
                <Table.Th>Name</Table.Th><Table.Th>Email</Table.Th><Table.Th>Role</Table.Th>
                <Table.Th>Status</Table.Th><Table.Th aria-label="Actions" />
              </Table.Tr>
            </Table.Thead>
            <Table.Tbody>
              {admins.data.map((admin) => (
                <Table.Tr key={admin.id}>
                  <Table.Td>{admin.full_name}{admin.id === me.id && ' (you)'}</Table.Td>
                  <Table.Td>{admin.email}</Table.Td>
                  <Table.Td>{roleNames[admin.role] ?? admin.role}</Table.Td>
                  <Table.Td>
                    <Group gap={6}>
                      {admin.is_active ? <Tag tone="good">Active</Tag> : <Tag tone="warn">Disabled</Tag>}
                      {admin.is_active && admin.must_change_password && (
                        <Tag tone="warn">Temporary password</Tag>
                      )}
                    </Group>
                  </Table.Td>
                  <Table.Td ta="right">
                    {admin.id !== me.id && (
                      <UnstyledButton
                        className="link" aria-label={`Edit ${admin.full_name}`}
                        onClick={() => setOpen(admin)}
                      >
                        Edit
                      </UnstyledButton>
                    )}
                  </Table.Td>
                </Table.Tr>
              ))}
            </Table.Tbody>
          </Table>
        </Table.ScrollContainer>
      )}
      <Paper withBorder p="lg" radius="lg" mt="lg">
        <Text fw={700} mb="sm">What each role can do</Text>
        <Table.ScrollContainer type="native" minWidth={480}>
          <Table>
            <Table.Thead>
              <Table.Tr>
                <Table.Th aria-label="What" /><Table.Th>Super admin</Table.Th>
                <Table.Th>Moderator</Table.Th>
              </Table.Tr>
            </Table.Thead>
            <Table.Tbody>
              {abilities.map(([what, superAdmin, moderator]) => (
                <Table.Tr key={what}>
                  <Table.Td>{what}</Table.Td>
                  <Table.Td>{superAdmin ? 'Yes' : 'No'}</Table.Td>
                  <Table.Td>{moderator ? 'Yes' : 'No'}</Table.Td>
                </Table.Tr>
              ))}
            </Table.Tbody>
          </Table>
        </Table.ScrollContainer>
      </Paper>
      <Modal
        opened={open === 'add'} onClose={() => setOpen(null)} title="Add an admin" centered
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        <AddAdmin onDone={() => setOpen(null)} />
      </Modal>
      <Modal
        opened={open !== null && open !== 'add'} onClose={() => setOpen(null)} centered
        title={open && open !== 'add' ? `Edit ${open.full_name}` : ''}
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        {open && open !== 'add' && (
          <EditAdmin key={open.id} admin={open} onDone={() => setOpen(null)} />
        )}
      </Modal>
    </>
  )
}

/** Sends a change, then reads the lists again. */
function useAdminChange(onDone: () => void) {
  const session = useSession()
  const client = useQueryClient()
  return useMutation({
    networkMode: 'always',
    mutationFn: ({ method, path, body }: {
      method: 'POST' | 'PATCH' | 'PUT'; path: string; body: unknown
    }) => session.request(method, path, body),
    onSuccess: onDone,
    onSettled: () => Promise.all([
      client.invalidateQueries({ queryKey: ['admins'] }),
      client.invalidateQueries({ queryKey: ['audit'] }),
    ]),
  })
}

const temporaryHelp =
  `At least ${PASSWORD_MIN_LENGTH} characters. Give it to them in person or by phone. They choose their own at the first login.`

function AddAdmin({ onDone }: { onDone: () => void }) {
  const change = useAdminChange(onDone)
  const [name, setName] = useState('')
  const [email, setEmail] = useState('')
  const [role, setRole] = useState<Role>('moderator')
  const [password, setPassword] = useState('')
  const [checked, setChecked] = useState(false)
  const passwordProblem = newPasswordProblem(password)

  const submit = (event: FormEvent) => {
    event.preventDefault()
    setChecked(true)
    if (change.isPending || !name.trim() || passwordProblem) return
    const body = { full_name: name.trim(), email: email.trim(), role, password }
    change.mutate({ method: 'POST', path: '/admin/admins', body })
  }
  return (
    <form onSubmit={submit}>
      <Stack>
        <ErrorNotice error={change.error} />
        <TextInput
          label="Name" required withAsterisk={false} maxLength={150} data-autofocus autoComplete="off"
          value={name} onChange={(event) => setName(event.currentTarget.value)}
          error={checked && !name.trim() && 'Write a name'}
        />
        <TextInput
          label="Email" type="email" required withAsterisk={false} maxLength={255} autoComplete="off"
          description="It cannot be changed later." value={email}
          onChange={(event) => setEmail(event.currentTarget.value)}
        />
        <Select
          label="Role" data={roles} value={role} allowDeselect={false}
          onChange={(value) => setRole(value as Role)}
        />
        <PasswordField
          label="Temporary password" description={temporaryHelp}
          autoComplete="new-password" value={password}
          onChange={(event) => setPassword(event.currentTarget.value)}
          error={checked && passwordProblem}
        />
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>Add admin</Button>
        </Group>
      </Stack>
    </form>
  )
}

function EditAdmin({ admin, onDone }: { admin: Admin; onDone: () => void }) {
  const change = useAdminChange(onDone)
  const path = `/admin/admins/${admin.id}`
  const [view, setView] = useState<'details' | 'password' | 'disable'>('details')
  const [name, setName] = useState(admin.full_name)
  const [role, setRole] = useState<Role>(admin.role)
  const [password, setPassword] = useState('')
  const [checked, setChecked] = useState(false)
  const passwordProblem = newPasswordProblem(password)

  const show = (next: typeof view) => {
    change.reset()
    setView(next)
  }
  const back = <Button variant="default" onClick={() => show('details')}>Back</Button>

  if (view === 'disable') {
    return (
      <Stack>
        <ErrorNotice error={change.error} />
        <Text>
          Disable <b>{admin.full_name}</b>? They are logged out at once and cannot log in again
          until you enable the account. What they did stays in the audit log.
        </Text>
        <Group justify="flex-end">
          {back}
          <Button
            loading={change.isPending}
            onClick={() => change.mutate({ method: 'PATCH', path, body: { is_active: false } })}
          >
            Disable account
          </Button>
        </Group>
      </Stack>
    )
  }

  if (view === 'password') {
    const submit = (event: FormEvent) => {
      event.preventDefault()
      setChecked(true)
      if (change.isPending || passwordProblem) return
      change.mutate({ method: 'PUT', path: `${path}/password`, body: { password } })
    }
    return (
      <form onSubmit={submit}>
        <Stack>
          <ErrorNotice error={change.error} />
          <PasswordField
            label="Temporary password" description={temporaryHelp}
            autoComplete="new-password" value={password} data-autofocus
            onChange={(event) => setPassword(event.currentTarget.value)}
            error={checked && passwordProblem}
          />
          <Text fz={14} c={colors.muted}>
            Their sessions end, and a login lock is lifted.
          </Text>
          <Group justify="flex-end">
            {back}<Button type="submit" loading={change.isPending}>Set password</Button>
          </Group>
        </Stack>
      </form>
    )
  }

  const changes = {
    ...(name.trim() !== admin.full_name && { full_name: name.trim() }),
    ...(role !== admin.role && { role }),
  }
  const submit = (event: FormEvent) => {
    event.preventDefault()
    if (change.isPending || !name.trim()) return
    if (Object.keys(changes).length === 0) onDone()
    else change.mutate({ method: 'PATCH', path, body: changes })
  }
  return (
    <form onSubmit={submit}>
      <Stack>
        <ErrorNotice error={change.error} />
        <TextInput
          label="Name" required withAsterisk={false} maxLength={150} value={name}
          onChange={(event) => setName(event.currentTarget.value)}
          error={!name.trim() && 'Write a name'}
        />
        <TextInput
          label="Email" description="It identifies the account, so it cannot be changed."
          value={admin.email} readOnly variant="filled"
        />
        <Select
          label="Role" data={roles} value={role} allowDeselect={false}
          onChange={(value) => setRole(value as Role)}
        />
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>Save</Button>
        </Group>
        <Group pt="sm" style={{ borderTop: `1px solid ${colors.line}` }}>
          <UnstyledButton className="link" onClick={() => show('password')}>
            Set a temporary password
          </UnstyledButton>
          {admin.is_active ? (
            <UnstyledButton className="link" onClick={() => show('disable')}>
              Disable account
            </UnstyledButton>
          ) : (
            <UnstyledButton
              className="link" disabled={change.isPending}
              onClick={() => change.mutate({ method: 'PATCH', path, body: { is_active: true } })}
            >
              Enable account
            </UnstyledButton>
          )}
        </Group>
      </Stack>
    </form>
  )
}
