import { screen, waitFor, within } from '@testing-library/react'
import { user } from '../test/user'
import { beforeEach, expect, test } from 'vitest'
import type { AuditEntry } from '../api/types'
import { boss, FakeBackend, moderator, openLoggedIn } from '../test/backend'
import { actionText, changesOf, whenText } from './auditText'

const entry: AuditEntry = {
  id: 9, at: '2026-12-27T10:42:00', admin_id: 1, admin_name: 'Boss Admin', action: 'admin.updated',
  area: 'admins', target_id: 2, label: 'Mod Admin',
  before: { role: 'moderator' }, after: { role: 'super_admin' },
}
const script: AuditEntry = {
  ...entry, id: 8, admin_id: null, admin_name: null, action: 'admin.password_set', before: {}, after: {},
}

let backend: FakeBackend
let pages: Record<string, { entries: AuditEntry[]; has_more: boolean }>
beforeEach(() => {
  backend = new FakeBackend()
  pages = { '': { entries: [entry, script], has_more: false } }
  backend.onPrivate('GET /admin/admins', () => Response.json([boss, moderator]))
  backend.onPrivate('GET /admin/audit-log', (sent) =>
    Response.json(pages[new URLSearchParams(sent.path.split('?')[1]).get('before_id') ?? '']))
})
const asked = () =>
  Object.fromEntries(new URLSearchParams(backend.calls('GET /admin/audit-log').at(-1)!.path.split('?')[1]))

test('who changed what, with before and after', async () => {
  openLoggedIn(backend, '/audit-log')
  const row = within((await screen.findByText('Changed the admin')).closest('tr')!)
  expect(row.getByText('Boss Admin')).toBeVisible()
  expect(row.getByText('Mod Admin')).toBeVisible()

  await user.click(row.getByRole('button', { name: 'Show' }))
  const details = within(screen.getByRole('table', { name: 'Before and after' }))
  expect(details.getAllByRole('cell').map((cell) => cell.textContent))
    .toEqual(['Role', 'Moderator', 'Super admin'])

  await user.click(row.getByRole('button', { name: 'Hide' }))
  expect(screen.queryByRole('table', { name: 'Before and after' })).toBeNull()
})

test('a change made with a script, without values to show', async () => {
  openLoggedIn(backend, '/audit-log')
  const row = within((await screen.findByText('On the server')).closest('tr')!)
  expect(row.queryByRole('button')).toBeNull()
})

test('the filters are asked from the server', async () => {
  openLoggedIn(backend, '/audit-log')
  await screen.findByText('Changed the admin')
  expect(asked()).toEqual({ days: '30' })

  await user.type(screen.getByLabelText('Search'), 'mod')
  await user.click(screen.getByRole('combobox', { name: 'Admin' }))
  await user.click(await screen.findByRole('option', { name: 'Mod Admin' }))
  await user.click(screen.getByRole('combobox', { name: 'Period' }))
  await user.click(await screen.findByRole('option', { name: 'Since the start' }))

  await waitFor(() => expect(asked()).toEqual({ q: 'mod', admin_id: '2' }))
})

test('older changes are added below', async () => {
  pages = {
    '': { entries: [entry, script], has_more: true },
    '8': { entries: [{ ...entry, id: 7, label: 'Oldest one' }], has_more: false },
  }
  openLoggedIn(backend, '/audit-log')
  await user.click(await screen.findByRole('button', { name: 'Show older changes' }))

  expect(await screen.findByText('Oldest one')).toBeVisible()
  expect(screen.getByText('On the server')).toBeVisible()
  expect(screen.queryByRole('button', { name: 'Show older changes' })).toBeNull()
})

test('nothing found', async () => {
  pages = { '': { entries: [], has_more: false } }
  openLoggedIn(backend, '/audit-log')
  expect(await screen.findByText('No changes found.')).toBeVisible()
})

test('texts', () => {
  expect(actionText('something.new')).toBe('something.new')
  const added = { ...entry, before: {}, after: { is_active: false, full_name: 'X', other: 5 } }
  expect(changesOf(added)).toEqual([
    { field: 'Name', before: '–', after: 'X' },
    { field: 'Status', before: '–', after: 'Disabled' },
    { field: 'other', before: '–', after: '5' },
  ])
  expect(whenText('2026-12-27T10:42:00', new Date('2026-12-28'))).toBe('27 Dec, 10:42')
  expect(whenText('2026-12-27T10:42:00', new Date('2027-01-28'))).toBe('27 Dec 2026, 10:42')
})

test('ingredients and conflicts are written in words', () => {
  expect(actionText('ingredient.updated')).toBe('Changed the ingredient')
  expect(actionText('conflict.deleted')).toBe('Removed the conflict')
  const flagged = {
    ...entry, before: { avoid_during_pregnancy: false, kind: 'allergen' },
    after: { avoid_during_pregnancy: true, kind: 'active' },
  }
  expect(changesOf(flagged)).toEqual([
    { field: 'Kind', before: 'Allergen', after: 'Active' },
    { field: 'In pregnancy', before: 'Not flagged', after: 'Avoid' },
  ])
})
