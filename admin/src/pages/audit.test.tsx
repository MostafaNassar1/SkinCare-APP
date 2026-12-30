import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { AuditEntry } from '../api/types'
import { boss, FakeBackend, moderator, openLoggedIn } from '../test/backend'
import { user } from '../test/user'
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

test('a changed product in words', () => {
  const change = (area: string, before: object, after: object) => changesOf({
    id: 1, at: '', admin_id: 1, admin_name: 'Boss', action: '', area, target_id: 1, label: '',
    before: { ...before }, after: { ...after },
  })
  expect(change('products', {
    is_active: true, ingredients: [], suitable_for_sensitive: true, checked_on: '2026-10-28',
  }, {
    is_active: false, ingredients: ['Niacinamide 10%', 'Retinol'], suitable_for_sensitive: false,
    checked_on: '2026-12-01',
  })).toEqual([
    { field: 'Status', before: 'Active', after: 'Retired' },
    { field: 'Contains', before: 'None', after: 'Niacinamide 10%, Retinol' },
    { field: 'Sensitive skin', before: 'Suitable', after: 'Not offered' },
    { field: 'Checked on', before: '28 Oct 2026', after: '1 Dec 2026' },
  ])
  expect(change('admins', { is_active: true }, { is_active: false })[0].after).toBe('Disabled')
  expect(change('product_suggestions', { status: 'pending' }, { status: 'rejected' })).toEqual([
    { field: 'Status', before: 'Waiting', after: 'Rejected' },
  ])
})

test('a changed rule in words', () => {
  expect(actionText('rule.updated')).toBe('Changed the rule')
  const change = {
    ...entry, area: 'concern_recommendation_mapping',
    before: {
      is_active: true, time_of_day: 'both', min_severity: 'mild', skin_type: null, priority: 5,
      days: ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'], products: ['A Gel', 'B Cream'],
    },
    after: {
      is_active: false, time_of_day: 'evening', min_severity: 'moderate', skin_type: 'dry',
      priority: 6, days: ['mon', 'fri'], products: ['B Cream', 'A Gel'],
    },
  }
  expect(changesOf(change)).toEqual([
    { field: 'Status', before: 'Active', after: 'Off' },
    { field: 'When', before: 'Morning + evening', after: 'Evening' },
    { field: 'From level', before: 'Mild', after: 'Moderate' },
    { field: 'Skin type', before: 'Any', after: 'Dry' },
    { field: 'Days', before: 'Every day', after: 'Mon, Fri' },
    { field: 'Priority', before: '5', after: '6' },
    { field: 'Products, best first', before: 'A Gel, B Cream', after: 'B Cream, A Gel' },
  ])
})

test('changes of tips and badges are said in words', () => {
  const texts = (area: string, before: object, after: object) => changesOf({
    ...entry, area, before: before as typeof entry.before, after: after as typeof entry.after,
  }).map((change) => [change.field, change.before, change.after])
  expect(texts('weather_skin_tips',
    { weather_condition: 'hot', skin_type: 'oily', concern: 'Acne', is_active: true },
    { weather_condition: 'high_uv', skin_type: null, concern: null, is_active: false },
  )).toEqual(expect.arrayContaining([
    ['Weather', 'Hot', 'High UV'], ['Skin type', 'Oily', 'Any'],
    ['First for users with', 'Acne', '–'], ['Status', 'Active', 'Off'],
  ]))
  expect(texts('achievements',
    { criteria_type: 'streak_days', criteria_value: 3, title: 'Old', icon_url: null, is_active: true },
    { criteria_type: 'scans_completed', criteria_value: 5, title: 'New', icon_url: 'https://x.y/z.png', is_active: false },
  )).toEqual(expect.arrayContaining([
    ['Earned by', 'Streak', 'Scans'], ['Goal', '3', '5'], ['Title', 'Old', 'New'],
    ['Picture', '–', 'https://x.y/z.png'], ['Status', 'Active', 'Off'],
  ]))
})
