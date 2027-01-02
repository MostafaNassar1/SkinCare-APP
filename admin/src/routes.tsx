import type { RouteObject } from 'react-router'
import { RequireAdmin } from './auth/RequireAdmin'
import { Shell } from './components/Shell'
import { AdminsPage } from './pages/AdminsPage'
import { AuditPage } from './pages/AuditPage'
import { BadgePage } from './pages/BadgePage'
import { BadgesPage } from './pages/BadgesPage'
import { ChoosePasswordPage } from './pages/ChoosePasswordPage'
import { ConflictsPage } from './pages/ConflictsPage'
import { IngredientsPage } from './pages/IngredientsPage'
import { LoginPage } from './pages/LoginPage'
import { NotFoundPage } from './pages/NotFoundPage'
import { ProductPage } from './pages/ProductPage'
import { ProductsPage } from './pages/ProductsPage'
import { ReviewListPage } from './pages/ReviewListPage'
import { RulePage } from './pages/RulePage'
import { RulesPage } from './pages/RulesPage'
import { StartPage } from './pages/StartPage'
import { SuperAdminOnly } from './pages/SuperAdminOnly'
import { UserPage } from './pages/UserPage'
import { UsersPage } from './pages/UsersPage'
import { WeatherTipsPage } from './pages/WeatherTipsPage'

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
      { path: '/ingredients', element: <IngredientsPage /> },
      { path: '/conflicts', element: <ConflictsPage /> },
      { path: '/products', element: <ProductsPage /> },
      { path: '/products/new', element: <ProductPage /> },
      { path: '/products/:id', element: <ProductPage /> },
      { path: '/review-list', element: <ReviewListPage /> },
      { path: '/rules', element: <RulesPage /> },
      { path: '/rules/new', element: <SuperAdminOnly><RulePage /></SuperAdminOnly> },
      { path: '/rules/:id', element: <RulePage /> },
      { path: '/weather-tips', element: <WeatherTipsPage /> },
      { path: '/badges', element: <BadgesPage /> },
      { path: '/badges/new', element: <BadgePage /> },
      { path: '/badges/:id', element: <BadgePage /> },
      { path: '/users', element: <UsersPage /> },
      { path: '/users/:id', element: <UserPage /> },
      { path: '/admins', element: <SuperAdminOnly><AdminsPage /></SuperAdminOnly> },
      { path: '/audit-log', element: <SuperAdminOnly><AuditPage /></SuperAdminOnly> },
    ],
  },
  { path: '*', element: <NotFoundPage /> },
]
