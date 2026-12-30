import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import server from '../../../backend/app/services/achievement_service.py?raw'
import type { Badge, GoalKind } from '../api/types'
import { earnedText, goalText } from '../components/badgeText'
import { FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

const badge = (id: number, more: Partial<Badge> = {}): Badge => ({
  id, title: `Badge ${id}`, description: 'Complete your routine 3 days in a row.', icon_url: null,
  criteria_type: 'streak_days', criteria_value: 3, is_active: true, users: 0, goal_locked: false,
  ...more,
})
let backend: FakeBackend
let badges: Badge[]
const picture = new File(['picture'], 'fire.png', { type: 'image/png' })

beforeEach(() => {
  backend = new FakeBackend()
  backend.admin = moderator // badges are open to both roles
  badges = [
    badge(1), badge(2, { users: null, goal_locked: true, icon_url: 'https://x.y/two.png' }),
    badge(3, { criteria_type: 'scans_completed', criteria_value: 10, users: 9, goal_locked: true, is_active: false }),
  ]
  backend.onPrivate('GET /admin/badges', () => Response.json(badges))
  backend.onPrivate('POST /admin/badges', (sent) => {
    badges = [...badges, badge(9, sent.body)]
    return Response.json(badges.at(-1), { status: 201 })
  })
})

const set = (id: number, more: Partial<Badge>) => {
  badges = badges.map((item) => (item.id === id ? { ...item, ...more } : item))
  return Response.json(badges.find((item) => item.id === id))
}
const bodies = (request: string) => backend.calls(request).map((call) => call.body)
const click = (name: string) => user.click(screen.getByRole('button', { name }))
const fileInput = () => document.querySelector<HTMLInputElement>('input[type=file]')!
const preview = () => within(screen.getByRole('region', { name: 'In the app' }))
const pictures = () => [...document.querySelectorAll('.badge-preview img')].map((img) => img.getAttribute('src'))
const at = (router: ReturnType<typeof openLoggedIn>, path: string) =>
  waitFor(() => expect(router.state.location.pathname).toBe(path))
const openForm = async (path: string) => {
  const router = openLoggedIn(backend, path)
  await screen.findByLabelText('Title')
  return router
}
const type = async (field: string, text: string) => {
  await user.clear(screen.getByLabelText(field))
  await user.type(screen.getByLabelText(field), text)
}
const fillNew = async () => {
  const router = await openForm('/badges/new')
  await type('Title', 'Two Weeks')
  await type('Goal', '14')
  await type('Goal in words', 'Two weeks in a row.')
  return router
}

test('the list: a small number of users is never said', async () => {
  openLoggedIn(backend, '/badges')
  expect(await screen.findByText(/^3 badges\./)).toBeVisible()
  expect(screen.getAllByRole('row').slice(1).map((row) => row.textContent)).toEqual([
    'Badge 1Complete your routine 3 days in a row.Streak3 days0ActiveEdit',
    'Badge 2Complete your routine 3 days in a row.Streak3 daysFewer than 5ActiveEdit',
    'Badge 3Complete your routine 3 days in a row.Scans109OffEdit',
  ])
  expect(document.querySelector('td img')).toHaveAttribute('src', 'https://x.y/two.png')
})

test('the preview follows the form', async () => {
  await fillNew()
  expect(preview().getAllByText('Two Weeks')).toHaveLength(3)
  expect(preview().getByText('7 of 14 days')).toBeVisible()
  // grey until it is earned
  expect([...document.querySelectorAll('.badge-preview .badge-circle')].map((c) => c.getAttribute('data-earned')))
    .toEqual(['false', 'true', 'true'])
  expect(preview().getByText('You completed your routine 14 days in a row.')).toBeVisible()
  await user.click(screen.getByRole('combobox', { name: 'Earned by' }))
  await user.click(await screen.findByRole('option', { name: 'Steps ticked' }))
  expect(preview().getByText("You've ticked 14 routine steps.")).toBeVisible()
  expect(pictures()).toEqual([])
  expect(document.querySelectorAll('.badge-preview svg')).toHaveLength(3)
  await user.upload(fileInput(), picture)
  await waitFor(() => expect(pictures()).toHaveLength(3))
  // blob: would be refused by the site's security rules
  expect(pictures().every((src) => src?.startsWith('data:image/png'))).toBe(true)
  await click('Remove the picture')
  expect(pictures()).toEqual([])
})

test('the preview says what the server says', () => {
  const kinds: GoalKind[] = ['streak_days', 'scans_completed', 'routine_adherence']
  for (const kind of kinds) {
    const own = server.slice(server.indexOf(`case "${kind}"`)).split('case "')[1]
    expect(own).toContain(`"${earnedText(kind, 1)}"`)
    expect(own).toContain(`"${earnedText(kind, 77).replace('77', '{n}')}"`)
  }
  expect([goalText('streak_days', 1), goalText('scans_completed', 2), goalText('routine_adherence', 20)])
    .toEqual(['1 day', '2 scans', '20 logs'])
})

test('a new badge: every field is checked, then it opens its own page', async () => {
  const router = await openForm('/badges/new')
  await click('Add badge')
  for (const text of ['Write the title', 'Write a number from 1 to 1000', 'Write the goal in words']) {
    expect(screen.getByText(text)).toBeVisible()
  }
  await waitFor(() => expect(screen.getByLabelText('Title')).toHaveFocus())
  expect(bodies('POST /admin/badges')).toEqual([])
  await type('Title', ' Two Weeks ')
  for (const goal of ['0', '1001']) {
    await type('Goal', goal)
    await click('Add badge')
    expect(screen.getByText('Write a number from 1 to 1000')).toBeVisible()
  }
  await type('Goal', '14')
  await type('Goal in words', 'Two weeks in a row.')
  await click('Add badge')
  await at(router, '/badges/9')
  expect(await screen.findByText('Badge added')).toBeVisible()
  expect(bodies('POST /admin/badges')).toEqual([{
    title: 'Two Weeks', criteria_type: 'streak_days', criteria_value: 14,
    description: 'Two weeks in a row.',
  }])
  expect(backend.sent.some((sent) => sent.method === 'PUT')).toBe(false)
})

const PUT = 'PUT /admin/badges/9/picture'

test('a new badge and its picture are saved together', async () => {
  backend.onPrivate(PUT, () => set(9, { icon_url: 'https://x.y/nine.png' }))
  const router = await fillNew()
  await user.upload(fileInput(), picture)
  expect(await screen.findByText('fire.png')).toBeVisible()
  expect(backend.calls(PUT)).toEqual([])
  await click('Add badge')
  await at(router, '/badges/9')
  expect(bodies(PUT)).toEqual([picture])
  expect(await screen.findByText('Badge added')).toBeVisible()
  expect(pictures()).toEqual(Array(3).fill('https://x.y/nine.png'))
})

test('the picture is refused: the badge is kept, said so, and never sent twice', async () => {
  backend.onPrivate(PUT, () => refuse(422, 'picture_refused', 'The picture has too many pixels'))
  const router = await fillNew()
  await user.upload(fileInput(), picture)
  await click('Add badge')
  await at(router, '/badges/9')
  expect(await screen.findByText('Badge added, but its picture was not saved')).toBeVisible()
  expect(screen.getByText(/too many pixels/)).toBeVisible()
  expect(bodies('POST /admin/badges')).toHaveLength(1)
})

test('a refused badge stays on the page', async () => {
  backend.onPrivate('POST /admin/badges', () => refuse(409, 'badge_exists', 'This title is taken'))
  await fillNew()
  await click('Add badge')
  expect(await screen.findByText('This title is taken')).toBeVisible()
  expect(screen.getByLabelText('Title')).toHaveValue('Two Weeks')
})

test('a server that stops while saving never wipes the form', async () => {
  await openForm('/badges/1')
  await type('Title', 'Three Days')
  backend.off = true
  await click('Save')
  expect(await screen.findByText('The server is off')).toBeVisible()
  await waitFor(() => expect(screen.getByRole('button', { name: 'Save' })).toBeEnabled())
  expect(screen.getByLabelText('Title')).toHaveValue('Three Days')
})

test('once somebody has it, only the words can change', async () => {
  backend.onPrivate('PATCH /admin/badges/2', (sent) => set(2, sent.body))
  const router = await openForm('/badges/2')
  expect(screen.getByText('The goal no longer changes')).toBeVisible()
  expect(screen.getByLabelText('Goal')).toBeDisabled()
  expect(screen.getByRole('combobox', { name: 'Earned by' })).toBeDisabled()
  await type('Title', 'Three Days')
  await click('Save')
  await at(router, '/badges')
  expect(bodies('PATCH /admin/badges/2')).toEqual([{ title: 'Three Days' }])
})

test('nobody has it: the goal can change', async () => {
  backend.onPrivate('PATCH /admin/badges/1', (sent) => set(1, sent.body))
  const router = await openForm('/badges/1')
  expect(screen.queryByText('The goal no longer changes')).toBeNull()
  await type('Goal', '5')
  await click('Save')
  await at(router, '/badges')
  expect(bodies('PATCH /admin/badges/1')).toEqual([{ criteria_value: 5 }])
})

test('the picture of a badge: changed at once, then back to the icon', async () => {
  backend.onPrivate('PUT /admin/badges/2/picture', () => set(2, { icon_url: 'https://x.y/new.png' }))
  backend.onPrivate('DELETE /admin/badges/2/picture', () => set(2, { icon_url: null }))
  await openForm('/badges/2')
  expect(screen.getByText(/The app shows its own icon until its next update/)).toBeVisible()
  await user.type(screen.getByLabelText('Title'), '!')
  await user.upload(fileInput(), picture)
  expect(await screen.findByText('Picture saved')).toBeVisible()
  expect(bodies('PUT /admin/badges/2/picture')).toEqual([picture])
  expect(pictures()).toEqual(Array(3).fill('https://x.y/new.png'))
  await click('Use the app’s icon')
  expect(await screen.findByText('Picture removed')).toBeVisible()
  expect(pictures()).toEqual([])
  expect(screen.queryByRole('button', { name: 'Use the app’s icon' })).toBeNull()
  expect(screen.getByLabelText('Title')).toHaveValue('Badge 2!') // what was typed stays
})

test('a file that cannot be used is not even sent', async () => {
  await openForm('/badges/2')
  await user.setup({ applyAccept: false })
    .upload(fileInput(), new File(['x'], 'a.gif', { type: 'image/gif' }))
  expect(await screen.findByText('Choose a JPEG or PNG picture.')).toBeVisible()
  expect(backend.sent.some((sent) => sent.method === 'PUT')).toBe(false)
})

test('switch off is asked first; switch on is not', async () => {
  const PATCH = 'PATCH /admin/badges/2'
  backend.onPrivate(PATCH, (sent) => set(2, sent.body))
  await openForm('/badges/2')
  expect(screen.getByText('Fewer than 5 users have it')).toBeVisible()
  await click('Switch off')
  const asked = within(await screen.findByRole('dialog'))
  expect(asked.getByText(/Users who have it keep it/)).toBeVisible()
  expect(bodies(PATCH)).toEqual([])
  await user.click(asked.getByRole('button', { name: 'Switch it off' }))
  await user.click(await screen.findByRole('button', { name: 'Switch on' }))
  await waitFor(() => expect(bodies(PATCH)).toEqual([{ is_active: false }, { is_active: true }]))
})

test('unsaved changes are asked about', async () => {
  await openForm('/badges/new')
  await user.upload(fileInput(), picture) // a picture alone is enough
  await user.click(screen.getByRole('link', { name: 'Back to the badges' }))
  expect(await screen.findByText('Your changes to this badge are not saved.')).toBeVisible()
})

test('a badge that does not exist', async () => {
  openLoggedIn(backend, '/badges/77')
  expect(await screen.findByRole('heading', { name: 'Badge not found' })).toBeVisible()
})
