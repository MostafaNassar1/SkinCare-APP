import { render } from '@testing-library/react'
import { createMemoryRouter, RouterProvider } from 'react-router'
import { vi } from 'vitest'
import type { Admin } from '../api/types'
import { Providers } from '../Providers'
import { routes } from '../routes'

export const boss: Admin = {
  id: 1, full_name: 'Boss Admin', email: 'boss@example.com', role: 'super_admin', is_active: true,
  must_change_password: false, created_at: '2026-12-27T10:00:00Z',
}
export const moderator: Admin = {
  ...boss, id: 2, full_name: 'Mod Admin', email: 'mod@example.com', role: 'moderator',
}

export interface Sent { method: string; path: string; body: any; token: string | null; type: string | null }
type Answer = Response | Promise<Response>
type Handler = (sent: Sent) => Answer

export function refuse(status: number, code: string, message = code, details: unknown = null) {
  return Response.json(
    { error: { code, message, details } }, { status, headers: { 'X-Request-ID': 'abcdef1234' } },
  )
}

/**
 * A pretend backend with the real rules for tokens: each refresh token works once, and using one
 * twice ends the session. `on` adds or replaces answers ("GET /admin/admins").
 */
export class FakeBackend {
  admin = { ...boss }
  off = false
  sent: Sent[] = []
  access = ''
  refresh = ''
  #count = 0
  #handlers = new Map<string, Handler>()

  constructor() {
    vi.stubGlobal('fetch', async (url: string, init: RequestInit) => {
      if (this.off) throw new TypeError('Failed to fetch')
      const { pathname, search } = new URL(url)
      const sent: Sent = {
        method: init.method ?? 'GET',
        path: pathname + search,
        body: typeof init.body === 'string' ? JSON.parse(init.body) : init.body ?? undefined,
        token: new Headers(init.headers).get('Authorization')?.replace('Bearer ', '') ?? null,
        type: new Headers(init.headers).get('Content-Type'),
      }
      this.sent.push(sent)
      const own = this.#handlers.get(`${sent.method} ${pathname}`)
      return own ? own(sent) : this.#answer(sent, pathname)
    })
  }

  on(request: string, handler: Handler) {
    this.#handlers.set(request, handler)
  }

  /** An answer only for the live access token, like every page of the real backend. */
  onPrivate(request: string, handler: Handler) {
    this.on(request, (sent) =>
      sent.token === this.access ? handler(sent) : refuse(401, 'unauthorized'))
  }

  issue() {
    this.#count++
    this.access = `access-${this.#count}`
    this.refresh = `refresh-${this.#count}`
    return { access_token: this.access, refresh_token: this.refresh, expires_in: 900 }
  }

  #answer(sent: Sent, path: string): Answer {
    switch (`${sent.method} ${path}`) {
      case 'GET /health':
        return Response.json({ status: 'ok', database: 'connected' })
      case 'GET /admin/suggestions': // read by the menu of every page
        return Response.json([])
      case 'POST /admin/auth/login':
        return sent.body.password === 'right-password'
          ? Response.json({ ...this.issue(), admin: this.admin })
          : refuse(401, 'invalid_credentials', 'Incorrect email or password')
      case 'POST /admin/auth/refresh':
        if (sent.body.refresh_token !== this.refresh) {
          this.refresh = '' // reuse: the whole family is revoked
          return refuse(401, 'invalid_refresh_token')
        }
        return Response.json(this.issue())
      case 'POST /admin/auth/logout':
        return new Response(null, { status: 204 })
      case 'GET /admin/auth/me':
        return sent.token === this.access
          ? Response.json(this.admin) : refuse(401, 'unauthorized')
    }
    throw new Error(`The fake backend has no answer for ${sent.method} ${path}`)
  }

  calls(request: string) {
    return this.sent.filter((s) => `${s.method} ${s.path.split('?')[0]}` === request)
  }
}

export const STORAGE_KEY = 'skincare-admin-refresh'

/** The website with a session already stored in this tab. */
export function openLoggedIn(backend: FakeBackend, path = '/') {
  sessionStorage.setItem(STORAGE_KEY, backend.issue().refresh_token)
  return open(path)
}

export function open(path = '/') {
  const router = createMemoryRouter(routes, { initialEntries: [path] })
  render(<Providers><RouterProvider router={router} /></Providers>)
  return router
}
