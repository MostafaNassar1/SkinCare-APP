import { useQuery } from '@tanstack/react-query'
import { useSession } from '../auth/useSession'
import type { Badge, WeatherTip } from './types'

export function useTips() {
  const session = useSession()
  return useQuery({
    queryKey: ['tips'], queryFn: () => session.request<WeatherTip[]>('GET', '/admin/weather-tips'),
  })
}

export function useBadges() {
  const session = useSession()
  return useQuery({
    queryKey: ['badges'], queryFn: () => session.request<Badge[]>('GET', '/admin/badges'),
  })
}
