import { Center, Loader } from '@mantine/core'
import { useState, type ReactNode } from 'react'
import { Navigate, useLocation } from 'react-router'
import { EntryCard } from '../components/EntryCard'
import { ServerOff } from '../components/ServerOff'
import { useSession, useSessionState } from './useSession'

/**
 * Lets only logged-in admins through. This is for comfort: the real protection is the server, which
 * checks every request.
 */
export function RequireAdmin({
  children, allowTemporaryPassword = false,
}: { children: ReactNode; allowTemporaryPassword?: boolean }) {
  const session = useSession()
  const state = useSessionState()
  const location = useLocation()
  const [retrying, setRetrying] = useState(false)

  if (state.status === 'offline' || retrying) {
    const retry = () => {
      setRetrying(true)
      void session.start().finally(() => setRetrying(false))
    }
    return <EntryCard><ServerOff onRetry={retry} retrying={retrying} /></EntryCard>
  }
  if (state.status === 'loading') {
    return <Center mih="100vh"><Loader aria-label="Opening your session" /></Center>
  }
  if (state.status === 'signedOut') {
    // after "Log out" the next person starts at the start page, not where the last one was
    const from = state.reason === 'logged_out' ? undefined : location.pathname + location.search
    return <Navigate to="/login" replace state={{ from }} />
  }
  if (state.admin.must_change_password && !allowTemporaryPassword) {
    return <Navigate to="/choose-password" replace />
  }
  return children
}
