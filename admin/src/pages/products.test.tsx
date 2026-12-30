import { screen, waitFor, within } from '@testing-library/react'
import { beforeEach, expect, test } from 'vitest'
import type { Product, SafetyImpact, Suggestion } from '../api/types'
import { today } from '../format'
import { FakeBackend, moderator, openLoggedIn, refuse, type Sent } from '../test/backend'
import { user } from '../test/user'

const gel: Product = {
  id: 1, brand: 'Example Brand', name: 'Night Gel', step_category: 'treat',
  directions: 'Use it in the evening.', inci_list: 'Aqua, Niacinamide',
  ingredients: [{ id: 1, name: 'Niacinamide', concentration: '10%' }],
  suitable_for_sensitive: false, source_url: 'https://example.com/gel', checked_on: '2026-10-28',
  image_url: null, is_active: true, rules: 2,
}
const ingredient = {
  description: null, kind: 'active', avoid_during_pregnancy: false, products: 1, protected: false,
}
const typed: Suggestion = {
  id: 4, name: 'Sample Labs Cream', step_category: 'moisturize', status: 'pending',
  sent_at: '2026-12-24T10:00:00Z', users: 3, product: null,
}
const PATCH = 'PATCH /admin/products/1'
let backend: FakeBackend
let items: Product[]
let suggestions: Suggestion[]
let impact: SafetyImpact | null

beforeEach(() => {
  backend = new FakeBackend()
  impact = null
  suggestions = [typed]
  items = [
    gel,
    { ...gel, id: 2, brand: 'Sample Labs', name: 'Soft Wash', step_category: 'cleanse',
      suitable_for_sensitive: true, rules: 0 },
    { ...gel, id: 3, name: 'Old Cream', step_category: 'moisturize', is_active: false, rules: 0 },
  ]
  backend.onPrivate('GET /admin/products', () => Response.json(items))
  backend.onPrivate('GET /admin/ingredients', () => Response.json(
    ['Niacinamide', 'Retinol', 'Lanolin'].map((name, i) => ({ ...ingredient, id: i + 1, name })),
  ))
  backend.onPrivate('GET /admin/suggestions', () => Response.json(suggestions))
  backend.onPrivate(PATCH, (sent) => {
    if (impact && !sent.body.confirm) {
      return refuse(409, 'confirmation_needed', 'This change affects saved routines', impact)
    }
    return Response.json({ product: items[0], impact })
  })
  backend.onPrivate('POST /admin/products', (sent) => {
    items = [...items, { ...gel, ...sent.body, id: 9, ingredients: [], rules: 0 }]
    suggestions = suggestions.map((item) =>
      (item.id === sent.body.suggestion_id ? { ...item, status: 'added' } : item))
    return Response.json(items.at(-1), { status: 201 })
  })
})

/** Pasted in one go: typing letter by letter is slow here, and nothing depends on it. */
const fill = async (field: HTMLElement, text: string) => {
  await user.click(field)
  await user.paste(text)
}
const names = () => screen.getAllByRole('row').slice(1)
  .map((line) => within(line).getByRole('link').getAttribute('aria-label'))
const row = (name: string) =>
  within(screen.getByRole('link', { name: `Edit ${name}` }).closest('tr')!)
const choose = async (box: string, option: string) => {
  await user.click(screen.getByRole('combobox', { name: box }))
  await user.click(await screen.findByRole('option', { name: option }))
}
const openGel = async (path = '/products/1') => {
  const router = openLoggedIn(backend, path)
  await screen.findByRole('heading', { name: 'Edit product' })
  return router
}
const save = () => user.click(screen.getByRole('button', { name: 'Save' }))
const bodies = (request: string) => backend.calls(request).map((call: Sent) => call.body)
const at = (router: ReturnType<typeof openLoggedIn>, path: string) =>
  waitFor(() => expect(router.state.location.pathname).toBe(path))

// ---------- The list ----------

test('the list shows active products, and says when nobody is offered one', async () => {
  openLoggedIn(backend, '/products')
  await screen.findByText('3 products, each checked on the brand’s official page.')
  expect(names()).toEqual(['Edit Example Brand Night Gel', 'Edit Sample Labs Soft Wash'])
  const first = row('Example Brand Night Gel')
  for (const text of ['Treat', 'Not offered', '2 rules', '28 Oct 2026', 'Active']) {
    expect(first.getByText(text)).toBeVisible()
  }
  expect(row('Sample Labs Soft Wash').getByText('No rule yet')).toBeVisible()
  expect(row('Sample Labs Soft Wash').getByText('Suitable')).toBeVisible()
})

test('search and filters', async () => {
  openLoggedIn(backend, '/products')
  await user.type(await screen.findByLabelText('Search a brand or product'), 'labs SOFT')
  expect(names()).toEqual(['Edit Sample Labs Soft Wash'])
  await user.clear(screen.getByLabelText('Search a brand or product'))
  await choose('Step', 'Treat')
  expect(names()).toEqual(['Edit Example Brand Night Gel'])
  await choose('Step', 'All steps')
  await choose('Status', 'Retired')
  expect(names()).toEqual(['Edit Example Brand Old Cream'])
  await choose('Status', 'Any status')
  expect(names()).toHaveLength(3)
})

// ---------- Edit ----------

test('only what changed is sent', async () => {
  const router = await openGel()
  await user.clear(screen.getByLabelText('Name'))
  await user.type(screen.getByLabelText('Name'), ' Day Gel ')
  await save()
  await at(router, '/products')
  expect(bodies(PATCH)).toEqual([{ name: 'Day Gel' }])
})

test('nothing changed: nothing is sent', async () => {
  const router = await openGel()
  await save()
  await at(router, '/products')
  expect(bodies(PATCH)).toEqual([])
})

test('ingredients are sent as the whole list', async () => {
  const router = await openGel()
  await user.type(screen.getByRole('combobox', { name: 'Add an ingredient' }), 'reti')
  await user.click(await screen.findByRole('option', { name: 'Retinol' }))
  expect(screen.getByRole('combobox', { name: 'Add an ingredient' })).toHaveValue('')
  await user.type(screen.getByLabelText('Concentration of Retinol'), '0.3%')
  // one that is in the list already is not offered again
  await user.click(screen.getByRole('combobox', { name: 'Add an ingredient' }))
  expect(screen.getAllByRole('option').map((o) => o.textContent)).toEqual(['Lanolin'])
  await user.keyboard('{Escape}')
  await save()
  await at(router, '/products')
  expect(bodies(PATCH)).toEqual([{
    ingredients: [{ id: 1, concentration: '10%' }, { id: 2, concentration: '0.3%' }],
  }])
})

test.each([
  ['pause', 7, 7, 'This change affects 7 routines', 'Save and pause 7 steps', /7 users have this/],
  ['resume', null, null, 'This change affects fewer than 5 routines',
    'Save and bring back the steps', /For fewer than 5 users this step is paused/],
  ['both', 6, 6, 'This change affects 6 routines', 'Save the change', /others it will come back/],
] as const)('the number comes before anything is saved (%s)', async (
  effect, users, steps, title, button, text,
) => {
  impact = { effect, users, steps, products: 1 }
  const router = await openGel()
  await choose('Add an ingredient', 'Retinol')
  await save()

  const dialog = within(await screen.findByRole('dialog'))
  expect(dialog.getByText(title)).toBeVisible()
  expect(dialog.getByRole('alert')).toHaveTextContent(text)
  expect(dialog.getByRole('button', { name: 'Go back' })).toHaveFocus()
  await user.click(dialog.getByRole('button', { name: 'Go back' }))
  await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
  expect(screen.getByLabelText('Concentration of Retinol')).toBeVisible() // the form is kept
  expect(screen.queryByText('This change affects saved routines')).toBeNull()

  await save()
  await user.click(await screen.findByRole('button', { name: button }))
  await at(router, '/products')
  expect(bodies(PATCH).map((body) => body.confirm)).toEqual([undefined, undefined, true])
})

test('a super admin is warned when removing a warning', async () => {
  await openGel()
  expect(screen.queryByRole('alert')).toBeNull()
  await user.click(screen.getByRole('button', { name: 'Remove Niacinamide' }))
  expect(screen.getByRole('alert')).toHaveTextContent(/must avoid Niacinamide\./)
  await user.click(screen.getByRole('switch', { name: /^Offer to sensitive skin/ }))
  expect(screen.getByRole('alert')).toHaveTextContent(/users with sensitive skin/)
})

test('a moderator can only make a product stricter', async () => {
  backend.admin = { ...moderator }
  await openGel()
  expect(screen.queryByRole('button', { name: 'Remove Niacinamide' })).toBeNull()
  expect(screen.getByRole('switch', { name: /^Offer to sensitive skin/ })).toBeDisabled()
  expect(screen.getByText('Only a super admin can turn this on.')).toBeVisible()
  // one added by mistake, not saved yet
  await choose('Add an ingredient', 'Lanolin')
  await user.click(screen.getByRole('button', { name: 'Remove Lanolin' }))
  expect(screen.queryByLabelText('Concentration of Lanolin')).toBeNull()
})

test('a moderator can turn the offer to sensitive skin off', async () => {
  backend.admin = { ...moderator }
  items[0] = { ...gel, suitable_for_sensitive: true }
  const router = await openGel()
  const offer = screen.getByRole('switch', { name: /^Offer to sensitive skin/ })
  await user.click(offer)
  await user.click(offer) // a misclick: can be undone before saving
  expect(offer).toBeChecked()
  await user.click(offer)
  await save()
  await at(router, '/products')
  expect(bodies(PATCH)).toEqual([{ suitable_for_sensitive: false }])
})

test('the server says no: the reason is shown and the form is kept', async () => {
  backend.onPrivate(PATCH, () => refuse(409, 'product_in_rule', 'A rule offers this product'))
  await openGel()
  await choose('Step', 'Cleanse')
  await save()
  expect(await screen.findByText('A rule offers this product')).toBeVisible()
  expect(screen.getByRole('combobox', { name: 'Step' })).toHaveValue('Cleanse')
})

test('the server stops while saving: nothing typed is lost', async () => {
  await openGel()
  await user.type(screen.getByLabelText('How to use it'), ' Rinse.')
  backend.off = true
  await save()
  expect(await screen.findByText('The server is off')).toBeVisible()
  await waitFor(() => expect(screen.getByRole('button', { name: 'Save' })).toBeEnabled())
  expect(screen.getByLabelText('How to use it')).toHaveValue('Use it in the evening. Rinse.')
})

test('leaving with unsaved changes asks first', async () => {
  const router = await openGel()
  await user.type(screen.getByLabelText('Name'), '!')
  await user.click(screen.getByRole('link', { name: 'Back to the products' }))
  await user.click(await screen.findByRole('button', { name: 'Stay' }))
  expect(screen.getByLabelText('Name')).toHaveValue('Night Gel!')
  await user.click(screen.getByRole('link', { name: 'Conflicts' }))
  await user.click(await screen.findByRole('button', { name: 'Leave' }))
  await at(router, '/conflicts')
})

test('logging out is never held back', async () => {
  const router = await openGel()
  await user.type(screen.getByLabelText('Name'), '!')
  await user.click(screen.getByRole('button', { name: 'Log out' }))
  await at(router, '/login')
})

test('a product that does not exist', async () => {
  openLoggedIn(backend, '/products/99')
  expect(await screen.findByRole('heading', { name: 'Product not found' })).toBeVisible()
})

// ---------- Retire, bring back, picture ----------

test('retire: asked first, and the reason when it is refused', async () => {
  backend.onPrivate(PATCH, () => refuse(409, 'last_product_of_rule', 'No product left to offer'))
  await openGel()
  await user.click(screen.getByRole('button', { name: 'Retire product' }))
  expect(bodies(PATCH)).toEqual([])
  await user.click(await screen.findByRole('button', { name: 'Retire' }))
  expect(await screen.findByText('No product left to offer')).toBeVisible()

  backend.onPrivate(PATCH, () => {
    items = items.map((item) => (item.id === 1 ? { ...item, is_active: false } : item))
    return Response.json({ product: items[0], impact: null })
  })
  await user.click(screen.getByRole('button', { name: 'Retire' }))
  expect(await screen.findByText('Retired')).toBeVisible()
  expect(bodies(PATCH)).toEqual([{ is_active: false }, { is_active: false }])
  await user.click(await screen.findByRole('button', { name: 'Bring back' }))
  await waitFor(() => expect(bodies(PATCH).at(-1)).toEqual({ is_active: true }))
})

const fileInput = () => document.querySelector<HTMLInputElement>('input[type=file]')!

test('a picture is saved as soon as it is chosen, and what was typed stays', async () => {
  backend.onPrivate('PUT /admin/products/1/picture', () => {
    items = items.map((item) => (item.id === 1 ? { ...item, image_url: 'https://x.y/new.jpg' } : item))
    return Response.json(items[0])
  })
  await openGel()
  await user.type(screen.getByLabelText('Name'), '!')
  const file = new File(['picture'], 'gel.png', { type: 'image/png' })
  await user.upload(fileInput(), file)
  expect(await screen.findByText('Picture saved')).toBeVisible()
  const [call] = backend.calls('PUT /admin/products/1/picture')
  expect(call.body).toBe(file) // the file itself, not JSON
  expect(call.type).toBe('image/png')
  expect(await screen.findByRole('button', { name: 'Change picture' })).toBeVisible()
  expect(document.querySelector('img[src="https://x.y/new.jpg"]')).not.toBeNull()
  expect(screen.getByLabelText('Name')).toHaveValue('Night Gel!')
})

test('a file that cannot be used is not even sent', async () => {
  await openGel()
  const big = new File(['x'], 'big.jpg', { type: 'image/jpeg' })
  Object.defineProperty(big, 'size', { value: 10 * 1024 * 1024 + 1 })
  await user.upload(fileInput(), big)
  expect(await screen.findByText('The picture is larger than 10 MB.')).toBeVisible()
  await user.setup({ applyAccept: false })
    .upload(fileInput(), new File(['x'], 'a.gif', { type: 'image/gif' }))
  expect(await screen.findByText('Choose a JPEG or PNG picture.')).toBeVisible()
  expect(backend.sent.some((sent) => sent.method === 'PUT')).toBe(false)
})

// ---------- Add ----------

test('a new product: every field is checked, then it opens its own page', async () => {
  const router = openLoggedIn(backend, '/products')
  await user.click(await screen.findByRole('link', { name: 'Add product' }))
  await screen.findByRole('heading', { name: 'Add a product' })
  await fill(screen.getByLabelText('Official page'), 'http://example.com')
  const add = () => user.click(screen.getByRole('button', { name: 'Add product' }))
  await add()
  for (const text of ['Write the brand', 'Write the name', 'Write how to use it',
    'Paste the list from the official page', 'Write a link that starts with https://']) {
    expect(screen.getByText(text)).toBeVisible()
  }
  await waitFor(() => expect(screen.getByLabelText('Brand')).toHaveFocus())
  expect(backend.calls('POST /admin/products')).toHaveLength(0)

  await fill(screen.getByLabelText('Brand'), 'New Brand')
  await fill(screen.getByLabelText('Name'), 'Clean Milk')
  await fill(screen.getByLabelText('How to use it'), 'Rinse.')
  await fill(screen.getByLabelText('Full ingredient list (INCI)'), 'Aqua')
  await user.clear(screen.getByLabelText('Official page'))
  await fill(screen.getByLabelText('Official page'), 'https://example.com/milk')
  await add()

  await at(router, '/products/9')
  expect(await screen.findByText('Product added')).toBeVisible()
  expect(screen.getByRole('button', { name: 'Add picture' })).toBeVisible()
  expect(bodies('POST /admin/products')).toEqual([{
    brand: 'New Brand', name: 'Clean Milk', step_category: 'cleanse', directions: 'Rinse.',
    inci_list: 'Aqua', ingredients: [], suitable_for_sensitive: false,
    source_url: 'https://example.com/milk', checked_on: today(),
  }])
})

const PICTURE = 'PUT /admin/products/9/picture'
const packshot = new File(['picture'], 'milk.png', { type: 'image/png' })
const fillNew = async () => {
  const router = openLoggedIn(backend, '/products/new')
  await fill(await screen.findByLabelText('Brand'), 'New Brand')
  await fill(screen.getByLabelText('Name'), 'Clean Milk')
  await fill(screen.getByLabelText('How to use it'), 'Rinse.')
  await fill(screen.getByLabelText('Full ingredient list (INCI)'), 'Aqua')
  await fill(screen.getByLabelText('Official page'), 'https://example.com/milk')
  return router
}
const addProduct = () => user.click(screen.getByRole('button', { name: 'Add product' }))

test('a new product and its picture are saved together', async () => {
  backend.onPrivate(PICTURE, async () => {
    await new Promise((done) => setTimeout(done, 100))
    items = items.map((item) => (item.id === 9 ? { ...item, image_url: 'https://x.y/milk.png' } : item))
    return Response.json(items.at(-1))
  })
  const router = await fillNew()
  await user.upload(fileInput(), packshot)
  expect(await screen.findByText('milk.png')).toBeVisible()
  // shown before anything is sent; blob: would be refused by the site's security rules
  await waitFor(() => expect(document.querySelector('img[src^="data:image/png"]')).not.toBeNull())
  expect(backend.sent.some((sent) => sent.method === 'PUT')).toBe(false)

  await addProduct()
  await at(router, '/products/9')
  expect(backend.calls('POST /admin/products')).toHaveLength(1)
  expect(backend.calls(PICTURE).map((call) => call.body)).toEqual([packshot])
  expect(await screen.findByText('Product added')).toBeVisible()
  expect(screen.queryByText(/no picture yet/)).toBeNull()
  expect(document.querySelector('img[src="https://x.y/milk.png"]')).not.toBeNull()
})

test('the picture is refused: the product is kept, said so, and never sent twice', async () => {
  backend.onPrivate(PICTURE, () => refuse(422, 'picture_refused', 'The picture has too many pixels'))
  const router = await fillNew()
  await user.upload(fileInput(), packshot)
  await addProduct()
  await at(router, '/products/9')
  expect(await screen.findByText('Product added, but its picture was not saved')).toBeVisible()
  expect(screen.getByText(/The picture has too many pixels/)).toBeVisible()
  expect(screen.getByRole('button', { name: 'Add picture' })).toBeVisible()
  expect(backend.calls('POST /admin/products')).toHaveLength(1)
})

test('the picture of a new product can be taken back, and a wrong file changes nothing', async () => {
  const router = await fillNew()
  await user.upload(fileInput(), packshot)
  await user.setup({ applyAccept: false })
    .upload(fileInput(), new File(['x'], 'a.gif', { type: 'image/gif' }))
  expect(await screen.findByText('Choose a JPEG or PNG picture.')).toBeVisible()
  expect(screen.getByText('milk.png')).toBeVisible()
  await user.click(screen.getByRole('button', { name: 'Remove the picture' }))
  expect(screen.queryByText('milk.png')).toBeNull()
  expect(document.querySelector('img[src^="data:"]')).toBeNull()
  for (const again of [1, 2]) { // twice in a row: a browser ignores the same file unless we reset
    await user.upload(fileInput(), packshot)
    expect(await screen.findByText('milk.png'), `time ${again}`).toBeVisible()
    await user.click(screen.getByRole('button', { name: 'Remove the picture' }))
  }
  await addProduct()
  await at(router, '/products/9')
  expect(await screen.findByText(/no picture yet/)).toBeVisible()
  expect(backend.sent.some((sent) => sent.method === 'PUT')).toBe(false)
})

test('a chosen picture alone is worth asking before leaving', async () => {
  openLoggedIn(backend, '/products/new')
  await screen.findByRole('heading', { name: 'Add a product' })
  await user.upload(fileInput(), packshot)
  await user.click(screen.getByRole('link', { name: 'Back to the products' }))
  expect(await screen.findByText('Leave without saving?')).toBeVisible()
})

// ---------- The review list ----------

test('the review list: waiting ones, how many asked, and the number in the menu', async () => {
  suggestions = [typed, { ...typed, id: 5, name: 'Sold Out Serum', status: 'rejected', users: 1 },
    { ...typed, id: 6, name: 'night gel', status: 'added', product: 'Example Brand Night Gel' }]
  openLoggedIn(backend, '/review-list')
  const line = within((await screen.findByRole('cell', { name: typed.name })).closest('tr')!)
  for (const text of ['Moisturize', '24 Dec 2026', '3 users']) expect(line.getByText(text)).toBeVisible()
  expect(screen.queryByText('Sold Out Serum')).toBeNull()
  expect(screen.getByRole('link', { name: 'Review list 1 waiting' })).toBeVisible()
  await choose('Status', 'Added (1)')
  expect(screen.getByText('Example Brand Night Gel')).toBeVisible()
  expect(screen.queryByRole('button', { name: /Reject|Put back/ })).toBeNull()
})

test('reject, and put back', async () => {
  backend.onPrivate('PATCH /admin/suggestions/4', (sent) => {
    suggestions = [{ ...typed, ...sent.body }]
    return Response.json(suggestions[0])
  })
  openLoggedIn(backend, '/review-list')
  await user.click(await screen.findByRole('button', { name: `Reject ${typed.name}` }))
  expect(await screen.findByText('Nothing found')).toBeVisible()
  expect(screen.getByRole('link', { name: 'Review list' })).toBeVisible() // no number any more
  await choose('Status', 'Rejected (1)')
  await user.click(screen.getByRole('button', { name: `Put back ${typed.name}` }))
  await waitFor(() => expect(bodies('PATCH /admin/suggestions/4')).toEqual([
    { status: 'rejected' }, { status: 'pending' },
  ]))
})

test('"Add to products" fills in the name and names the suggestion when it is saved', async () => {
  const router = openLoggedIn(backend, '/review-list')
  await user.click(await screen.findByRole('link', { name: `Add ${typed.name} to products` }))
  expect(await screen.findByLabelText('Name')).toHaveValue(typed.name)
  expect(screen.getByRole('combobox', { name: 'Step' })).toHaveValue('Moisturize')
  expect(screen.getByText(/3 users typed “Sample Labs Cream”/)).toBeVisible()

  // nothing typed yet: leaving does not ask
  await user.click(screen.getByRole('link', { name: 'Back to the review list' }))
  await at(router, '/review-list')
  await user.click(await screen.findByRole('link', { name: `Add ${typed.name} to products` }))

  await fill(await screen.findByLabelText('Brand'), 'Sample Labs')
  await fill(screen.getByLabelText('How to use it'), 'Apply.')
  await fill(screen.getByLabelText('Full ingredient list (INCI)'), 'Aqua')
  await fill(screen.getByLabelText('Official page'), 'https://example.com/cream')
  // the review list is read again first and already says "added": the form must wait for the rest
  backend.onPrivate('GET /admin/products', async () => {
    await new Promise((done) => setTimeout(done, 100))
    return Response.json(items)
  })
  await user.click(screen.getByRole('button', { name: 'Add product' }))
  await at(router, '/products/9')
  expect(bodies('POST /admin/products')[0].suggestion_id).toBe(4)
})

test('a suggestion that was already added cannot be added again', async () => {
  suggestions = [{ ...typed, status: 'added' }]
  openLoggedIn(backend, '/products/new?suggestion=4')
  expect(await screen.findByRole('heading', { name: 'Product not found' })).toBeVisible()
  expect(screen.getByRole('link', { name: 'Back to the review list' })).toBeVisible()
})
