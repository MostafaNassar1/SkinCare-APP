import { API_BASE_URL } from './config'

/** The backend answered with an error: `{"error": {"code", "message", "details"}}`. */
export class ApiError extends Error {
  readonly status: number
  readonly code: string
  readonly requestId: string | null
  readonly details: unknown

  constructor(
    status: number, code: string, message: string, requestId: string | null, details?: unknown,
  ) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.code = code
    this.requestId = requestId
    this.details = details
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
const UPLOAD_TIMEOUT_MS = 90_000

export type Method = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE'

export async function apiSend<T>(
  method: Method, path: string, options: { body?: unknown; token?: string } = {},
): Promise<T> {
  // Without this header ngrok answers a browser's GET with its warning page instead of our data
  const headers: Record<string, string> = { 'ngrok-skip-browser-warning': '1' }
  if (options.token) headers.Authorization = `Bearer ${options.token}`
  const file = options.body instanceof Blob ? options.body : null // sent as it is
  if (options.body !== undefined) headers['Content-Type'] = file?.type || 'application/json'

  let response: Response
  let body: unknown
  try {
    response = await fetch(API_BASE_URL + path, {
      method,
      headers,
      body: file ?? (options.body === undefined ? undefined : JSON.stringify(options.body)),
      signal: AbortSignal.timeout(file ? UPLOAD_TIMEOUT_MS : TIMEOUT_MS),
    })
    if (response.status === 204) return undefined as T
    // Our backend always sends JSON; ngrok's own pages are HTML, so they fail here
    body = await response.json()
  } catch {
    // The browser does not say why a request failed (server off, no internet, refused by CORS)
    throw new ServerOfflineError()
  }
  if (response.ok) return body as T

  const error = (body as { error?: { code?: string; message?: string; details?: unknown } } | null)
    ?.error
  if (!error?.code) throw new ServerOfflineError()
  throw new ApiError(
    response.status,
    error.code,
    error.message ?? 'Something went wrong.',
    response.headers.get('X-Request-ID'),
    error.details,
  )
}

export function apiGet<T>(path: string): Promise<T> {
  return apiSend<T>('GET', path)
}
