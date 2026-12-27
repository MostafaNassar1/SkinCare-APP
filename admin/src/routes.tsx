import type { RouteObject } from 'react-router'
import { ConnectionPage } from './pages/ConnectionPage'
import { NotFoundPage } from './pages/NotFoundPage'

export const routes: RouteObject[] = [
  { path: '/', element: <ConnectionPage /> },
  { path: '*', element: <NotFoundPage /> },
]
