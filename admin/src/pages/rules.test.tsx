import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { Rule, RuleProduct } from '../api/types'
import { FakeBackend, moderator, openLoggedIn, refuse } from '../test/backend'
import { user } from '../test/user'

const product = (id: number, name: string, step_category = 'treat', is_active = true) => ({
  id, brand: 'Example Brand', name, step_category, directions: 'x', inci_list: 'x', ingredients: [],
  suitable_for_sensitive: true, source_url: 'https://example.com', checked_on: '2026-10-28',
  image_url: null, is_active, rules: 1,
})
const catalogue = [
  product(1, 'Night Gel'), product(2, 'Day Serum'), product(3, 'New Serum'),
  product(4, 'Soft Wash', 'cleanse'), product(5, 'Old Serum', 'treat', false),
  product(6, 'Sun Milk', 'protect'),
]
const offered = (...ids: number[]): RuleProduct[] => ids.map((id) => {
  const { brand, name, image_url, is_active } = catalogue[id - 1]
  return { id, brand, name, image_url, is_active }
})
const rule: Rule = {
  id: 7, concern: { id: 1, name: 'Wrinkles' }, step_category: 'treat',
  step_title: 'Firming Serum', product_type: 'Peptide serum', description: 'Firms the skin.',
  time_of_day: 'evening', min_severity: 'mild', skin_type: null, days: ['mon', 'wed', 'fri'],
  priority: 15, is_active: true, products: offered(1, 2), problems: [],
}
const everyDay: Rule['days'] = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']
const PATCH = 'PATCH /admin/rules/7'
let backend: FakeBackend
let rules: Rule[]

beforeEach(() => {
  backend = new FakeBackend()
  rules = [
    { ...rule, id: 1, concern: null, step_category: 'cleanse', step_title: 'Cleanse',
      product_type: 'Gentle cleanser', time_of_day: 'both', days: everyDay, priority: 0,
      products: offered(4) },
    rule,
    { ...rule, id: 8, concern: { id: 2, name: 'Dryness' }, step_title: 'Night Repair',
      skin_type: 'dry', min_severity: 'moderate', is_active: false, products: [] },
  ]
  backend.onPrivate('GET /admin/rules', () => Response.json(rules))
  backend.onPrivate('GET /admin/products', () => Response.json(catalogue))
  backend.on('GET /skin-concerns', () => Response.json(
    [{ id: 1, display_name: 'Wrinkles' }, { id: 2, display_name: 'Dryness' }],
  ))
  for (const id of [1, 7, 8]) {
    backend.onPrivate(`PATCH /admin/rules/${id}`, () => Response.json(rules[0]))
  }
  backend.onPrivate('POST /admin/rules', () => Response.json(rule, { status: 201 }))
})

const row = (name: string) =>
  within(screen.getByRole('link', { name }).closest('tr')!)
const links = () => within(screen.getByRole('table')).getAllByRole('link')
  .map((link) => link.getAttribute('aria-label'))
const choose = async (box: string, option: string) => {
  await user.click(screen.getByRole('combobox', { name: box }))
  await user.click(await screen.findByRole('option', { name: option }))
}
const fill = async (field: string, text: string) => {
  await user.clear(screen.getByLabelText(field))
  await user.click(screen.getByLabelText(field))
  await user.paste(text)
}
const openRule = async (id = 7, heading = 'Edit rule') => {
  const router = openLoggedIn(backend, `/rules/${id}`)
  await screen.findByRole('heading', { name: heading })
  return router
}
const openNew = async () => {
  const router = openLoggedIn(backend, '/rules/new')
  await screen.findByRole('heading', { name: 'Add a rule' })
  return router
}
/** A list box is always "readonly" for the browser: only opening it shows whether it is locked. */
const expectLockedLists = async () => {
  for (const name of ['Skin type', 'Step', 'When', 'From level']) {
    await user.click(screen.getByRole('combobox', { name }))
    expect(screen.queryAllByRole('option')).toHaveLength(0)
  }
}
const press = (name: string) => user.click(screen.getByRole('button', { name }))
const bodies = (request: string) => backend.calls(request).map((call) => call.body)
const at = (router: ReturnType<typeof openLoggedIn>, path: string) =>
  waitFor(() => expect(router.state.location.pathname).toBe(path))
const ranked = () => screen.queryAllByRole('listitem')
  .filter((item) => item.closest('ol')).map((item) => item.textContent)

// ---------- The list ----------

test('the list says what each rule does', async () => {
  openLoggedIn(backend, '/rules')
  await screen.findByText('3 rules, 2 active. Each one turns a skin concern into a routine step.')
  const base = row('Edit Everyone: Cleanse')
  for (const text of ['Everyone', 'Morning + evening', 'Mild', 'Every day', '1', 'Active']) {
    expect(base.getByText(text)).toBeVisible()
  }
  expect(row('Edit Wrinkles: Firming Serum').getByText('Mon, Wed, Fri')).toBeVisible()
  const off = row('Edit Dryness: Night Repair')
  for (const text of ['Dry skin', 'Moderate', '0', 'Off']) expect(off.getByText(text)).toBeVisible()
  expect(screen.getByRole('link', { name: 'Add rule' })).toHaveAttribute('href', '/rules/new')
})

test('search and filters', async () => {
  openLoggedIn(backend, '/rules')
  await user.type(await screen.findByLabelText('Search a step'), 'SERUM')
  expect(links()).toHaveLength(2) // the title, or the kind of product
  await user.clear(screen.getByLabelText('Search a step'))
  await choose('Concern', 'Everyone')
  expect(links()).toEqual(['Edit Everyone: Cleanse'])
  await choose('Concern', 'Dryness')
  expect(links()).toEqual(['Edit Dryness: Night Repair'])
  await choose('Concern', 'All concerns')
  await choose('Step', 'Treat')
  expect(links()).toHaveLength(2)
})

test('a rule whose product broke a limit stands out, with the reason', async () => {
  rules[1] = { ...rule, problems: ['“Example Brand Night Gel” contains a retinoid'] }
  const router = openLoggedIn(backend, '/rules')
  await screen.findByRole('table')
  expect(row('Edit Wrinkles: Firming Serum').getByText('Needs attention')).toBeVisible()
  await user.click(screen.getByRole('link', { name: 'Edit Wrinkles: Firming Serum' }))
  await at(router, '/rules/7')
  expect(await screen.findByRole('alert')).toHaveTextContent(/contains a retinoid\./)
})

// ---------- Who may ----------

test('a moderator reads everything and changes nothing', async () => {
  backend.admin = { ...moderator }
  const router = openLoggedIn(backend, '/rules')
  await screen.findByRole('table')
  expect(screen.queryByRole('link', { name: 'Add rule' })).toBeNull()
  await user.click(screen.getByRole('link', { name: 'View Wrinkles: Firming Serum' }))
  await screen.findByRole('heading', { name: 'Rule' })
  expect(screen.getByText('Only a super admin can change rules.')).toBeVisible()
  for (const name of ['Title', 'Kind of product', 'Short explanation', 'Priority']) {
    expect(screen.getByLabelText(name)).toHaveAttribute('readonly')
  }
  await expectLockedLists()
  expect(screen.getByRole('switch', { name: /^Active/ })).toBeDisabled()
  expect(screen.getByRole('button', { name: 'Mon' })).toBeDisabled()
  expect(ranked()).toHaveLength(2)
  for (const name of [/^Save/, /^Remove/, /^Move/]) {
    expect(screen.queryByRole('button', { name })).toBeNull()
  }
  expect(screen.queryByLabelText('Add a product')).toBeNull()

  await router.navigate('/rules/new')
  expect(await screen.findByRole('heading', { name: 'For super admins only' })).toBeVisible()
})

// ---------- Edit ----------

test('only what changed is sent', async () => {
  const router = await openRule()
  await fill('Title', '  Peptide Care ')
  await fill('Short explanation', ' ')
  await fill('Priority', '20')
  await choose('Skin type', 'Oily')
  await press('Wed')
  await press('Save')
  await at(router, '/rules')
  expect(bodies(PATCH)).toEqual([{
    step_title: 'Peptide Care', description: null, priority: 20, skin_type: 'oily',
    days: ['mon', 'fri'],
  }])
})

test('nothing changed: nothing is sent', async () => {
  const router = await openRule()
  await press('Mon')
  await press('Mon') // back to what it was, in weekday order
  await press('Save')
  await at(router, '/rules')
  expect(bodies(PATCH)).toEqual([])
})

test('the order of the products is the order users see', async () => {
  const router = await openRule()
  const up = (name: string) => screen.getByRole('button', { name: `Move Example Brand ${name} up` })
  const down = (name: string) =>
    screen.getByRole('button', { name: `Move Example Brand ${name} down` })
  expect(up('Night Gel')).toBeDisabled()
  expect(down('Day Serum')).toBeDisabled()

  // only active products for this step that are not in the rule yet
  await user.click(screen.getByRole('combobox', { name: 'Add a product' }))
  expect(screen.getAllByRole('option').map((o) => o.textContent)).toEqual(['Example Brand New Serum'])
  await user.type(screen.getByRole('combobox', { name: 'Add a product' }), 'new')
  await user.click(screen.getByRole('option', { name: 'Example Brand New Serum' }))
  expect(screen.getByRole('combobox', { name: 'Add a product' })).toHaveValue('')

  await user.click(up('New Serum'))
  expect(up('New Serum')).toHaveFocus() // so it can be pressed again
  expect(screen.getByText('New Serum is now number 2')).toBeInTheDocument()
  await user.click(up('New Serum'))
  expect(down('New Serum')).toHaveFocus() // "up" is off now
  await press('Remove Example Brand Night Gel')
  expect(ranked().map((text) => text?.slice(0, 5))).toEqual(['1New ', '2Day '])
  await press('Save')
  await at(router, '/rules')
  expect(bodies(PATCH)).toEqual([{ products: [3, 2] }])
})

test('a retired product in a rule says so', async () => {
  rules[1] = { ...rule, products: offered(1, 5) }
  await openRule()
  expect(ranked()[0]).not.toContain('Retired')
  expect(ranked()[1]).toContain('Retired: not offered')
})

test('switching a rule off says what happens', async () => {
  const router = await openRule()
  await user.click(screen.getByRole('switch', { name: /^Active/ }))
  expect(screen.getByText(/the app does not use it. Saved routines keep/)).toBeVisible()
  await press('Save')
  await at(router, '/rules')
  expect(bodies(PATCH)).toEqual([{ is_active: false }])
})

test('a refused rule: every reason, and the form is kept', async () => {
  backend.onPrivate(PATCH, () => refuse(409, 'retinoid_too_often', 'First reason', {
    problems: ['First reason', 'Second reason'],
  }))
  const router = await openRule()
  await press('Tue')
  await press('Save')
  const said = await screen.findByRole('alert')
  expect(said).toHaveTextContent('Not saved')
  expect(said).toHaveTextContent('First reason.Second reason.')
  expect(screen.getByRole('button', { name: 'Tue' })).toHaveAttribute('aria-pressed', 'true')
  expect(router.state.location.pathname).toBe('/rules/7')

  backend.onPrivate(PATCH, () => refuse(409, 'rule_exists', 'There is already a rule'))
  await press('Save')
  expect(await screen.findByText('There is already a rule')).toBeVisible()
})

test('a server that stops while saving never wipes the form', async () => {
  await openRule()
  await fill('Title', 'Peptide Care')
  backend.off = true
  await press('Save')
  expect(await screen.findByText('The server is off')).toBeVisible()
  await waitFor(() => expect(screen.getByRole('button', { name: 'Save' })).toBeEnabled())
  expect(screen.getByLabelText('Title')).toHaveValue('Peptide Care')
})

test('a wrong form is not sent', async () => {
  await openRule()
  await fill('Title', ' ')
  for (const priority of ['0', '101']) {
    await fill('Priority', priority)
    await press('Save')
    expect(screen.getByText('Write a number from 1 to 100')).toBeVisible()
  }
  await waitFor(() => expect(screen.getByLabelText('Title')).toHaveFocus())
  for (const day of ['Mon', 'Wed', 'Fri']) await press(day)
  expect(screen.getByText('Choose at least one day')).toBeVisible()
  expect(screen.getByText('Write a title')).toBeVisible()
  expect(bodies(PATCH)).toEqual([])
})

test('a base step: only its products and texts', async () => {
  const router = await openRule(1)
  expect(screen.getByText(/base step that every routine needs/)).toBeVisible()
  await expectLockedLists()
  expect(screen.getByLabelText('For')).toHaveValue('Everyone')
  expect(screen.getByLabelText('Priority')).toHaveAttribute('readonly')
  expect(screen.getByRole('button', { name: 'Mon' })).toBeDisabled()
  expect(screen.getByRole('switch', { name: /^Active/ })).toBeDisabled()
  await fill('Kind of product', 'Mild cleanser')
  await press('Save')
  await at(router, '/rules')
  expect(bodies('PATCH /admin/rules/1')).toEqual([{ product_type: 'Mild cleanser' }])
})

test('leaving with unsaved changes asks first', async () => {
  const router = await openRule()
  await press('Remove Example Brand Night Gel')
  await user.click(screen.getByRole('link', { name: 'Back to the rules' }))
  await user.click(await screen.findByRole('button', { name: 'Stay' }))
  expect(ranked()).toHaveLength(1)
  await user.click(screen.getByRole('link', { name: 'Conflicts' }))
  await user.click(await screen.findByRole('button', { name: 'Leave' }))
  await at(router, '/conflicts')
})

test('a rule that does not exist', async () => {
  openLoggedIn(backend, '/rules/99')
  expect(await screen.findByRole('heading', { name: 'Rule not found' })).toBeVisible()
})

// ---------- Add ----------

test('a new rule', async () => {
  const router = await openNew()
  await press('Add rule')
  expect(screen.getByText('Choose a concern')).toBeVisible()
  expect(screen.getByText('Write the kind of product')).toBeVisible()
  await choose('For', 'Dryness')
  await user.click(screen.getByRole('combobox', { name: 'From level' }))
  expect(screen.getAllByRole('option').map((o) => o.textContent)).toEqual(['Mild', 'Moderate'])
  await user.click(screen.getByRole('option', { name: 'Moderate' }))
  await fill('Title', 'Night Serum')
  await fill('Kind of product', 'Peptide serum')
  await choose('Add a product', 'Example Brand New Serum')
  await press('Add rule')
  await at(router, '/rules')
  expect(bodies('POST /admin/rules')).toEqual([{
    concern_id: 2, step_category: 'treat', step_title: 'Night Serum',
    product_type: 'Peptide serum', description: null, time_of_day: 'evening',
    min_severity: 'moderate', skin_type: null, days: everyDay, priority: 10, products: [3],
    is_active: true,
  }])
})

test('another step means other products, every day, and sunscreen in the morning', async () => {
  await openNew()
  await choose('Add a product', 'Example Brand New Serum')
  await press('Mon')
  await choose('Step', 'Protect')
  expect(ranked()).toHaveLength(0)
  expect(screen.getByRole('combobox', { name: 'When' })).toHaveValue('Morning')
  const monday = screen.getByRole('button', { name: 'Mon' })
  expect(monday).toHaveAttribute('aria-pressed', 'true')
  expect(monday).toBeDisabled()
  await user.click(screen.getByRole('combobox', { name: 'Add a product' }))
  expect(screen.getAllByRole('option').map((o) => o.textContent)).toEqual(['Example Brand Sun Milk'])
})
