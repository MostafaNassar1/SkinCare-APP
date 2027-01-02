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
  /** a safety check finds it by its name: no rename, no delete */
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

export type Weekday = 'mon' | 'tue' | 'wed' | 'thu' | 'fri' | 'sat' | 'sun'
export const weekdays: Weekday[] = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']

export type RuleTime = 'morning' | 'evening' | 'both'
export const timeNames: Record<RuleTime, string> = {
  morning: 'Morning', evening: 'Evening', both: 'Morning + evening',
}

export type Level = 'mild' | 'moderate' | 'severe'
export const levelNames: Record<Level, string> = {
  mild: 'Mild', moderate: 'Moderate', severe: 'Severe',
}

export type SkinType = 'oily' | 'dry' | 'combination' | 'normal' | 'sensitive'
export const skinTypeNames: Record<SkinType, string> = {
  oily: 'Oily', dry: 'Dry', combination: 'Combination', normal: 'Normal', sensitive: 'Sensitive',
}

export interface SkinConcern { id: number; display_name: string }

export type RuleProduct = Pick<Product, 'id' | 'brand' | 'name' | 'image_url' | 'is_active'>

export interface Rule {
  id: number
  /** null = a base step, for everyone */
  concern: { id: number; name: string } | null
  step_category: StepCategory
  step_title: string
  product_type: string
  description: string | null
  time_of_day: RuleTime
  min_severity: Level
  /** null = any */
  skin_type: SkinType | null
  days: Weekday[]
  priority: number
  is_active: boolean
  /** best first */
  products: RuleProduct[]
  /** what is wrong with an active rule since a product changed */
  problems: string[]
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

export type Weather = 'hot' | 'cold' | 'humid' | 'dry' | 'high_uv' | 'windy' | 'polluted'
export const weatherNames: Record<Weather, string> = {
  hot: 'Hot', cold: 'Cold', humid: 'Humid', dry: 'Dry', high_uv: 'High UV', windy: 'Windy',
  polluted: 'Polluted',
}

export interface WeatherTip {
  id: number
  weather_condition: Weather
  /** null = any */
  skin_type: SkinType | null
  /** chosen first for users with this concern */
  concern: { id: number; name: string } | null
  tip_text: string
  priority: number
  is_active: boolean
}

export type GoalKind = 'streak_days' | 'scans_completed' | 'routine_adherence'
export const goalNames: Record<GoalKind, string> = {
  streak_days: 'Streak', scans_completed: 'Scans', routine_adherence: 'Steps ticked',
}

export interface Badge {
  id: number
  title: string
  /** the goal in words */
  description: string | null
  /** null = the app's own icon */
  icon_url: string | null
  criteria_type: GoalKind
  criteria_value: number
  is_active: boolean
  /** null = fewer than 5 */
  users: number | null
  /** somebody has it: the kind and the goal no longer change */
  goal_locked: boolean
}

/** An app user, as far as an admin may know: the privacy notice lists every one of these fields. */
export interface UserAccount {
  id: number
  full_name: string
  email: string
  email_verified: boolean
  signed_up_with: 'email' | 'google'
  created_at: string
  is_active: boolean
  scans: number
}
export const signUpNames = { email: 'Email', google: 'Google' }

export const kindNames: Record<IngredientKind, string> = { active: 'Active', allergen: 'Allergen' }

export const roleNames: Record<Role, string> = {
  super_admin: 'Super admin',
  moderator: 'Moderator',
}
