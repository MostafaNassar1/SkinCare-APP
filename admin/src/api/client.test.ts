import { expect, test, vi } from 'vitest'
import { ApiError, apiGet, ServerOfflineError } from './client'

function answer(response: Response | Error) {
  const fake = vi.fn(async (_url: string, _init: RequestInit) => {
    if (response instanceof Error) throw response
    return response
  })
  vi.stubGlobal('fetch', fake)
  return fake
}

test('every request asks ngrok to skip its warning page', async () => {
  const fake = answer(Response.json({ status: 'ok' }))

  await expect(apiGet('/health')).resolves.toEqual({ status: 'ok' })
  const [url, init] = fake.mock.calls[0]
  expect(url).toBe('http://127.0.0.1:8000/health')
  expect(new Headers(init.headers).get('ngrok-skip-browser-warning')).toBeTruthy()
})

test("the backend's error keeps its code, message and request id", async () => {
  answer(
    Response.json(
      { error: { code: 'service_unavailable', message: 'Database unavailable' } },
      { status: 503, headers: { 'X-Request-ID': 'abc12345' } },
    ),
  )

  const error = await apiGet('/health').catch((e: unknown) => e)
  expect(error).toBeInstanceOf(ApiError)
  expect(error).toMatchObject({
    status: 503, code: 'service_unavailable', message: 'Database unavailable', requestId: 'abc12345',
  })
})

test.each([
  ['no answer', new TypeError('Failed to fetch')],
  ["ngrok's offline page", new Response('<html>ERR_NGROK_3200</html>', { status: 404 })],
  ["ngrok's warning page (status 200)", new Response('<html>You are about to visit</html>')],
  ['JSON that is not ours', Response.json({ hello: 1 }, { status: 502 })],
])('%s means the server is off', async (_name, response) => {
  answer(response)
  await expect(apiGet('/health')).rejects.toBeInstanceOf(ServerOfflineError)
})
