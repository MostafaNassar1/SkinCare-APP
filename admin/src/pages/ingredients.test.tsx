import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { Ingredient, SafetyImpact } from '../api/types'
import { FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

const base: Ingredient = {
  id: 1, name: 'Niacinamide', description: 'Calms the skin.', kind: 'active',
  avoid_during_pregnancy: false, products: 11, protected: false,
}
let backend: FakeBackend
let items: Ingredient[]
/** What the server answers to a changed flag without `confirm`; null = nobody is affected. */
let impact: SafetyImpact | null

beforeEach(() => {
  backend = new FakeBackend()
  impact = null
  items = [
    base,
    { ...base, id: 2, name: 'Retinol', avoid_during_pregnancy: true, products: 3 },
    { ...base, id: 3, name: 'Fragrance (Parfum)', kind: 'allergen', protected: true },
  ]
  backend.onPrivate('GET /admin/ingredients', () => Response.json(items))
  for (const { id } of items) {
    backend.onPrivate(`PATCH /admin/ingredients/${id}`, (sent) => {
      const { confirm, ...changes } = sent.body
      if (impact && !confirm) {
        return refuse(409, 'confirmation_needed', 'This change affects saved routines', impact)
      }
      items = items.map((item) => (item.id === id ? { ...item, ...changes } : item))
      return Response.json({ ingredient: items.find((item) => item.id === id), impact })
    })
  }
})

const PATCH = 'PATCH /admin/ingredients/1'
const dialog = async () => within(await screen.findByRole('dialog'))
const edit = async (name: string) => {
  await user.click(await screen.findByRole('button', { name: `Edit ${name}` }))
  return dialog()
}
const closed = () => waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
const row = async (name: string) =>
  within((await screen.findByRole('cell', { name })).closest('tr')!)
const names = () => screen.getAllByRole('row').slice(1)
  .map((line) => within(line).getAllByRole('cell')[0].textContent)
const flag = 'Avoid during pregnancy and breastfeeding'

test('the list says "Not flagged", never "safe"', async () => {
  openLoggedIn(backend, '/ingredients')
  expect((await row('Retinol')).getByText('Avoid')).toBeVisible()
  expect((await row('Niacinamide')).getByText('Not flagged')).toBeVisible()
  expect((await row('Niacinamide')).getByText('11')).toBeVisible()
  expect(screen.getByText(/It does not say an ingredient is safe/)).toBeVisible()
})

test('search and filters', async () => {
  openLoggedIn(backend, '/ingredients')
  await user.type(await screen.findByLabelText('Search an ingredient'), ' RETI')
  expect(names()).toEqual(['Retinol'])
  await user.clear(screen.getByLabelText('Search an ingredient'))
  await user.click(screen.getByRole('combobox', { name: 'Kind' }))
  await user.click(await screen.findByRole('option', { name: 'Allergen' }))
  expect(names()).toEqual(['Fragrance (Parfum)'])
  await user.click(screen.getByRole('combobox', { name: 'In pregnancy' }))
  await user.click(await screen.findByRole('option', { name: 'Avoid' }))
  expect(screen.getByText('Nothing found')).toBeVisible()
})

test('ten on a page; a search starts at the first page again', async () => {
  items = Array.from({ length: 23 }, (_, i) => ({ ...base, id: i + 1, name: `Item ${i + 1}` }))
  openLoggedIn(backend, '/ingredients')
  expect(await screen.findByText('Showing 1 to 10 of 23')).toBeVisible()
  await user.click(screen.getByRole('button', { name: 'Next page' }))
  await user.click(screen.getByRole('button', { name: 'Next page' }))
  expect(names()).toEqual(['Item 21', 'Item 22', 'Item 23'])
  expect(screen.queryByRole('button', { name: 'Next page' })).toBeNull()

  await user.type(screen.getByLabelText('Search an ingredient'), 'Item 1')
  expect(screen.getByText('Showing 1 to 10 of 11')).toBeVisible()
})

test('add an ingredient', async () => {
  backend.onPrivate('POST /admin/ingredients', (sent) => {
    items = [...items, { ...base, ...sent.body, id: 9, products: 0 }]
    return Response.json(items.at(-1), { status: 201 })
  })
  openLoggedIn(backend, '/ingredients')
  await user.click(await screen.findByRole('button', { name: 'Add ingredient' }))
  const form = await dialog()
  await user.click(form.getByRole('button', { name: 'Add ingredient' }))
  expect(form.getByText('Write a name')).toBeVisible()
  await user.type(form.getByLabelText('Name'), ' Kojic Acid ')
  await user.click(form.getByRole('button', { name: 'Add ingredient' }))

  await closed()
  expect((await row('Kojic Acid')).getByText('0')).toBeVisible()
  expect(backend.calls('POST /admin/ingredients').map((c) => c.body)).toEqual([
    { name: 'Kojic Acid', kind: 'active' },
  ])
})

test('only what changed is sent, and nothing when nothing changed', async () => {
  openLoggedIn(backend, '/ingredients')
  await user.click((await edit('Niacinamide')).getByRole('button', { name: 'Save' }))
  await closed()
  expect(backend.calls(PATCH)).toHaveLength(0)

  const form = await edit('Niacinamide')
  await user.clear(form.getByLabelText('Description'))
  await user.click(form.getByRole('button', { name: 'Save' }))
  await closed()
  expect(backend.calls(PATCH)[0].body).toEqual({ description: null })
})

test('a flag: the number first, saved only after "Save and pause"', async () => {
  impact = { effect: 'pause', users: 7, steps: 9, products: 11 }
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Niacinamide')
  await user.click(form.getByLabelText(flag))
  await user.click(form.getByRole('button', { name: 'Save' }))

  expect(await form.findByText('This change affects 7 routines')).toBeVisible()
  expect(form.getByRole('alert')).toHaveTextContent('7 users who said they are pregnant')
  expect(form.getByRole('button', { name: 'Go back' })).toHaveFocus()
  expect(items[0].avoid_during_pregnancy).toBe(false)

  await user.click(form.getByRole('button', { name: 'Go back' }))
  expect(form.getByLabelText(flag)).toBeChecked() // what was typed is still there
  await user.click(form.getByRole('button', { name: 'Save' }))
  await user.click(await form.findByRole('button', { name: 'Save and pause 9 steps' }))

  await closed()
  expect((await row('Niacinamide')).getByText('Avoid')).toBeVisible()
  expect(backend.calls(PATCH).map((c) => c.body)).toEqual([
    { avoid_during_pregnancy: true }, { avoid_during_pregnancy: true },
    { avoid_during_pregnancy: true, confirm: true },
  ])
})

test('a small group is never a number', async () => {
  impact = { effect: 'pause', users: null, steps: null, products: 1 }
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Niacinamide')
  await user.click(form.getByLabelText(flag))
  await user.click(form.getByRole('button', { name: 'Save' }))

  expect(await form.findByText('This change affects fewer than 5 routines')).toBeVisible()
  expect(form.getByRole('button', { name: 'Save and pause the steps' })).toBeVisible()
  expect(form.queryByText(/null/)).toBeNull()
})

test('the server stops between the question and the answer: the form comes back', async () => {
  impact = { effect: 'pause', users: 7, steps: 9, products: 11 }
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Niacinamide')
  await user.click(form.getByLabelText(flag))
  await user.click(form.getByRole('button', { name: 'Save' }))
  const confirm = await form.findByRole('button', { name: 'Save and pause 9 steps' })
  backend.off = true
  await user.click(confirm)

  expect(await form.findByText('The server is off')).toBeVisible()
  expect(form.getByLabelText(flag)).toBeChecked()
})

test('a super admin removes a warning, and is told what it means', async () => {
  impact = { effect: 'resume', users: 6, steps: 1, products: 3 }
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Retinol')
  expect(form.queryByRole('alert')).toBeNull()
  await user.click(form.getByLabelText(flag))
  expect(form.getByRole('alert')).toHaveTextContent('You are removing a safety warning')
  await user.click(form.getByRole('button', { name: 'Save' }))

  await user.click(await form.findByRole('button', { name: 'Save and bring back 1 step' }))
  await closed()
  expect((await row('Retinol')).getByText('Not flagged')).toBeVisible()
})

test('a moderator can add a warning but not remove or delete one', async () => {
  backend.admin = moderator
  openLoggedIn(backend, '/ingredients')
  const flagged = await edit('Retinol')
  expect(flagged.getByLabelText(flag)).toBeDisabled()
  expect(flagged.getByText('Only a super admin can remove this warning.')).toBeVisible()
  expect(flagged.queryByRole('button', { name: 'Delete ingredient' })).toBeNull()
  await user.click(flagged.getByRole('button', { name: 'Cancel' }))
  await closed()

  expect((await edit('Niacinamide')).getByLabelText(flag)).toBeEnabled()
})

test('a protected name cannot be changed or deleted', async () => {
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Fragrance (Parfum)')
  expect(form.getByLabelText('Name')).toHaveAttribute('readonly')
  expect(form.queryByRole('button', { name: 'Delete ingredient' })).toBeNull()
})

test('deleting asks first; one in use is refused with the reason', async () => {
  let used = true
  backend.onPrivate('DELETE /admin/ingredients/1', () => {
    if (used) return refuse(409, 'ingredient_in_use', '“Niacinamide” is used by a product')
    items = items.slice(1)
    return new Response(null, { status: 204 })
  })
  openLoggedIn(backend, '/ingredients')
  const form = await edit('Niacinamide')
  await user.click(form.getByRole('button', { name: 'Delete ingredient' }))
  expect(backend.calls('DELETE /admin/ingredients/1')).toHaveLength(0)
  await user.click(form.getByRole('button', { name: 'Delete ingredient' }))
  expect(await form.findByText('“Niacinamide” is used by a product')).toBeVisible()

  used = false
  await user.click(form.getByRole('button', { name: 'Delete ingredient' }))
  await closed()
  await waitFor(() => expect(names()).toEqual(['Retinol', 'Fragrance (Parfum)']))
})

test('the server is off', async () => {
  backend.on('GET /admin/ingredients', () => Promise.reject(new TypeError('Failed to fetch')))
  openLoggedIn(backend, '/ingredients')
  expect(await screen.findByText('The server is off')).toBeVisible()
})
