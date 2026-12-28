import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { Conflict } from '../api/types'
import { FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

const ingredients = ['Glycolic Acid', 'Niacinamide', 'Retinol', 'Vitamin C']
  .map((name, i) => ({ id: i + 1, name }))
const pair = (id: number, a: number, b: number): Conflict => ({
  id, first: ingredients[a - 1], second: ingredients[b - 1], reason: 'Too strong together.',
})
let backend: FakeBackend
let conflicts: Conflict[]

beforeEach(() => {
  backend = new FakeBackend()
  backend.admin = moderator // conflicts are open to both roles
  conflicts = [pair(1, 1, 3), pair(2, 1, 4)]
  backend.onPrivate('GET /admin/ingredients', () => Response.json(ingredients))
  backend.onPrivate('GET /admin/conflicts', () => Response.json(conflicts))
})

const dialog = async () => within(await screen.findByRole('dialog'))
const closed = () => waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
const click = async (name: string) => user.click(await screen.findByRole('button', { name }))
const choose = async (form: Awaited<ReturnType<typeof dialog>>, field: string, name: string) => {
  await user.click(form.getByRole('combobox', { name: field }))
  await user.click(await screen.findByRole('option', { name }))
}

test('the list, and a search that looks at both sides', async () => {
  openLoggedIn(backend, '/conflicts')
  expect(await screen.findByText(/^2 pairs the app never puts/)).toBeVisible()
  await user.type(screen.getByLabelText('Search an ingredient'), 'retinol')
  expect(screen.getAllByRole('row')).toHaveLength(2) // the head and one pair
  expect(screen.getByRole('cell', { name: 'Glycolic Acid' })).toBeVisible()
})

test('add a pair: both different, with a reason', async () => {
  backend.onPrivate('POST /admin/conflicts', () => {
    conflicts = [...conflicts, pair(3, 2, 3)]
    return Response.json(conflicts[2], { status: 201 })
  })
  openLoggedIn(backend, '/conflicts')
  await click('Add conflict')
  const form = await dialog()
  expect(form.getByText(/the next time a user saves a routine/)).toBeVisible()
  await user.click(form.getByRole('button', { name: 'Add conflict' }))
  expect(form.getAllByText('Choose an ingredient')).toHaveLength(2)
  expect(form.getByText('Write the reason')).toBeVisible()

  await choose(form, 'Ingredient', 'Retinol')
  await user.click(form.getByRole('combobox', { name: 'Never with' }))
  expect(await screen.findByRole('option', { name: 'Niacinamide' })).toBeVisible()
  expect(screen.queryByRole('option', { name: 'Retinol' })).toBeNull()
  await user.click(screen.getByRole('option', { name: 'Niacinamide' }))
  await user.type(form.getByLabelText('Reason shown to users'), 'It can sting. ')
  await user.click(form.getByRole('button', { name: 'Add conflict' }))

  await closed()
  expect(await screen.findByRole('cell', { name: 'Niacinamide' })).toBeVisible()
  expect(backend.calls('POST /admin/conflicts').map((c) => c.body)).toEqual([
    { ingredient_ids: [3, 2], reason: 'It can sting.' },
  ])
})

test('a pair that exists is refused, and the form keeps what was typed', async () => {
  backend.onPrivate('POST /admin/conflicts', () =>
    refuse(409, 'conflict_exists', 'These two are already in conflict'))
  openLoggedIn(backend, '/conflicts')
  await click('Add conflict')
  const form = await dialog()
  await choose(form, 'Ingredient', 'Retinol')
  await choose(form, 'Never with', 'Glycolic Acid')
  await user.type(form.getByLabelText('Reason shown to users'), 'Again')
  await user.click(form.getByRole('button', { name: 'Add conflict' }))
  expect(await form.findByText('These two are already in conflict')).toBeVisible()
  expect(form.getByLabelText('Reason shown to users')).toHaveValue('Again')
})

test('change the reason', async () => {
  backend.onPrivate('PATCH /admin/conflicts/1', (sent) => {
    conflicts = [{ ...conflicts[0], reason: sent.body.reason }, conflicts[1]]
    return Response.json(conflicts[0])
  })
  openLoggedIn(backend, '/conflicts')
  await click('Edit Glycolic Acid + Retinol')
  const form = await dialog()
  await user.click(form.getByRole('button', { name: 'Save' }))
  await closed()
  expect(backend.calls('PATCH /admin/conflicts/1')).toHaveLength(0) // nothing changed

  await click('Edit Glycolic Acid + Retinol')
  const again = await dialog()
  await user.clear(again.getByLabelText('Reason shown to users'))
  await user.click(again.getByRole('button', { name: 'Save' }))
  expect(again.getByText('Write the reason')).toBeVisible()
  await user.type(again.getByLabelText('Reason shown to users'), 'New reason.')
  await user.click(again.getByRole('button', { name: 'Save' }))
  await closed()
  expect(await screen.findByRole('cell', { name: 'New reason.' })).toBeVisible()
})

test('removing asks first', async () => {
  backend.onPrivate('DELETE /admin/conflicts/1', () => {
    conflicts = conflicts.slice(1)
    return new Response(null, { status: 204 })
  })
  openLoggedIn(backend, '/conflicts')
  await click('Remove Glycolic Acid + Retinol')
  const form = await dialog()
  expect(backend.calls('DELETE /admin/conflicts/1')).toHaveLength(0)
  await user.click(form.getByRole('button', { name: 'Remove conflict' }))
  await closed()
  await waitFor(() => expect(screen.queryByRole('cell', { name: 'Retinol' })).toBeNull())
})
