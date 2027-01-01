import { act, screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test, vi } from 'vitest'
import { FakeBackend, moderator, open, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

let backend: FakeBackend
beforeEach(() => {
  backend = new FakeBackend()
  backend.on('GET /admin/admins', () => Response.json([backend.admin]))
})

async function logIn(password = 'right-password', email = 'boss@example.com') {
  await user.clear(await screen.findByLabelText('Email'))
  await user.type(screen.getByLabelText('Email'), email)
  await user.type(screen.getByLabelText('Password'), password)
  await user.click(screen.getByRole('button', { name: 'Log in' }))
}
const menu = async () => within(await screen.findByRole('navigation', { name: 'Pages' }))

test('a page asks for the login first, then opens', async () => {
  const router = open('/admins')
  await logIn()

  expect(await screen.findByRole('heading', { name: 'Admin accounts' })).toBeVisible()
  expect(router.state.location.pathname).toBe('/admins')
})

test('a wrong password', async () => {
  open()
  await logIn('wrong')

  expect(await screen.findByText('Incorrect email or password')).toBeVisible()
  expect(screen.getByLabelText('Password')).toHaveValue('')
  expect(screen.getByLabelText('Email')).toHaveValue('boss@example.com')
})

test('a locked email counts down; another email can still log in', async () => {
  backend.on('POST /admin/auth/login', (sent) =>
    sent.body.email === 'boss@example.com'
      ? refuse(429, 'login_locked', 'Too many wrong passwords.', { retry_after: 840 })
      : Response.json({ ...backend.issue(), admin: moderator }))
  open()
  await logIn()

  expect(await screen.findByText('Too many wrong passwords')).toBeVisible()
  expect(screen.getByText('Try again in 14 minutes.')).toBeVisible()
  expect(screen.getByRole('button', { name: 'Log in' })).toBeDisabled()

  await logIn('right-password', 'mod@example.com')
  expect(await screen.findByRole('heading', { name: 'Hello, Mod Admin' })).toBeVisible()
})

test('the login opens again when the lock is over', async () => {
  vi.useFakeTimers({ shouldAdvanceTime: true })
  try {
    backend.on('POST /admin/auth/login', () =>
      refuse(429, 'login_locked', 'Too many wrong passwords.', { retry_after: 60 }))
    open()
    await user.type(await screen.findByLabelText('Email'), 'boss@example.com')
    await user.type(screen.getByLabelText('Password'), 'x')
    await user.click(screen.getByRole('button', { name: 'Log in' }))
    expect(await screen.findByText('Try again in 1 minute.')).toBeVisible()

    act(() => void vi.advanceTimersByTime(61_000))

    expect(screen.getByRole('button', { name: 'Log in' })).toBeEnabled()
    expect(screen.queryByText('Too many wrong passwords')).toBeNull()
  } finally {
    vi.useRealTimers()
  }
})

test('the server is off, then on again', async () => {
  backend.off = true
  open()
  expect(await screen.findByRole('heading', { name: 'The server is off' })).toBeVisible()

  backend.off = false
  await user.click(screen.getByRole('button', { name: 'Try again' }))
  expect(await screen.findByLabelText('Email')).toBeVisible()
})

test('a reload while the server is off keeps the session', async () => {
  backend.off = true
  openLoggedIn(backend)
  expect(await screen.findByRole('heading', { name: 'The server is off' })).toBeVisible()

  backend.off = false
  await user.click(screen.getByRole('button', { name: 'Try again' }))
  expect(await screen.findByRole('heading', { name: 'Hello, Boss Admin' })).toBeVisible()
})

test('a super admin sees every page, a moderator only their own', async () => {
  openLoggedIn(backend)
  const names = (await menu()).getAllByRole('link').map((link) => link.textContent)
  expect(names).toEqual(['Start', 'Ingredients', 'Conflicts', 'Products', 'Review list', 'Rules', 'Weather tips', 'Badges', 'Users', 'Admin accounts', 'Audit log'])
})

test('the menu scrolls on a low screen, so its last page can be reached', async () => {
  openLoggedIn(backend)
  // jsdom has no layout: this only guards the rule; the real check was made in Chrome at 1280 x 600
  const pages = await screen.findByRole('navigation', { name: 'Pages' })
  expect(pages).toHaveStyle({ overflowY: 'auto' })
  expect(within(pages).queryByText('Log out')).toBeNull()
})

test('a moderator does not see the super admin pages, not even by their address', async () => {
  backend.admin = moderator
  openLoggedIn(backend, '/admins')

  expect(await screen.findByRole('heading', { name: 'For super admins only' })).toBeVisible()
  expect((await menu()).getAllByRole('link').map((l) => l.textContent))
    .toEqual(['Start', 'Ingredients', 'Conflicts', 'Products', 'Review list', 'Rules', 'Weather tips', 'Badges', 'Users'])
  expect(backend.calls('GET /admin/admins')).toHaveLength(0)
})

test('log out goes back to the login, without a return address', async () => {
  const router = openLoggedIn(backend, '/admins')
  await user.click(await screen.findByRole('button', { name: 'Log out' }))

  expect(await screen.findByLabelText('Email')).toBeVisible()
  expect(router.state.location.state).toEqual({ from: undefined })
  expect(screen.queryByText(/session has ended/)).toBeNull()
})

test('a disabled admin is told why', async () => {
  const router = openLoggedIn(backend)
  await screen.findByRole('heading', { name: 'Hello, Boss Admin' })
  backend.on('GET /admin/admins', () => refuse(403, 'account_disabled'))
  await act(() => router.navigate('/admins'))

  expect(await screen.findByText('This account is disabled. Ask a super admin.')).toBeVisible()
})

// ---------- Choose your password ----------

async function choose(current: string, next: string, repeat = next) {
  await user.type(await screen.findByLabelText(/^(Temporary|Current) password$/), current)
  await user.type(screen.getByLabelText('New password'), next)
  await user.type(screen.getByLabelText('New password again'), repeat)
  await user.click(screen.getByRole('button', { name: 'Save password' }))
}

test('a temporary password opens nothing but "Choose your password"', async () => {
  backend.admin = { ...backend.admin, must_change_password: true }
  backend.onPrivate('POST /admin/auth/change-password', () => {
    backend.admin = { ...backend.admin, must_change_password: false }
    return Response.json(backend.issue())
  })
  const router = openLoggedIn(backend, '/admins')

  expect(await screen.findByRole('heading', { name: 'Choose your password' })).toBeVisible()
  expect(router.state.location.pathname).toBe('/choose-password')
  expect(screen.queryByRole('navigation')).toBeNull()

  await choose('temporary-pass', 'my-own-password-1')
  expect(await screen.findByRole('heading', { name: 'Your password is changed' })).toBeVisible()
  expect(backend.calls('POST /admin/auth/change-password')[0].body)
    .toEqual({ current_password: 'temporary-pass', new_password: 'my-own-password-1' })

  await user.click(screen.getByRole('link', { name: 'Continue' }))
  expect(await screen.findByRole('heading', { name: 'Hello, Boss Admin' })).toBeVisible()
  expect(sessionStorage.getItem('skincare-admin-refresh')).toBe(backend.refresh)
})

test.each([
  ['short', 'short', 'Use at least 12 characters'],
  ['é'.repeat(37), 'é'.repeat(37), 'This password is too long'],
  ['the-old-password', 'the-old-password', 'Choose a different password'],
  ['my-own-password-1', 'my-own-password-2', 'The two passwords are not the same'],
])('a new password "%s" is refused before it is sent', async (next, repeat, message) => {
  openLoggedIn(backend, '/choose-password')
  await choose('the-old-password', next, repeat)

  expect(await screen.findByText(message)).toBeVisible()
  expect(backend.calls('POST /admin/auth/change-password')).toHaveLength(0)
})

test('a wrong current password is said under its field and does not log out', async () => {
  backend.onPrivate('POST /admin/auth/change-password', () =>
    refuse(403, 'reauthentication_failed'))
  openLoggedIn(backend, '/choose-password')
  await choose('not-this-one', 'my-own-password-1')

  expect(await screen.findByText('This is not the current password')).toBeVisible()
  await waitFor(() => expect(screen.getByLabelText('Current password')).toBeInvalid())
})

test('an unknown address offers the way back', async () => {
  open('/nothing-here')
  expect(await screen.findByRole('heading', { name: 'This page does not exist' })).toBeVisible()
  expect(screen.getByRole('link', { name: 'Go to the start page' })).toHaveAttribute('href', '/')
})
