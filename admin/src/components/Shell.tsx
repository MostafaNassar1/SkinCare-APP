import { AppShell, Burger, Group, NavLink, Text, UnstyledButton } from '@mantine/core'
import { useDisclosure } from '@mantine/hooks'
import { Link, Outlet, useLocation } from 'react-router'
import { roleNames } from '../api/types'
import { useSuggestions } from '../api/useProducts'
import { useAdmin, useSession } from '../auth/useSession'
import { colors } from '../theme/theme'
import { Logo } from './Logo'

// A page enters this list in the step that builds it. The server checks the role on every request:
// hiding a link only keeps the menu honest.
const groups = [
  { title: null, superAdmin: false, pages: [{ path: '/', name: 'Start' }] },
  {
    title: 'Content', superAdmin: false,
    pages: [
      { path: '/ingredients', name: 'Ingredients' },
      { path: '/conflicts', name: 'Conflicts' },
      { path: '/products', name: 'Products' },
      { path: '/review-list', name: 'Review list' },
      { path: '/rules', name: 'Rules' },
      { path: '/weather-tips', name: 'Weather tips' },
      { path: '/badges', name: 'Badges' },
    ],
  },
  { title: 'People', superAdmin: false, pages: [{ path: '/users', name: 'Users' }] },
  {
    title: 'Super admin only', superAdmin: true,
    pages: [
      { path: '/admins', name: 'Admin accounts' },
      { path: '/audit-log', name: 'Audit log' },
    ],
  },
]

export function Shell() {
  const admin = useAdmin()
  const session = useSession()
  const { pathname } = useLocation()
  const [open, { toggle, close }] = useDisclosure()
  // only a hint: while it cannot be read, the menu simply has no number
  const waiting = useSuggestions().data?.filter((item) => item.status === 'pending').length ?? 0
  const isOpen = (path: string) => pathname === path || (path !== '/' && pathname.startsWith(`${path}/`))

  return (
    <AppShell
      header={{ height: { base: 56, sm: 0 } }}
      navbar={{ width: 224, breakpoint: 'sm', collapsed: { mobile: !open } }}
      padding={{ base: 'md', sm: 'xl' }}
    >
      <AppShell.Header hiddenFrom="sm">
        <Group h="100%" px="md">
          <Burger opened={open} onClick={toggle} size="sm" aria-label="Menu" />
          <Text ff="heading" fz={20}>SkinCare Admin</Text>
        </Group>
      </AppShell.Header>
      <AppShell.Navbar p="sm" className={open ? undefined : 'closed-menu'}>
        <Group gap="sm" px={8} pt={8} mb="md" wrap="nowrap" visibleFrom="sm">
          <Logo />
          <div>
            <Text ff="heading" fz={20} lh={1.2}>SkinCare</Text>
            <Text fz={12} fw={500} c={colors.muted}>Admin</Text>
          </div>
        </Group>
        {/* the menu scrolls on a low screen; without this its last pages cannot be reached */}
        <AppShell.Section
          grow component="nav" aria-label="Pages" mih={0} style={{ overflowY: 'auto' }}
        >
          {groups
            .filter((group) => !group.superAdmin || admin.role === 'super_admin')
            .map((group) => (
              <div key={group.title}>
                {group.title && (
                  <Text fz={12} fw={600} c={colors.muted} px={10} mt="md" mb={4}>{group.title}</Text>
                )}
                {group.pages.map((page) => (
                  <NavLink
                    key={page.path} component={Link} to={page.path} label={page.name}
                    active={isOpen(page.path)} className="nav" onClick={close}
                    aria-current={isOpen(page.path) ? 'page' : undefined}
                    rightSection={page.path === '/review-list' && waiting > 0 && (
                      <>
                        <span className="count" aria-hidden="true">{waiting}</span>
                        <span className="visually-hidden">{`${waiting} waiting`}</span>
                      </>
                    )}
                  />
                ))}
              </div>
            ))}
        </AppShell.Section>
        <AppShell.Section px={8} pb={4} pt={8} style={{ borderTop: '1px solid #dde5e3' }}>
          <Text fz={14} fw={600} style={{ overflowWrap: 'anywhere' }}>{admin.full_name}</Text>
          <Text fz={13} c={colors.muted} mb={6}>{roleNames[admin.role]}</Text>
          <Group gap="md">
            <UnstyledButton className="link" component={Link} to="/choose-password">
              Change password
            </UnstyledButton>
            <UnstyledButton className="link" onClick={() => session.logout()}>Log out</UnstyledButton>
          </Group>
        </AppShell.Section>
      </AppShell.Navbar>
      <AppShell.Main><Outlet /></AppShell.Main>
    </AppShell>
  )
}
