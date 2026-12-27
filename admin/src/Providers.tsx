import { MantineProvider } from '@mantine/core'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { useState, type ReactNode } from 'react'
import { theme } from './theme/theme'

export function Providers({ children }: { children: ReactNode }) {
  // no automatic retries: the page says at once that the server is off, and the user decides
  const [client] = useState(
    () => new QueryClient({ defaultOptions: { queries: { retry: false, networkMode: 'always' } } }),
  )
  return (
    <QueryClientProvider client={client}>
      <MantineProvider theme={theme} forceColorScheme="light">{children}</MantineProvider>
    </QueryClientProvider>
  )
}
