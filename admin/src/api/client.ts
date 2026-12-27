import { API_BASE_URL } from './config'

/** The backend answered with an error: `{"error": {"code", "message", "details"}}`. */
export class ApiError extends Error {
  readonly status: number
  readonly code: string
  readonly requestId: string | null

  constructor(status: number, code: string, message: string, requestId: string | null) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.code = code
    this.requestId = requestId
  }
}

/** Nobody answered, or what answered was not our backend (e.g. an ngrok page). */
export class ServerOfflineError extends Error {
  constructor() {
    super('The SkinCare server did not answer.')
    this.name = 'ServerOfflineError'
  }
}

const TIMEOUT_MS = 20_000

export async function apiGet<T>(path: string): Promise<T> {
  let response: Response
  let body: unknown
  try {
    response = await fetch(API_BASE_URL + path, {
      // Without this header ngrok answers a browser's GET with its warning page instead of our data
      headers: { 'ngrok-skip-browser-warning': '1' },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    })
    // Our backend always sends JSON; ngrok's own pages are HTML, so they fail here
    body = await response.json()
  } catch {
    // The browser does not say why a request failed (server off, no internet, refused by CORS)
    throw new ServerOfflineError()
  }
  if (response.ok) return body as T

  const error = (body as { error?: { code?: string; message?: string } } | null)?.error
  if (!error?.code) throw new ServerOfflineError()
  throw new ApiError(
    response.status,
    error.code,
    error.message ?? 'Something went wrong.',
    response.headers.get('X-Request-ID'),
  )
}
