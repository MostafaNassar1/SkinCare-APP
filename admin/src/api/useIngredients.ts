import { useQuery } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { Ingredient } from './types'

export function useIngredients() {
  const session = useSession()
  return useQuery({
    queryKey: ['ingredients'],
    queryFn: () => session.request<Ingredient[]>('GET', '/admin/ingredients'),
  })
}
