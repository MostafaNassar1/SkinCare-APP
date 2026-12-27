import { render, screen } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { createMemoryRouter, RouterProvider } from 'react-router'
import { expect, test, vi } from 'vitest'
import { Providers } from '../Providers'
import { routes } from '../routes'

function open(path = '/') {
  render(
    <Providers>
      <RouterProvider router={createMemoryRouter(routes, { initialEntries: [path] })} />
    </Providers>,
  )
}

test('says the server is on', async () => {
  vi.stubGlobal('fetch', async () => Response.json({ status: 'ok', database: 'connected' }))
  open()

  expect(await screen.findByRole('heading', { name: 'The server is on' })).toBeVisible()
  expect(screen.getByText('Database: connected')).toBeVisible()
})

test('says the server is off, and "Try again" finds it once it is started', async () => {
  let started = false
  vi.stubGlobal('fetch', async () => {
    if (!started) throw new TypeError('Failed to fetch')
    return Response.json({ status: 'ok', database: 'connected' })
  })
  open()
  expect(await screen.findByRole('heading', { name: 'The server is off' })).toBeVisible()

  started = true
  await userEvent.click(screen.getByRole('button', { name: 'Try again' }))
  expect(await screen.findByRole('heading', { name: 'The server is on' })).toBeVisible()
})

test("shows the backend's own message when it answers with an error", async () => {
  vi.stubGlobal('fetch', async () =>
    Response.json(
      { error: { code: 'service_unavailable', message: 'Database unavailable' } },
      { status: 503 },
    ),
  )
  open()

  expect(await screen.findByText('Database unavailable')).toBeVisible()
  expect(screen.queryByText('The server is off')).toBeNull()
})

test('an unknown address offers the way back', async () => {
  open('/nothing-here')
  expect(await screen.findByRole('heading', { name: 'This page does not exist' })).toBeVisible()
  expect(screen.getByRole('link', { name: 'Go to the start page' })).toHaveAttribute('href', '/')
})
