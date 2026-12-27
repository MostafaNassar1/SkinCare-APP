import { Paper, Text } from '@mantine/core'
import type { ReactNode } from 'react'
import { useAdmin } from '../auth/useSession'
import { PageHead } from '../components/PageHead'

export function SuperAdminOnly({ children }: { children: ReactNode }) {
  if (useAdmin().role === 'super_admin') return children
  return (
    <>
      <PageHead title="For super admins only" subtitle="Your role cannot open this page." />
      <Paper withBorder p="lg" radius="lg">
        <Text>If you need something changed here, ask a super admin.</Text>
      </Paper>
    </>
  )
}
