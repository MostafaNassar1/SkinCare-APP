import { MantineProvider, type CSSVariablesResolver } from '@mantine/core'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { useEffect, useState, type ReactNode } from 'react'
import { Session } from './auth/session'
import { SessionContext } from './auth/useSession'
import { colors, theme } from './theme/theme'

// Mantine writes field errors in red; here red is for safety only, so they are amber
const variables: CSSVariablesResolver = () => ({
  variables: {},
  // Mantine's own grey for help texts and placeholders is too pale to read (3.3:1)
  light: {
    '--mantine-color-error': colors.warn,
    '--mantine-color-dimmed': colors.muted,
    '--mantine-color-placeholder': colors.muted,
  },
  dark: {},
})

export function Providers({ children }: { children: ReactNode }) {
  // no automatic retries: the page says at once that the server is off, and the user decides
  const [client] = useState(
    () => new QueryClient({ defaultOptions: { queries: { retry: false, networkMode: 'always' } } }),
  )
  const [session] = useState(() => new Session())

  useEffect(() => {
    void session.start()
    // the next person who logs in on this tab never sees the previous one's data
    return session.subscribe(() => {
      if (session.getState().status !== 'signedOut') return
      // all but the login page's own question, "is the server on?", which may be on its way
      client.removeQueries({ predicate: (query) => query.queryKey[0] !== 'health' })
    })
  }, [session, client])

  return (
    <QueryClientProvider client={client}>
      <SessionContext value={session}>
        <MantineProvider
          theme={theme} forceColorScheme="light" cssVariablesResolver={variables}
          env={import.meta.env.MODE === 'test' ? 'test' : 'default'} // tests: no animations
        >
          {children}
        </MantineProvider>
      </SessionContext>
    </QueryClientProvider>
  )
}
