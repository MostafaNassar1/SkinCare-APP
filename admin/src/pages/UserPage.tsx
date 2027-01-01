import { Button, Center, Group, Loader, Modal, Paper, SimpleGrid, Stack, Text } from '@mantine/core'
import { useState, type ReactNode } from 'react'
import { Link, useParams } from 'react-router'
import { ApiError } from '../api/client'
import { signUpNames, type UserAccount } from '../api/types'
import { useChange } from '../api/useChange'
import { useUser } from '../api/useUsers'
import { useAdmin } from '../auth/useSession'
import { Notice } from '../components/Notice'
import { PageHead } from '../components/PageHead'
import { ErrorNotice, Problem } from '../components/Problem'
import { UserStatus } from '../components/UserStatus'
import { dayText } from '../format'
import { colors } from '../theme/theme'

/** Design page 16: /users/41. */
export function UserPage() {
  const { id = '' } = useParams()
  const number = /^\d{1,9}$/.test(id) ? id : ''
  const admin = useAdmin()
  const user = useUser(number)
  if (!number || (user.error instanceof ApiError && user.error.status === 404)) {
    return (
      <>
        <PageHead title="User not found" subtitle="The link is wrong, or the account was deleted." />
        <BackLink />
      </>
    )
  }
  if (user.isError && !user.data) {
    return (
      <Problem error={user.error} onRetry={() => void user.refetch()} retrying={user.isFetching} />
    )
  }
  if (!user.data) return <Center p="xl"><Loader aria-label="Loading the user" /></Center>
  return (
    <>
      <PageHead title={user.data.full_name} subtitle={user.data.email} />
      <SimpleGrid cols={{ base: 1, md: 2 }} mb="lg" style={{ alignItems: 'start' }}>
        <AccountCard user={user.data} />
        {admin.role === 'super_admin' && <StatusCard user={user.data} />}
      </SimpleGrid>
      <BackLink />
    </>
  )
}

function BackLink() {
  return <Link className="link" to="/users">Back to the users</Link>
}

function AccountCard({ user }: { user: UserAccount }) {
  const status = <UserStatus user={user} />
  const rows: [string, ReactNode][] = [
    ['Signed up', `${dayText(user.created_at)}, with ${signUpNames[user.signed_up_with]}`],
    ['Email confirmed', user.email_verified ? 'Yes' : 'No'],
    ['Status', status],
    ['Number of scans', user.scans],
    ['Number in the audit log', `#${user.id}`],
  ]
  return (
    <Paper withBorder radius="lg" p="lg" component="section" aria-label="Account">
      <Text fw={600} mb="xs">Account</Text>
      <dl className="facts">
        {rows.map(([name, value]) => <div key={name}><dt>{name}</dt><dd>{value}</dd></div>)}
      </dl>
      <Notice tone="info">
        Photos, scan results, pregnancy, allergies and notes are private. Admins cannot open them.
      </Notice>
    </Paper>
  )
}

/** Super admins only; the server checks it again. */
function StatusCard({ user }: { user: UserAccount }) {
  const [asking, setAsking] = useState(false)
  const change = useChange(['user', 'users'], () => setAsking(false))
  const save = (is_active: boolean) => change.mutate({
    method: 'PATCH', path: `/admin/users/${user.id}`, body: { is_active },
  })
  if (user.is_active && !user.email_verified) {
    return (
      <Paper withBorder radius="lg" p="lg">
        <Text fw={600} mb="xs">This account cannot be used yet</Text>
        <Text fz={14}>
          Its email was never confirmed, so there is nothing to disable. It is deleted automatically
          24 hours after the sign-up.
        </Text>
      </Paper>
    )
  }
  return (
    <Paper withBorder radius="lg" p="lg">
      <Stack gap="xs" align="flex-start">
        <Text fw={600}>{user.is_active ? 'Disable this account' : 'This account is disabled'}</Text>
        <Text fz={14} c={colors.muted}>
          {user.is_active
            ? 'The user is logged out of every phone and gets no more reminders. Nothing is deleted, and you can enable the account again.'
            : 'The user cannot log in and gets no reminders. Nothing was deleted. When you enable it, the user gets a short email.'}
        </Text>
        {user.is_active ? (
          <Button onClick={() => { change.reset(); setAsking(true) }}>Disable account</Button>
        ) : (
          <Button loading={change.isPending} onClick={() => save(true)}>Enable account</Button>
        )}
        {!asking && <ErrorNotice error={change.error} />}
      </Stack>
      <Modal
        opened={asking} onClose={() => setAsking(false)} centered title="Disable this account?"
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        <Stack>
          <ErrorNotice error={change.error} />
          <Text style={{ overflowWrap: 'anywhere' }}>
            <b>{user.full_name}</b> ({user.email}) is logged out at once and gets a short email. Nothing
            is deleted.
          </Text>
          <Group justify="flex-end">
            <Button variant="default" onClick={() => setAsking(false)}>Cancel</Button>
            <Button loading={change.isPending} onClick={() => save(false)}>Disable it</Button>
          </Group>
        </Stack>
      </Modal>
    </Paper>
  )
}
