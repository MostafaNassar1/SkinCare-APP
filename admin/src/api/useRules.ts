import { useQuery } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { Rule, SkinConcern } from './types'

export function useRules() {
  const session = useSession()
  return useQuery({
    queryKey: ['rules'], queryFn: () => session.request<Rule[]>('GET', '/admin/rules'),
  })
}

export function useConcerns() {
  const session = useSession()
  return useQuery({
    queryKey: ['concerns'], queryFn: () => session.request<SkinConcern[]>('GET', '/skin-concerns'),
  })
}
