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

export type IngredientKind = 'active' | 'allergen'

export interface Ingredient {
  id: number
  name: string
  description: string | null
  kind: IngredientKind
  /** false = not flagged: it never means "safe in pregnancy" */
  avoid_during_pregnancy: boolean
  /** active products that contain it */
  products: number
  /** the fragrance filter finds it by name: no rename, no delete */
  protected: boolean
}

/** Details of the refusal `confirmation_needed`; null = fewer than 5 users. */
export interface SafetyImpact {
  effect: 'pause' | 'resume'
  users: number | null
  steps: number | null
  products: number
}

export interface Conflict {
  id: number
  first: { id: number; name: string }
  second: { id: number; name: string }
  reason: string
}

export const kindNames: Record<IngredientKind, string> = { active: 'Active', allergen: 'Allergen' }

export const roleNames: Record<Role, string> = {
  super_admin: 'Super admin',
  moderator: 'Moderator',
}
