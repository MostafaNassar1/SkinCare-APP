import { Button, Group, Stack, Text, Title, UnstyledButton } from '@mantine/core'
import { useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { ApiError } from '../api/client'
import { newPasswordProblem, PASSWORD_MIN_LENGTH } from '../auth/passwordRules'
import { useAdmin, useSession } from '../auth/useSession'
import { EntryCard } from '../components/EntryCard'
import { PasswordField } from '../components/PasswordField'
import { ErrorNotice } from '../components/Problem'
import { colors } from '../theme/theme'

/** After a login with a temporary password (nothing else opens), or by choice from the menu. */
export function ChoosePasswordPage() {
  const admin = useAdmin()
  const session = useSession()
  const [forced] = useState(admin.must_change_password)
  const [current, setCurrent] = useState('')
  const [next, setNext] = useState('')
  const [repeat, setRepeat] = useState('')
  const [checked, setChecked] = useState(false)
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState(false)
  const [error, setError] = useState<unknown>(null)

  const wrongCurrent = error instanceof ApiError && error.code === 'reauthentication_failed'
  const nextProblem =
    newPasswordProblem(next) ?? (next === current ? 'Choose a different password' : null)
  const repeatProblem = repeat === next ? null : 'The two passwords are not the same'

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    setChecked(true)
    if (busy || nextProblem || repeatProblem) return
    setBusy(true)
    setError(null)
    try {
      await session.changePassword(current, next)
      setDone(true)
    } catch (problem) {
      setError(problem)
    } finally {
      setBusy(false)
    }
  }

  if (done) {
    return (
      <EntryCard>
        <Stack gap="md" role="status">
          <Title order={1} fz={24}>Your password is changed</Title>
          <Text>Only you know it now. Your other sessions were ended.</Text>
          <Button component={Link} to="/">Continue</Button>
        </Stack>
      </EntryCard>
    )
  }
  return (
    <EntryCard>
      <title>Choose your password · SkinCare Admin</title>
      <Title order={1} fz={24} mb="xs">{forced ? 'Choose your password' : 'Change your password'}</Title>
      {forced && (
        <Text c={colors.muted} mb="md">
          A super admin gave you a temporary password. Choose your own, so that only you know it.
        </Text>
      )}
      {!wrongCurrent && <ErrorNotice error={error} />}
      <form onSubmit={(event) => void submit(event)}>
        <Stack gap="md">
          <PasswordField
            label={forced ? 'Temporary password' : 'Current password'}
            autoComplete="current-password"
            value={current} onChange={(event) => setCurrent(event.currentTarget.value)}
            error={wrongCurrent && 'This is not the current password'}
          />
          <PasswordField
            label="New password" description={`At least ${PASSWORD_MIN_LENGTH} characters`}
            autoComplete="new-password"
            value={next} onChange={(event) => setNext(event.currentTarget.value)}
            error={checked && nextProblem}
          />
          <PasswordField
            label="New password again" autoComplete="new-password"
            value={repeat} onChange={(event) => setRepeat(event.currentTarget.value)}
            error={checked && repeatProblem}
          />
          <Button type="submit" loading={busy}>Save password</Button>
          <Group justify="center">
            {forced ? (
              <UnstyledButton className="link" onClick={() => session.logout()}>Log out</UnstyledButton>
            ) : (
              <UnstyledButton className="link" component={Link} to="/">Cancel</UnstyledButton>
            )}
          </Group>
        </Stack>
      </form>
    </EntryCard>
  )
}
