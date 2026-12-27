import { ApiError, apiSend, type Method } from '../api/client'
import type { Admin, Tokens } from '../api/types'

export type EndReason = 'logged_out' | 'ended' | 'account_disabled' | 'role_not_allowed'

export type SessionState =
  | { status: 'loading' }
  /** A session is stored, but the server did not answer: never a logout. */
  | { status: 'offline' }
  | { status: 'signedOut'; reason: EndReason | null }
  | { status: 'signedIn'; admin: Admin }

const STORAGE_KEY = 'skincare-admin-refresh'
const RENEW_BEFORE_MS = 30_000

/** The server's codes that really end the session. Anything else (server off...) keeps it. */
const END_CODES: Record<string, EndReason> = {
  invalid_refresh_token: 'ended',
  account_disabled: 'account_disabled',
  role_not_allowed: 'role_not_allowed',
}

/**
 * The admin's session. The access token (15 min) stays in memory. The refresh token is in
 * sessionStorage: it survives a reload of the tab and disappears when the tab is closed.
 */
export class Session {
  #state: SessionState = { status: 'loading' }
  #listeners = new Set<() => void>()
  #access: { token: string; renewAt: number } | null = null
  #refreshing: Promise<string> | null = null
  #starting: Promise<void> | null = null
  /** Changes at each login and logout, so that a late answer never revives an old session. */
  #generation = 0

  getState = () => this.#state

  subscribe = (listener: () => void) => {
    this.#listeners.add(listener)
    return () => void this.#listeners.delete(listener)
  }

  #set(state: SessionState) {
    this.#state = state
    for (const listener of this.#listeners) listener()
  }

  /** Opens the session kept by this tab, if there is one. */
  start(): Promise<void> {
    this.#starting ??= this.#open().finally(() => {
      this.#starting = null
    })
    return this.#starting
  }

  async #open() {
    if (!sessionStorage.getItem(STORAGE_KEY)) {
      this.#set({ status: 'signedOut', reason: null })
      return
    }
    this.#set({ status: 'loading' })
    try {
      await this.reloadAdmin()
    } catch {
      // an ended session is already signed out by request()
      if (this.#state.status === 'loading') this.#set({ status: 'offline' })
    }
  }

  async reloadAdmin() {
    const generation = this.#generation
    const admin = await this.request<Admin>('GET', '/admin/auth/me')
    if (generation === this.#generation) this.#set({ status: 'signedIn', admin })
  }

  async login(email: string, password: string) {
    const answer = await apiSend<Tokens & { admin: Admin }>('POST', '/admin/auth/login', {
      body: { email, password },
    })
    this.#generation++
    this.#keep(answer)
    this.#set({ status: 'signedIn', admin: answer.admin })
  }

  async changePassword(current: string, next: string) {
    const generation = this.#generation
    const tokens = await this.request<Tokens>('POST', '/admin/auth/change-password', {
      current_password: current, new_password: next,
    })
    if (generation !== this.#generation || this.#state.status !== 'signedIn') return
    this.#keep(tokens)
    this.#set({
      status: 'signedIn', admin: { ...this.#state.admin, must_change_password: false },
    })
  }

  /** Works without the server too: this tab forgets the session first. */
  logout() {
    const refresh = sessionStorage.getItem(STORAGE_KEY)
    this.#end('logged_out')
    if (refresh) this.#revoke(refresh)
  }

  #revoke(refresh_token: string) {
    apiSend('POST', '/admin/auth/logout', { body: { refresh_token } }).catch(() => {})
  }

  #end(reason: EndReason) {
    this.#generation++
    this.#access = null
    sessionStorage.removeItem(STORAGE_KEY)
    this.#set({ status: 'signedOut', reason })
  }

  #keep(tokens: Tokens) {
    sessionStorage.setItem(STORAGE_KEY, tokens.refresh_token)
    this.#access = {
      token: tokens.access_token,
      renewAt: Date.now() + tokens.expires_in * 1000 - RENEW_BEFORE_MS,
    }
  }

  /** A request of the logged-in admin; an expired access token is renewed without a word. */
  async request<T>(method: Method, path: string, body?: unknown): Promise<T> {
    const generation = this.#generation
    try {
      const token = await this.#token()
      try {
        return await apiSend<T>(method, path, { body, token })
      } catch (error) {
        if (!(error instanceof ApiError && error.code === 'unauthorized')) throw error
        // another request may have renewed it already
        if (this.#access?.token === token) this.#access = null
        return await apiSend<T>(method, path, { body, token: await this.#token() })
      }
    } catch (error) {
      if (generation === this.#generation) this.#react(error)
      throw error
    }
  }

  #react(error: unknown) {
    if (!(error instanceof ApiError)) return
    if (error.code in END_CODES) {
      this.#end(END_CODES[error.code])
    } else if (this.#state.status === 'signedIn') {
      if (error.code === 'password_change_required') {
        const admin = { ...this.#state.admin, must_change_password: true }
        this.#set({ status: 'signedIn', admin })
      } else if (error.code === 'super_admin_required') {
        // demoted since the menu was drawn: read the role again
        this.reloadAdmin().catch(() => {})
      }
    }
  }

  async #token(): Promise<string> {
    if (this.#access && Date.now() < this.#access.renewAt) return this.#access.token
    // Shared: using the same refresh token twice looks like theft and would end every session
    this.#refreshing ??= this.#refresh().finally(() => {
      this.#refreshing = null
    })
    return this.#refreshing
  }

  async #refresh(): Promise<string> {
    const generation = this.#generation
    const tokens = await apiSend<Tokens>('POST', '/admin/auth/refresh', {
      body: { refresh_token: sessionStorage.getItem(STORAGE_KEY) ?? '' },
    })
    if (generation !== this.#generation) {
      this.#revoke(tokens.refresh_token) // logged out meanwhile: close this one too
      throw new ApiError(401, 'invalid_refresh_token', 'Logged out', null)
    }
    this.#keep(tokens)
    return tokens.access_token
  }
}
