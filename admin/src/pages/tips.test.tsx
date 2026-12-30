import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { WeatherTip } from '../api/types'
import { FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

const tip = (id: number, more: Partial<WeatherTip> = {}): WeatherTip => ({
  id, weather_condition: 'hot', skin_type: null, concern: null, tip_text: `Tip number ${id}.`,
  priority: 1, is_active: true, ...more,
})
let backend: FakeBackend
let tips: WeatherTip[]

beforeEach(() => {
  backend = new FakeBackend()
  backend.admin = moderator // weather tips are open to both roles
  tips = [
    tip(1, { skin_type: 'oily', priority: 2 }),
    tip(2, { concern: { id: 4, name: 'Redness' } }),
    tip(3, { weather_condition: 'high_uv', is_active: false }),
  ]
  backend.onPrivate('GET /admin/weather-tips', () => Response.json(tips))
  backend.on('GET /skin-concerns', () => Response.json([
    { id: 1, display_name: 'Acne' }, { id: 4, display_name: 'Redness' },
  ]))
})

const dialog = async () => within(await screen.findByRole('dialog'))
const closed = () => waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
const rows = () => screen.getAllByRole('row').slice(1).map((row) => row.textContent)
const choose = async (within_: Pick<typeof screen, 'getByRole'>, field: string, name: string) => {
  await user.click(within_.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name }))
}
const bodies = (request: string) => backend.calls(request).map((call) => call.body)

test('the list, the search and the filters', async () => {
  openLoggedIn(backend, '/weather-tips')
  expect(await screen.findByText('3 tips for the daily skin forecast.')).toBeVisible()
  expect(rows()).toEqual([
    'HotOilyTip number 1.2ActiveEdit', 'HotAnyFirst for rednessTip number 2.1ActiveEdit',
    'High UVAnyTip number 3.1OffEdit',
  ])
  await choose(screen, 'Weather', 'Hot')
  expect(rows()).toHaveLength(2)
  await choose(screen, 'Skin type', 'Any') // only the tips for any skin type
  expect(rows()).toEqual([expect.stringContaining('Tip number 2.')])
  await choose(screen, 'Weather', 'All weather')
  await user.type(screen.getByLabelText('Search the text'), ' NUMBER 3')
  expect(rows()).toEqual([expect.stringContaining('Tip number 3.')])
  expect(screen.getByRole('link', { name: 'Weather tips' })).toHaveAttribute('aria-current', 'page')
})

test('add a tip: checked first, then the list has it', async () => {
  backend.onPrivate('POST /admin/weather-tips', () => {
    tips = [...tips, tip(4)]
    return Response.json(tips[3], { status: 201 })
  })
  openLoggedIn(backend, '/weather-tips')
  await user.click(await screen.findByRole('button', { name: 'Add tip' }))
  const form = await dialog()
  await user.clear(form.getByLabelText('Priority'))
  await user.type(form.getByLabelText('Priority'), '11')
  await user.click(form.getByRole('button', { name: 'Add tip' }))
  for (const text of ['Choose the weather', 'Write the tip', 'Write a number from 1 to 10']) {
    expect(form.getByText(text)).toBeVisible()
  }
  expect(bodies('POST /admin/weather-tips')).toEqual([])

  await choose(form, 'Weather', 'Windy')
  await choose(form, 'Skin type', 'Dry')
  await choose(form, 'First for users with', 'Redness')
  await user.type(form.getByLabelText('Tip'), 'Cover your cheeks. ')
  await user.clear(form.getByLabelText('Priority'))
  await user.type(form.getByLabelText('Priority'), '3')
  await user.click(form.getByRole('button', { name: 'Add tip' }))
  await closed()
  expect(bodies('POST /admin/weather-tips')).toEqual([{
    weather_condition: 'windy', skin_type: 'dry', concern_id: 4, tip_text: 'Cover your cheeks.',
    priority: 3, is_active: true,
  }])
  expect(await screen.findByText('4 tips for the daily skin forecast.')).toBeVisible()
})

test('edit: only what changed is sent, and a refusal is explained', async () => {
  const PATCH = 'PATCH /admin/weather-tips/2'
  backend.onPrivate(PATCH, () => refuse(409, 'last_general_tip', 'Add another one first'))
  openLoggedIn(backend, '/weather-tips')
  await user.click(await screen.findByRole('button', { name: /^Edit Hot, Any/ }))
  let form = await dialog()
  await user.click(form.getByRole('button', { name: 'Save' })) // nothing changed
  await closed()
  expect(bodies(PATCH)).toEqual([])

  await user.click(screen.getByRole('button', { name: /^Edit Hot, Any/ }))
  form = await dialog()
  await user.click(form.getByRole('switch', { name: /^Active/ }))
  await user.click(form.getByRole('button', { name: 'Save' }))
  expect(await form.findByText('Add another one first')).toBeVisible()
  await user.click(form.getByRole('switch', { name: /^Active/ }))
  await choose(form, 'First for users with', 'No concern')
  await choose(form, 'Skin type', 'Dry')
  backend.onPrivate(PATCH, () => Response.json(tips[1]))
  await user.click(form.getByRole('button', { name: 'Save' }))
  await closed()
  expect(bodies(PATCH)).toEqual([{ is_active: false }, { concern_id: null, skin_type: 'dry' }])
})

test('a tip for one skin type can be opened to any', async () => {
  const PATCH = 'PATCH /admin/weather-tips/1'
  backend.onPrivate(PATCH, () => Response.json(tips[0]))
  openLoggedIn(backend, '/weather-tips')
  await user.click(await screen.findByRole('button', { name: /^Edit Hot, Oily/ }))
  const form = await dialog()
  await choose(form, 'Skin type', 'Any')
  await user.click(form.getByRole('button', { name: 'Save' }))
  await closed()
  expect(bodies(PATCH)).toEqual([{ skin_type: null }])
})
