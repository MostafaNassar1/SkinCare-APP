import { useQuery } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { UserAccount } from './types'

export const USERS_PER_PAGE = 10

/** The server searches and cuts the pages: this website never holds the whole list of people. */
export function useUsers({ text, status, page }: { text: string; status: string; page: number }) {
  const session = useSession()
  return useQuery({
    queryKey: ['users', text, status, page],
    queryFn: () => {
      const query = new URLSearchParams({
        limit: String(USERS_PER_PAGE), offset: String(page * USERS_PER_PAGE),
        ...(text && { q: text }), ...(status && { status }),
      })
      return session.request<{ users: UserAccount[]; total: number }>('GET', `/admin/users?${query}`)
    },
  })
}

export function useUser(id: string) {
  const session = useSession()
  return useQuery({
    queryKey: ['user', id], enabled: id !== '',
    queryFn: () => session.request<UserAccount>('GET', `/admin/users/${id}`),
  })
}
