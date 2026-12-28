export type Role = 'super_admin' | 'moderator'

export interface Admin {
  id: number
  full_name: string
  email: string
  role: Role
  is_active: boolean
  /** The password was set by a super admin: only "Choose your password" works. */
  must_change_password: boolean
  created_at: string
}

export interface Tokens {
  access_token: string
  refresh_token: string
  expires_in: number
}

export interface AuditEntry {
  id: number
  at: string
  /** null = done on the server with a script */
  admin_id: number | null
  admin_name: string | null
  action: string
  area: string | null
  target_id: number | null
  label: string
  before: Record<string, unknown>
  after: Record<string, unknown>
}

export const roleNames: Record<Role, string> = {
  super_admin: 'Super admin',
  moderator: 'Moderator',
}
