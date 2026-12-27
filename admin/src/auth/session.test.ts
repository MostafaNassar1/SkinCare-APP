import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { ServerOfflineError } from '../api/client'
import { boss, FakeBackend, refuse, STORAGE_KEY } from '../test/backend'
import { Session } from './session'

let backend: FakeBackend
let session: Session

beforeEach(() => {
  backend = new FakeBackend()
  backend.onPrivate('GET /thing', () => Response.json('thing'))
  session = new Session()
})
afterEach(() => {
  vi.useRealTimers()
})

const login = () => session.login('boss@example.com', 'right-password')
const get = () => session.request<string>('GET', '/thing')

test('the access token is never stored, the refresh token only in this tab', async () => {
  await login()

  expect(session.getState()).toEqual({ status: 'signedIn', admin: boss })
  expect({ ...sessionStorage }).toEqual({ [STORAGE_KEY]: 'refresh-1' })
  expect(localStorage).toHaveLength(0)
  await expect(get()).resolves.toBe('thing')
})

test('a reload opens the session again', async () => {
  sessionStorage.setItem(STORAGE_KEY, backend.issue().refresh_token)

  await session.start()

  expect(session.getState()).toEqual({ status: 'signedIn', admin: boss })
  expect(sessionStorage.getItem(STORAGE_KEY)).toBe('refresh-2')
})

test('without a stored session nothing is asked', async () => {
  await session.start()
  expect(session.getState()).toEqual({ status: 'signedOut', reason: null })
  expect(backend.sent).toEqual([])
})

test('requests at the same moment share one refresh', async () => {
  sessionStorage.setItem(STORAGE_KEY, backend.issue().refresh_token)

  const answers = await Promise.all([session.start(), session.start(), get(), get(), get()])

  expect(answers.slice(2)).toEqual(['thing', 'thing', 'thing'])
  expect(backend.calls('POST /admin/auth/refresh')).toHaveLength(1)
})

test('the access token is renewed shortly before it expires', async () => {
  vi.useFakeTimers({ toFake: ['Date'] })
  await login()
  vi.setSystemTime(Date.now() + 14 * 60_000)
  await get()
  expect(backend.calls('POST /admin/auth/refresh')).toHaveLength(0)

  vi.setSystemTime(Date.now() + 40_000)
  await get()
  expect(backend.calls('POST /admin/auth/refresh')).toHaveLength(1)
  expect(backend.calls('GET /thing').at(-1)?.token).toBe('access-2')
})

test('an access token refused by the server is renewed and the request repeated once', async () => {
  await login()
  backend.access = 'another'

  await expect(get()).resolves.toBe('thing')

  expect(backend.calls('GET /thing').map((s) => s.token)).toEqual(['access-1', 'access-2'])
  backend.on('GET /thing', () => refuse(401, 'unauthorized'))
  await expect(get()).rejects.toMatchObject({ code: 'unauthorized' })
  expect(backend.calls('GET /thing')).toHaveLength(4) // no endless loop
})

test.each([
  ['invalid_refresh_token', 401, 'ended'],
  ['account_disabled', 403, 'account_disabled'],
  ['role_not_allowed', 403, 'role_not_allowed'],
])('%s ends the session', async (code, status, reason) => {
  sessionStorage.setItem(STORAGE_KEY, 'old')
  backend.on('POST /admin/auth/refresh', () => refuse(status, code))

  await session.start()

  expect(session.getState()).toEqual({ status: 'signedOut', reason })
  expect(sessionStorage).toHaveLength(0)
})

test('a server that is off never logs anybody out', async () => {
  sessionStorage.setItem(STORAGE_KEY, backend.issue().refresh_token)
  backend.off = true
  await session.start()
  expect(session.getState()).toEqual({ status: 'offline' })
  expect(sessionStorage.getItem(STORAGE_KEY)).toBe('refresh-1')

  backend.off = false
  await session.start()
  expect(session.getState().status).toBe('signedIn')

  backend.off = true
  await expect(get()).rejects.toBeInstanceOf(ServerOfflineError)
  expect(session.getState().status).toBe('signedIn')
})

test('logout forgets the session first and tells the server', async () => {
  await login()
  session.logout()

  expect(session.getState()).toEqual({ status: 'signedOut', reason: 'logged_out' })
  expect(sessionStorage).toHaveLength(0)
  await vi.waitFor(() =>
    expect(backend.calls('POST /admin/auth/logout')[0].body).toEqual({ refresh_token: 'refresh-1' }))
})

test('logout works while the server is off', async () => {
  await login()
  backend.off = true
  session.logout()
  expect(sessionStorage).toHaveLength(0)
})

test('a refresh answered after the logout does not bring the session back', async () => {
  sessionStorage.setItem(STORAGE_KEY, 'refresh-0')
  let answer!: (response: Response) => void
  backend.on('POST /admin/auth/refresh', () => new Promise((resolve) => (answer = resolve)))
  const starting = session.start()
  await vi.waitFor(() => expect(answer).toBeDefined())

  session.logout()
  answer(Response.json({ access_token: 'late', refresh_token: 'late-refresh', expires_in: 900 }))
  await starting

  expect(session.getState()).toEqual({ status: 'signedOut', reason: 'logged_out' })
  expect(sessionStorage).toHaveLength(0)
  // the token of the late answer is closed on the server too
  expect(backend.calls('POST /admin/auth/logout').map((s) => s.body.refresh_token))
    .toEqual(['refresh-0', 'late-refresh'])
})

test('a role changed meanwhile is read again', async () => {
  await login()
  backend.admin = { ...boss, role: 'moderator' }
  backend.on('GET /thing', () => refuse(403, 'super_admin_required'))

  await expect(get()).rejects.toMatchObject({ code: 'super_admin_required' })

  await vi.waitFor(() =>
    expect(session.getState()).toMatchObject({ admin: { role: 'moderator' } }))
})
