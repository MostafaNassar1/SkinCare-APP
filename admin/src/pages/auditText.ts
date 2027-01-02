import {
  goalNames, kindNames, levelNames, roleNames, skinTypeNames, stepNames, timeNames, weatherNames, type AuditEntry,
  type GoalKind, type IngredientKind, type Level, type Role, type RuleTime, type SkinType, type StepCategory,
  type Weather, type Weekday,
} from '../api/types'
import { dayText, daysText } from '../format'

/** The pages that write to the log, by database table. Each step adds its own. */
export const areaNames: Record<string, string> = {
  admins: 'Admin accounts',
  ingredients: 'Ingredients',
  ingredient_conflicts: 'Conflicts',
  products: 'Products',
  product_suggestions: 'Review list',
  concern_recommendation_mapping: 'Rules',
  weather_skin_tips: 'Weather tips',
  achievements: 'Badges',
  users: 'Users',
}

const sentences: Record<string, string> = {
  'admin.created': 'Added the admin',
  'admin.updated': 'Changed the admin',
  'admin.disabled': 'Disabled the admin',
  'admin.enabled': 'Enabled the admin',
  'admin.password_set': 'Set a temporary password for',
  'admin.password_changed': 'Changed their own password:',
  'ingredient.created': 'Added the ingredient',
  'ingredient.updated': 'Changed the ingredient',
  'ingredient.deleted': 'Deleted the ingredient',
  'conflict.created': 'Added the conflict',
  'conflict.updated': 'Changed the conflict',
  'conflict.deleted': 'Removed the conflict',
  'product.created': 'Added the product',
  'product.updated': 'Changed the product',
  'product.picture_changed': 'Changed the picture of',
  'rule.created': 'Added the rule',
  'rule.updated': 'Changed the rule',
  'tip.created': 'Added the tip',
  'tip.updated': 'Changed the tip',
  'badge.created': 'Added the badge',
  'badge.updated': 'Changed the badge',
  'badge.picture_changed': 'Changed the picture of',
  'suggestion.updated': 'Reviewed the suggestion',
  'user.disabled': 'Disabled the account of',
  'user.enabled': 'Enabled the account of',
}

/** The words before the name; an action this page does not know yet is shown as it is. */
export function actionText(action: string): string {
  return sentences[action] ?? action
}

const fieldNames: Record<string, string> = {
  full_name: 'Name', email: 'Email', role: 'Role', is_active: 'Status', status: 'Status',
  brand: 'Brand', name: 'Name', step_category: 'Step', ingredients: 'Contains',
  suitable_for_sensitive: 'Sensitive skin', kind: 'Kind', avoid_during_pregnancy: 'In pregnancy', description: 'Description',
  reason: 'Reason', directions: 'How to use it', inci_list: 'Full ingredient list (INCI)',
  source_url: 'Official page', checked_on: 'Checked on', image_url: 'Picture',
  suggestion_id: 'Suggestion number', step_title: 'Title', product_type: 'Kind of product',
  time_of_day: 'When', min_severity: 'From level', skin_type: 'Skin type', days: 'Days',
  title: 'Title', criteria_type: 'Earned by', criteria_value: 'Goal', icon_url: 'Picture',
  weather_condition: 'Weather', tip_text: 'Tip', concern: 'First for users with',
  priority: 'Priority', products: 'Products, best first',
}

const statusNames: Record<string, string> = {
  pending: 'Waiting', rejected: 'Rejected', added: 'Added',
}

const offNames: Record<string, string> = {
  products: 'Retired', concern_recommendation_mapping: 'Off', weather_skin_tips: 'Off',
  achievements: 'Off',
}

function valueText(field: string, value: unknown, area: string | null): string {
  if (field === 'skin_type' && value === null) return 'Any'
  if (value === undefined || value === null) return '–'
  if (field === 'is_active') return value ? 'Active' : offNames[area ?? ''] ?? 'Disabled'
  if (field === 'weather_condition') return weatherNames[value as Weather] ?? String(value)
  if (field === 'criteria_type') return goalNames[value as GoalKind] ?? String(value)
  if (field === 'time_of_day') return timeNames[value as RuleTime] ?? String(value)
  if (field === 'min_severity') return levelNames[value as Level] ?? String(value)
  if (field === 'skin_type') return skinTypeNames[value as SkinType] ?? String(value)
  if (field === 'days') return daysText(value as Weekday[])
  if (field === 'status') return statusNames[String(value)] ?? String(value)
  if (field === 'step_category') return stepNames[value as StepCategory] ?? String(value)
  if (field === 'suitable_for_sensitive') return value ? 'Suitable' : 'Not offered'
  if (field === 'checked_on') return dayText(String(value))
  if (Array.isArray(value)) return value.length > 0 ? value.join(', ') : 'None'
  if (field === 'role') return roleNames[value as Role] ?? String(value)
  if (field === 'kind') return kindNames[value as IngredientKind] ?? String(value)
  if (field === 'avoid_during_pregnancy') return value ? 'Avoid' : 'Not flagged'
  if (typeof value === 'boolean') return value ? 'Yes' : 'No'
  return typeof value === 'object' ? JSON.stringify(value) : String(value)
}

export interface Change { field: string; before: string; after: string }

export function changesOf(entry: AuditEntry): Change[] {
  // the database does not keep an order: known fields first, always in the same one
  const order = Object.keys(fieldNames)
  const place = (field: string) => (field in fieldNames ? order.indexOf(field) : order.length)
  const fields = [...new Set([...Object.keys(entry.before), ...Object.keys(entry.after)])]
    .sort((a, b) => place(a) - place(b))
  return fields.map((field) => ({
    field: fieldNames[field] ?? field,
    before: valueText(field, entry.before[field], entry.area),
    after: valueText(field, entry.after[field], entry.area),
  }))
}

/** "27 Dec, 10:42" in the admin's own time zone; the year only when it is not this one. */
export function whenText(iso: string, now = new Date()): string {
  const date = new Date(iso)
  const day = new Intl.DateTimeFormat('en-GB', {
    day: 'numeric', month: 'short',
    ...(date.getFullYear() !== now.getFullYear() && { year: 'numeric' as const }),
  }).format(date)
  const time = new Intl.DateTimeFormat('en-GB', { hour: '2-digit', minute: '2-digit' }).format(date)
  return `${day}, ${time}`
}
