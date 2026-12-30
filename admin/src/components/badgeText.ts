import type { GoalKind } from '../api/types'
import { count } from '../format'

/** "3 days", "1 scan": as the app writes a goal (mobile: achievementUnit). */
export const goalText = (kind: GoalKind, goal: number) => count(goal, {
  streak_days: 'day', scans_completed: 'scan', routine_adherence: 'log',
}[kind])

/** What the app says when the badge is earned. The server writes the real sentence
 * (achievement_service.earned_text); a test checks that these are the same. */
export function earnedText(kind: GoalKind, goal: number): string {
  switch (kind) {
    case 'streak_days':
      return goal === 1 ? 'You completed your whole routine for a day.'
        : `You completed your routine ${goal} days in a row.`
    case 'routine_adherence':
      return goal === 1 ? 'You ticked your first routine step.'
        : `You've ticked ${goal} routine steps.`
    case 'scans_completed':
      return goal === 1 ? 'You took your first skin scan.' : `You've taken ${goal} skin scans.`
  }
}
