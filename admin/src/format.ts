import { weekdays, type Weekday } from './api/types'

export const dayNames: Record<Weekday, string> = {
  mon: 'Mon', tue: 'Tue', wed: 'Wed', thu: 'Thu', fri: 'Fri', sat: 'Sat', sun: 'Sun',
}

/** "Every day" or "Mon, Wed, Fri". */
export function daysText(days: Weekday[]): string {
  return days.length === weekdays.length ? 'Every day' : days.map((day) => dayNames[day]).join(', ')
}

/** "28 Oct 2026": from a day ("2026-10-28") or from a moment, in the admin's own time zone. */
export function dayText(value: string): string {
  const date = new Date(value.length === 10 ? `${value}T00:00` : value)
  return new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric' })
    .format(date)
}

/** Today as a date field writes it, in the admin's own time zone. */
export function today(now = new Date()): string {
  const two = (n: number) => String(n).padStart(2, '0')
  return `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())}`
}

export function count(n: number, one: string): string {
  return n === 1 ? `1 ${one}` : `${n} ${one}s`
}
