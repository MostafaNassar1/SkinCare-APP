import { Loader, Stack, Text, Title } from '@mantine/core'
import { useQuery } from '@tanstack/react-query'
import { ApiError, apiGet } from '../api/client'
import { EntryCard } from '../components/EntryCard'
import { ServerOff } from '../components/ServerOff'

/** Temporary (Phase 7 Step 1): proves the browser reaches the backend. Step 2 puts the login here. */
export function ConnectionPage() {
  const health = useQuery({
    queryKey: ['health'],
    queryFn: () => apiGet<{ status: string; database: string }>('/health'),
  })

  return (
    <EntryCard>
      {health.isPending ? (
        <Stack align="center">
          <Loader aria-label="Checking the server" />
        </Stack>
      ) : health.isSuccess ? (
        <Stack gap="xs">
          <Title order={1} fz={24}>The server is on</Title>
          <Text>Database: {health.data.database}</Text>
        </Stack>
      ) : health.error instanceof ApiError ? (
        <Stack gap="xs" role="alert">
          <Title order={1} fz={24}>The server has a problem</Title>
          <Text>{health.error.message}</Text>
        </Stack>
      ) : (
        <ServerOff onRetry={() => void health.refetch()} retrying={health.isFetching} />
      )}
    </EntryCard>
  )
}
