import { kindNames, roleNames, type AuditEntry, type IngredientKind, type Role } from '../api/types'

/** The pages that write to the log, by database table. Each step adds its own. */
export const areaNames: Record<string, string> = {
  admins: 'Admin accounts',
  ingredients: 'Ingredients',
  ingredient_conflicts: 'Conflicts',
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
}

/** The words before the name; an action this page does not know yet is shown as it is. */
export function actionText(action: string): string {
  return sentences[action] ?? action
}

const fieldNames: Record<string, string> = {
  full_name: 'Name', email: 'Email', role: 'Role', is_active: 'Status',
  name: 'Name', kind: 'Kind', avoid_during_pregnancy: 'In pregnancy', description: 'Description',
  reason: 'Reason',
}

function valueText(field: string, value: unknown): string {
  if (value === undefined || value === null) return '–'
  if (field === 'is_active') return value ? 'Active' : 'Disabled'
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
    before: valueText(field, entry.before[field]),
    after: valueText(field, entry.after[field]),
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
