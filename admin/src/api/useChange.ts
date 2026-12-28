import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { Method } from './client'

export interface ChangeRequest { method: Method; path: string; body?: unknown }

/** Sends one change, then reads `lists` (query names) and the audit log again, also after a refusal:
 * the list may be older than what the server just said. */
export function useChange(lists: string[], onDone?: () => void) {
  const session = useSession()
  const client = useQueryClient()
  return useMutation({
    networkMode: 'always',
    mutationFn: ({ method, path, body }: ChangeRequest) => session.request<unknown>(method, path, body),
    onSuccess: () => onDone?.(),
    onSettled: () => Promise.all(
      [...lists, 'audit'].map((name) => client.invalidateQueries({ queryKey: [name] })),
    ),
  })
}
