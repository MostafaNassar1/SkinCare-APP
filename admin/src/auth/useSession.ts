import { createContext, use, useSyncExternalStore } from 'react'
import type { Admin } from '../api/types'
import type { Session } from './session'

export const SessionContext = createContext<Session | null>(null)

export function useSession(): Session {
  const session = use(SessionContext)
  if (!session) throw new Error('SessionContext is missing')
  return session
}

export function useSessionState() {
  const session = useSession()
  return useSyncExternalStore(session.subscribe, session.getState)
}

/** The logged-in admin: only for pages inside the menu (RequireAdmin). */
export function useAdmin(): Admin {
  const state = useSessionState()
  if (state.status !== 'signedIn') throw new Error('Nobody is logged in')
  return state.admin
}
