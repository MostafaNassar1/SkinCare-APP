import { useQuery } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { Product, Suggestion } from './types'

export function useProducts() {
  const session = useSession()
  return useQuery({
    queryKey: ['products'], queryFn: () => session.request<Product[]>('GET', '/admin/products'),
  })
}

export function useSuggestions() {
  const session = useSession()
  return useQuery({
    queryKey: ['suggestions'],
    queryFn: () => session.request<Suggestion[]>('GET', '/admin/suggestions'),
  })
}
