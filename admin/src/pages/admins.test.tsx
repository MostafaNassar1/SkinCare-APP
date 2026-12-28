import { screen, waitFor, within } from '@testing-library/react'
import { user } from '../test/user'
import { beforeEach, expect, test } from 'vitest'
import type { Admin } from '../api/types'
import { boss, FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'

let backend: FakeBackend
let admins: Admin[]
const former = {
  ...moderator, id: 3, full_name: 'Former Admin', email: 'former@example.com', is_active: false,
}

beforeEach(() => {
  backend = new FakeBackend()
  admins = [boss, moderator, former]
  backend.onPrivate('GET /admin/admins', () => Response.json(admins))
  backend.onPrivate('PATCH /admin/admins/2', (sent) => {
    admins = admins.map((a) => (a.id === 2 ? { ...a, ...sent.body } : a))
    return Response.json(admins[1])
  })
})

const row = async (name: string) =>
  within((await screen.findByRole('cell', { name: new RegExp(`^${name}`) })).closest('tr')!)
const edit = async (name: string) => {
  await user.click(await screen.findByRole('button', { name: `Edit ${name}` }))
  return within(await screen.findByRole('dialog'))
}
const closed = () => waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())

test('the list: who, role, status; no Edit on your own row', async () => {
  openLoggedIn(backend, '/admins')

  expect((await row('Boss Admin')).getByText('Super admin')).toBeVisible()
  expect((await row('Boss Admin')).getByText('Boss Admin (you)')).toBeVisible()
  expect((await row('Boss Admin')).queryByRole('button')).toBeNull()
  expect((await row('Former Admin')).getByText('Disabled')).toBeVisible()
  expect((await row('Mod Admin')).getByText('Active')).toBeVisible()
})

test('add an admin', async () => {
  backend.onPrivate('POST /admin/admins', (sent) => {
    const { password: _, ...rest } = sent.body
    const added = { ...moderator, ...rest, id: 4, must_change_password: true }
    admins = [...admins, added]
    return Response.json(added, { status: 201 })
  })
  openLoggedIn(backend, '/admins')
  await user.click(await screen.findByRole('button', { name: 'Add admin' }))
  const form = within(await screen.findByRole('dialog', { name: 'Add an admin' }))
  await user.type(form.getByLabelText('Name'), ' New Admin ')
  await user.type(form.getByLabelText('Email'), 'new@example.com')
  await user.type(form.getByLabelText('Temporary password'), 'too-short')
  await user.click(form.getByRole('button', { name: 'Add admin' }))
  expect(form.getByText('Use at least 12 characters')).toBeVisible()
  expect(backend.calls('POST /admin/admins')).toHaveLength(0)

  await user.type(form.getByLabelText('Temporary password'), '-no-more')
  await user.click(form.getByRole('button', { name: 'Add admin' }))

  expect((await row('New Admin')).getByText('Temporary password')).toBeVisible()
  await closed()
  expect(backend.calls('POST /admin/admins')[0].body).toEqual({
    full_name: 'New Admin', email: 'new@example.com', role: 'moderator',
    password: 'too-short-no-more',
  })
})

test('a refused new admin keeps the form and says why', async () => {
  backend.onPrivate('POST /admin/admins', () =>
    refuse(409, 'email_taken', 'An admin with this email already exists'))
  openLoggedIn(backend, '/admins')
  await user.click(await screen.findByRole('button', { name: 'Add admin' }))
  const form = within(await screen.findByRole('dialog'))
  await user.type(form.getByLabelText('Name'), 'New Admin')
  await user.type(form.getByLabelText('Email'), 'mod@example.com')
  await user.type(form.getByLabelText('Temporary password'), 'temporary-pass-1')
  await user.click(form.getByRole('button', { name: 'Add admin' }))

  expect(await form.findByText('An admin with this email already exists')).toBeVisible()
  expect(form.getByLabelText('Name')).toHaveValue('New Admin')
})

test('only what changed is sent', async () => {
  openLoggedIn(backend, '/admins')
  const form = await edit('Mod Admin')
  await user.type(form.getByLabelText('Name'), ' Two')
  await user.click(form.getByRole('button', { name: 'Save' }))

  expect((await row('Mod Admin Two')).getByText('Moderator')).toBeVisible()
  expect(backend.calls('PATCH /admin/admins/2').map((s) => s.body))
    .toEqual([{ full_name: 'Mod Admin Two' }])
})

test('nothing changed: nothing is sent', async () => {
  openLoggedIn(backend, '/admins')
  const form = await edit('Mod Admin')
  await user.click(form.getByRole('button', { name: 'Save' }))

  await closed()
  expect(backend.calls('PATCH /admin/admins/2')).toHaveLength(0)
})

test('disabling asks first', async () => {
  openLoggedIn(backend, '/admins')
  const form = await edit('Mod Admin')
  await user.click(form.getByRole('button', { name: 'Disable account' }))
  expect(form.getByText(/They are logged out at once/)).toBeVisible()
  expect(backend.calls('PATCH /admin/admins/2')).toHaveLength(0)

  await user.click(form.getByRole('button', { name: 'Disable account' }))

  expect(await (await row('Mod Admin')).findByText('Disabled')).toBeVisible()
  expect(backend.calls('PATCH /admin/admins/2')[0].body).toEqual({ is_active: false })
})

test('a disabled admin can be enabled', async () => {
  backend.onPrivate('PATCH /admin/admins/3', () => Response.json(former))
  openLoggedIn(backend, '/admins')
  const form = await edit('Former Admin')
  await user.click(form.getByRole('button', { name: 'Enable account' }))

  await closed()
  expect(backend.calls('PATCH /admin/admins/3')[0].body).toEqual({ is_active: true })
})

test('set a temporary password', async () => {
  backend.onPrivate('PUT /admin/admins/2/password', () => new Response(null, { status: 204 }))
  openLoggedIn(backend, '/admins')
  const form = await edit('Mod Admin')
  await user.click(form.getByRole('button', { name: 'Set a temporary password' }))
  await user.type(form.getByLabelText('Temporary password'), 'temporary-pass-1')
  await user.click(form.getByRole('button', { name: 'Set password' }))

  await closed()
  expect(backend.calls('PUT /admin/admins/2/password')[0].body)
    .toEqual({ password: 'temporary-pass-1' })
})

test('the server goes off while saving: nothing is said to be saved', async () => {
  openLoggedIn(backend, '/admins')
  const form = await edit('Mod Admin')
  await user.type(form.getByLabelText('Name'), ' Two')
  backend.off = true
  await user.click(form.getByRole('button', { name: 'Save' }))

  expect(await form.findByText('The server is off')).toBeVisible()
  expect(form.getByText(/may not be saved/)).toBeVisible()
  expect(form.getByLabelText('Name')).toHaveValue('Mod Admin Two')
})
