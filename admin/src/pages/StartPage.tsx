import { Paper, Text } from '@mantine/core'
import { roleNames } from '../api/types'
import { useAdmin } from '../auth/useSession'
import { PageHead } from '../components/PageHead'

/** Temporary: the dashboard (design page 4) takes this place in Step 8. */
export function StartPage() {
  const admin = useAdmin()
  return (
    <>
      <PageHead title={`Hello, ${admin.full_name}`} subtitle={`You are logged in as ${roleNames[admin.role].toLowerCase()}.`} />
      <Paper withBorder p="lg" radius="lg">
        <Text>
          {admin.role === 'super_admin'
            ? 'Choose a page in the menu. More pages are added step by step.'
            : 'Your pages (ingredients, products, rules...) will appear in the menu as they are built.'}
        </Text>
      </Paper>
    </>
  )
}
