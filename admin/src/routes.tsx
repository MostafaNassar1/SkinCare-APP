import type { RouteObject } from 'react-router'
import { RequireAdmin } from './auth/RequireAdmin'
import { Shell } from './components/Shell'
import { AdminsPage } from './pages/AdminsPage'
import { AuditPage } from './pages/AuditPage'
import { ChoosePasswordPage } from './pages/ChoosePasswordPage'
import { LoginPage } from './pages/LoginPage'
import { NotFoundPage } from './pages/NotFoundPage'
import { StartPage } from './pages/StartPage'
import { SuperAdminOnly } from './pages/SuperAdminOnly'

export const routes: RouteObject[] = [
  { path: '/login', element: <LoginPage /> },
  {
    path: '/choose-password',
    element: <RequireAdmin allowTemporaryPassword><ChoosePasswordPage /></RequireAdmin>,
  },
  {
    element: <RequireAdmin><Shell /></RequireAdmin>,
    children: [
      { path: '/', element: <StartPage /> },
      { path: '/admins', element: <SuperAdminOnly><AdminsPage /></SuperAdminOnly> },
      { path: '/audit-log', element: <SuperAdminOnly><AuditPage /></SuperAdminOnly> },
    ],
  },
  { path: '*', element: <NotFoundPage /> },
]
