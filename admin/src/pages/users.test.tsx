import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { UserAccount } from '../api/types'
import { boss, FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'
import { actionText } from './auditText'

const person = (id: number, more: Partial<UserAccount> = {}): UserAccount => ({
  id, full_name: `Person ${id}`, email: `person${id}@example.com`, email_verified: true,
  signed_up_with: 'email', created_at: '2026-12-20T12:00:00Z', is_active: true, scans: 2, ...more,
})
let backend: FakeBackend
let people: UserAccount[]

const queryOf = (path: string) => Object.fromEntries(new URLSearchParams(path.split('?')[1]))
beforeEach(() => {
  backend = new FakeBackend()
  people = [
    person(41),
    person(42, { signed_up_with: 'google', is_active: false, scans: 0 }),
    person(43, { email_verified: false }),
  ]
  backend.onPrivate('GET /admin/users', (sent) => {
    const { offset, limit, q, status } = queryOf(sent.path)
    const found = people.filter((p) => (!q || p.email.includes(q))
      && (!status || p.is_active === (status === 'active')))
    return Response.json({
      users: found.slice(Number(offset), Number(offset) + Number(limit)), total: found.length,
    })
  })
  for (const { id } of people) {
    const path = `/admin/users/${id}`
    const find = () => people.find((p) => p.id === id)!
    backend.onPrivate(`GET ${path}`, () => Response.json(find()))
    backend.onPrivate(`PATCH ${path}`, (sent) => {
      people = people.map((p) => (p.id === id ? { ...p, ...sent.body } : p))
      return Response.json(find())
    })
  }
})
const many = (n: number) => Array.from({ length: n }, (_, i) => person(100 + i))
const rows = () => screen.getAllByRole('row').slice(1).map((row) => row.textContent)
const asked = () => queryOf(backend.calls('GET /admin/users').at(-1)!.path)
const click = (name: string) => user.click(screen.getByRole('button', { name }))
const changes = (id: number) => backend.calls(`PATCH /admin/users/${id}`).map((call) => call.body)
const openUser = async (id: number) => {
  const router = openLoggedIn(backend, `/users/${id}`)
  await screen.findByRole('heading', { name: `Person ${id}` })
  return router
}

test('the list: account data of every user', async () => {
  const router = openLoggedIn(backend, '/users')
  expect(await screen.findByText(/^3 accounts\./)).toBeVisible()
  expect(rows()).toEqual([
    'Person 41person41@example.com20 Dec 2026Email2ActiveOpen',
    'Person 42person42@example.com20 Dec 2026Google0DisabledOpen',
    'Person 43person43@example.com20 Dec 2026Email2Not confirmedOpen',
  ])
  await user.click(screen.getByRole('link', { name: 'Open Person 42, person42@example.com' }))
  expect(await screen.findByRole('heading', { name: 'Person 42' })).toBeVisible()
  expect(router.state.location.pathname).toBe('/users/42')
})

test('the server cuts the pages', async () => {
  people = many(23)
  openLoggedIn(backend, '/users')
  expect(await screen.findByText('Showing 1 to 10 of 23')).toBeVisible()
  await click('Next page')
  expect(await screen.findByText('Showing 11 to 20 of 23')).toBeVisible()
  expect(rows()[0]).toContain('Person 110')
  await click('Next page')
  expect(await screen.findByText('Showing 21 to 23 of 23')).toBeVisible()
  expect(screen.queryByRole('button', { name: 'Next page' })).toBeNull()
  await click('Previous page')
  expect(await screen.findByText('Showing 11 to 20 of 23')).toBeVisible()
})

test('the server searches, and a search starts at the first page', async () => {
  people = [...many(23), person(7, { email: 'karim@example.com' })]
  openLoggedIn(backend, '/users')
  await user.click(await screen.findByRole('button', { name: 'Next page' }))
  await screen.findByText('Showing 11 to 20 of 24')

  await user.type(screen.getByLabelText('Search'), ' karim ')

  await waitFor(() => expect(asked()).toEqual({ limit: '10', offset: '0', q: 'karim' }))
  expect(await screen.findByText('Showing 1 to 1 of 1')).toBeVisible()
  expect(screen.queryByText(/^1 account\./)).toBeNull() // the number of all accounts only
})

test('a search with many results starts at the first page too', async () => {
  people = many(24)
  openLoggedIn(backend, '/users')
  await user.click(await screen.findByRole('button', { name: 'Next page' }))
  await screen.findByText('Showing 11 to 20 of 24')
  await user.type(screen.getByLabelText('Search'), 'person')
  await waitFor(() => expect(asked()).toEqual({ limit: '10', offset: '0', q: 'person' }))
  expect(await screen.findByText('Showing 1 to 10 of 24')).toBeVisible()
})

test('the filter on the first page', async () => {
  openLoggedIn(backend, '/users')
  await screen.findByText('Showing 1 to 3 of 3')
  await user.click(screen.getByRole('combobox', { name: 'Status' }))
  await user.click(await screen.findByRole('option', { name: 'Active' }))
  expect(await screen.findByText('Showing 1 to 2 of 2')).toBeVisible()
  expect(asked()).toEqual({ limit: '10', offset: '0', status: 'active' })
})

test('the filter starts at the first page too', async () => {
  people = [...many(23), person(7, { is_active: false })]
  openLoggedIn(backend, '/users')
  await user.click(await screen.findByRole('button', { name: 'Next page' }))
  await screen.findByText('Showing 11 to 20 of 24')
  const seen = backend.calls('GET /admin/users').length

  await user.click(screen.getByRole('combobox', { name: 'Status' }))
  await user.click(await screen.findByRole('option', { name: 'Disabled' }))

  expect(await screen.findByText('Showing 1 to 1 of 1')).toBeVisible()
  expect(backend.calls('GET /admin/users').slice(seen).map((call) => queryOf(call.path)))
    .toEqual([{ limit: '10', offset: '0', status: 'disabled' }])
})

test('nobody found', async () => {
  people = []
  openLoggedIn(backend, '/users')
  expect(await screen.findByText('Nothing found')).toBeVisible()
  expect(screen.queryByRole('table')).toBeNull()
})

test('a last page that emptied meanwhile becomes the one before', async () => {
  people = many(11)
  openLoggedIn(backend, '/users')
  await screen.findByText('Showing 1 to 10 of 11')
  people = many(10)
  await click('Next page')
  expect(await screen.findByText('Showing 1 to 10 of 10')).toBeVisible()
})

test('one user', async () => {
  await openUser(42)
  const account = within(screen.getByRole('region', { name: 'Account' }))
  const facts = account.getAllByRole('definition').map((value) => value.textContent)
  expect(facts).toEqual(['20 Dec 2026, with Google', 'Yes', 'Disabled', '0', '#42'])
  expect(account.getByText(/are private\. Admins cannot open them\./)).toBeVisible()
})

test('disabling asks first, then shows the new status', async () => {
  await openUser(41)
  await click('Disable account')
  const question = within(await screen.findByRole('dialog', { name: 'Disable this account?' }))
  expect(question.getByText(/person41@example\.com/)).toBeVisible()
  expect(changes(41)).toEqual([])
  await user.click(question.getByRole('button', { name: 'Cancel' }))
  await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
  expect(changes(41)).toEqual([])

  await click('Disable account')
  await user.click(await screen.findByRole('button', { name: 'Disable it' }))

  expect(await screen.findByText('This account is disabled')).toBeVisible()
  expect(screen.getByText('Disabled')).toBeVisible()
  await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
  expect(changes(41)).toEqual([{ is_active: false }])
})

test('enabling again', async () => {
  await openUser(42)
  await click('Enable account')
  expect(await screen.findByRole('button', { name: 'Disable account' })).toBeVisible()
  expect(changes(42)).toEqual([{ is_active: true }])
})

test('the list shows the new status when coming back', async () => {
  const router = openLoggedIn(backend, '/users')
  await user.click(await screen.findByRole('link', { name: /^Open Person 42/ }))
  await user.click(await screen.findByRole('button', { name: 'Enable account' }))
  await screen.findByRole('button', { name: 'Disable account' })
  await user.click(screen.getByRole('link', { name: 'Back to the users' }))
  await waitFor(() => expect(router.state.location.pathname).toBe('/users'))
  await waitFor(() => expect(rows()[1]).toContain('Active'))
})

test('a refusal is said in the question', async () => {
  backend.onPrivate('PATCH /admin/users/41', () => refuse(409, 'email_not_confirmed', 'Not confirmed yet'))
  await openUser(41)
  await click('Disable account')
  await user.click(await screen.findByRole('button', { name: 'Disable it' }))
  expect(await within(screen.getByRole('dialog')).findByText('Not confirmed yet')).toBeVisible()
})

test('a server that stops while disabling does not take the page away', async () => {
  await openUser(41)
  await click('Disable account')
  backend.off = true
  await user.click(await screen.findByRole('button', { name: 'Disable it' }))
  expect(await screen.findByText('The server is off')).toBeVisible()
  expect(screen.getByRole('button', { name: 'Disable it' })).toBeVisible()
})

test('an unconfirmed account has no button', async () => {
  await openUser(43)
  expect(screen.getByText('This account cannot be used yet')).toBeVisible()
  expect(screen.queryByRole('button', { name: /account$/ })).toBeNull()
})

test('a moderator reads, without the button', async () => {
  backend.admin = moderator
  await openUser(41)
  expect(screen.getByText('person41@example.com')).toBeVisible()
  expect(screen.queryByRole('button', { name: /account$/ })).toBeNull()
  expect(screen.queryByText(/Disable this account/)).toBeNull()
})

test.each(['/users/999', '/users/abc'])('%s: not found', async (path) => {
  backend.onPrivate('GET /admin/users/999', () => refuse(404, 'user_not_found', 'User not found'))
  openLoggedIn(backend, path)
  expect(await screen.findByRole('heading', { name: 'User not found' })).toBeVisible()
  expect(backend.calls('GET /admin/users/abc')).toEqual([])
})

test('the audit log names the user by number', async () => {
  backend.onPrivate('GET /admin/admins', () => Response.json([boss]))
  backend.onPrivate('GET /admin/audit-log', () => Response.json({
    has_more: false,
    entries: [{
      id: 1, at: '2026-12-27T10:42:00', admin_id: 1, admin_name: 'Boss Admin', area: 'users',
      action: 'user.disabled', target_id: 41, label: 'User #41',
      before: { is_active: true }, after: { is_active: false },
    }],
  }))
  openLoggedIn(backend, '/audit-log')
  expect((await screen.findByText(/^Disabled the account of/)).textContent)
    .toBe('Disabled the account of User #41')
  await click('Show')
  const details = within(screen.getByRole('table', { name: 'Before and after' }))
  expect(details.getAllByRole('cell').map((cell) => cell.textContent)).toEqual(['Status', 'Active', 'Disabled'])
  await user.click(screen.getByRole('combobox', { name: 'Page' }))
  expect(await screen.findByRole('option', { name: 'Users' })).toBeVisible()
  expect(actionText('user.enabled')).toBe('Enabled the account of')
})
