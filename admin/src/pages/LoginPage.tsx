import { Button, Center, Loader, Text, TextInput, Title } from '@mantine/core'
import { useQuery } from '@tanstack/react-query'
import { useEffect, useState, type FormEvent } from 'react'
import { Navigate, useLocation } from 'react-router'
import { ApiError, apiGet, ServerOfflineError } from '../api/client'
import type { EndReason } from '../auth/session'
import { useSession, useSessionState } from '../auth/useSession'
import { EntryCard } from '../components/EntryCard'
import { Notice } from '../components/Notice'
import { PasswordField } from '../components/PasswordField'
import { ErrorNotice } from '../components/Problem'
import { ServerOff } from '../components/ServerOff'
import { colors } from '../theme/theme'

const endMessages: Partial<Record<EndReason, string>> = {
  ended: 'Your session has ended. Please log in again.',
  account_disabled: 'This account is disabled. Ask a super admin.',
  role_not_allowed: 'This account cannot use the admin website.',
}

/** Design pages 1 to 3: login, login locked, server off. */
export function LoginPage() {
  const session = useSession()
  const state = useSessionState()
  const location = useLocation()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  // the server locks one email, so another one can still be typed
  const [lock, setLock] = useState<{ email: string; until: number } | null>(null)
  const [now, setNow] = useState(() => Date.now())
  // says that the server is off before anybody types a password
  const health = useQuery({ queryKey: ['health'], queryFn: () => apiGet('/health'), gcTime: 0 })

  useEffect(() => {
    if (!lock) return
    const timer = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(timer)
  }, [lock])

  if (state.status === 'signedIn') {
    const from = (location.state as { from?: string } | null)?.from
    return <Navigate to={from ?? '/'} replace />
  }
  if (health.isPending || state.status === 'loading') {
    return <EntryCard><Center><Loader aria-label="Checking the server" /></Center></EntryCard>
  }
  const offline = error instanceof ServerOfflineError || health.error instanceof ServerOfflineError
  if (offline) {
    const retry = async () => {
      await health.refetch()
      setError(null)
    }
    return (
      <EntryCard><ServerOff onRetry={() => void retry()} retrying={health.isFetching} /></EntryCard>
    )
  }

  const key = email.trim().toLowerCase()
  const secondsLeft = lock?.email === key ? Math.ceil((lock.until - now) / 1000) : 0
  const locked = secondsLeft > 0
  const minutes = Math.ceil(secondsLeft / 60)

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (busy || locked) return
    setBusy(true)
    setError(null)
    try {
      await session.login(email.trim(), password)
    } catch (problem) {
      setPassword('')
      if (problem instanceof ApiError && problem.code === 'login_locked') {
        const { retry_after } = problem.details as { retry_after: number }
        setNow(Date.now())
        setLock({ email: key, until: Date.now() + retry_after * 1000 })
      } else {
        setError(problem)
      }
    } finally {
      setBusy(false)
    }
  }

  const endMessage = state.status === 'signedOut' && state.reason && endMessages[state.reason]
  return (
    <EntryCard>
      <title>Log in · SkinCare Admin</title>
      <Title order={1} className="visually-hidden">Log in</Title>
      {locked ? (
        <Notice title="Too many wrong passwords">
          Try again in {minutes} {minutes === 1 ? 'minute' : 'minutes'}.
        </Notice>
      ) : error ? (
        <ErrorNotice error={error} />
      ) : health.error ? (
        <ErrorNotice error={health.error} />
      ) : (
        endMessage && <Notice title={endMessage} />
      )}
      <form onSubmit={(event) => void submit(event)}>
        <TextInput
          label="Email" type="email" autoComplete="username" required withAsterisk={false} mb="md"
          value={email} onChange={(event) => setEmail(event.currentTarget.value)}
        />
        <PasswordField
          label="Password" autoComplete="current-password" mb="lg"
          value={password} onChange={(event) => setPassword(event.currentTarget.value)}
        />
        <Button type="submit" fullWidth loading={busy} disabled={locked}>Log in</Button>
      </form>
      <Text fz={13} c={colors.muted} mt="md">
        Forgot your password? Ask a super admin to set a new one.
      </Text>
    </EntryCard>
  )
}
