/** The server's rules (app/schemas/admin.py), checked here first for a quicker answer. */
export const PASSWORD_MIN_LENGTH = 12
const MAX_BYTES = 72

export function newPasswordProblem(password: string): string | null {
  // counted like Python does: an emoji is one character
  if ([...password].length < PASSWORD_MIN_LENGTH) {
    return `Use at least ${PASSWORD_MIN_LENGTH} characters`
  }
  if (new TextEncoder().encode(password).length > MAX_BYTES) return 'This password is too long'
  return null
}
