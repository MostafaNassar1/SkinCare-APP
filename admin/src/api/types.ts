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
  /** both = some steps are paused, others come back */
  effect: 'pause' | 'resume' | 'both'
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

export type StepCategory = 'cleanse' | 'treat' | 'moisturize' | 'protect'

export const stepNames: Record<StepCategory, string> = {
  cleanse: 'Cleanse', treat: 'Treat', moisturize: 'Moisturize', protect: 'Protect',
}

export interface ProductContent { id: number; name: string; concentration: string | null }

export interface Product {
  id: number
  brand: string
  name: string
  step_category: StepCategory
  directions: string
  inci_list: string
  ingredients: ProductContent[]
  suitable_for_sensitive: boolean
  source_url: string
  /** a day, "2026-10-28" */
  checked_on: string
  image_url: string | null
  /** false = retired */
  is_active: boolean
  /** active rules that offer it; 0 = no user is offered it */
  rules: number
}

/** A product name typed by one or more users. */
export interface Suggestion {
  id: number
  name: string
  step_category: StepCategory
  status: 'pending' | 'added' | 'rejected'
  sent_at: string
  users: number
  /** the catalogue product it became */
  product: string | null
}

export const kindNames: Record<IngredientKind, string> = { active: 'Active', allergen: 'Allergen' }

export const roleNames: Record<Role, string> = {
  super_admin: 'Super admin',
  moderator: 'Moderator',
}
