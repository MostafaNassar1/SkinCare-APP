import type { GoalKind } from '../api/types'
import { earnedText, goalText } from './badgeText'

// The app's own icons: Material Icons (rounded), Apache License 2.0, from the font inside Flutter
const icons: Record<GoalKind, string> = {
  streak_days: 'M12 12.89 9.98 14.91C9.52 15.38 9.14 15.94 9.05 16.55C8.72 18.42 10.17 20.02 12 20.02C13.83 20.02 15.28 18.42 14.95 16.59C14.86 15.94 14.48 15.38 14.02 14.91L12 12.89ZM15.56 6.56C14.39 8.02 12 7.17 12 5.3V3.75C12 2.95 11.11 2.48 10.45 2.95C8.11 4.5 3.98 7.97 3.98 12.98C3.98 15.94 5.58 18.47 7.88 19.88C7.17 18.84 6.84 17.53 7.08 16.17C7.27 15.14 7.83 14.2 8.58 13.45L11.3 10.78C11.67 10.41 12.33 10.41 12.7 10.78L15.42 13.5C16.17 14.2 16.73 15.14 16.92 16.17C17.16 17.53 16.83 18.8 16.12 19.83C18.05 18.66 19.45 16.78 19.83 14.53C20.44 11.25 19.03 8.16 16.64 6.42C16.31 6.19 15.84 6.23 15.56 6.56Z',
  scans_completed: 'M9 12C9 10.36 10.36 9 12 9C13.64 9 15 10.36 15 12C15 13.64 13.64 15 12 15C10.36 15 9 13.64 9 12ZM20.02 3.98H16.83L15.61 2.67C15.23 2.25 14.67 2.02 14.11 2.02H9.89C9.33 2.02 8.77 2.25 8.39 2.67L7.17 3.98H3.98C2.91 3.98 2.02 4.92 2.02 6V18C2.02 19.08 2.91 20.02 3.98 20.02H20.02C21.09 20.02 21.98 19.08 21.98 18V6C21.98 4.92 21.09 3.98 20.02 3.98ZM12 17.02C9.23 17.02 6.98 14.77 6.98 12C6.98 9.23 9.23 6.98 12 6.98C14.77 6.98 17.02 9.23 17.02 12C17.02 14.77 14.77 17.02 12 17.02Z',
  routine_adherence: 'M21.28 5.91 11.3 15.89C10.92 16.27 10.27 16.27 9.89 15.89L7.03 13.08C6.66 12.66 6.66 12.05 7.03 11.67C7.45 11.25 8.06 11.25 8.44 11.67L10.59 13.78L19.88 4.5C20.25 4.08 20.91 4.08 21.28 4.5C21.7 4.88 21.7 5.48 21.28 5.91ZM15.75 2.72C14.06 2.06 12.14 1.83 10.17 2.16C6.09 2.91 2.86 6.19 2.16 10.27C1.03 17.02 6.61 22.78 13.36 21.89C17.3 21.42 20.62 18.47 21.66 14.58C22.08 13.12 22.08 11.72 21.89 10.36C21.75 9.56 20.77 9.28 20.16 9.84C19.92 10.08 19.83 10.41 19.92 10.73C20.11 12.05 20.02 13.5 19.36 15C18.23 17.72 15.7 19.69 12.75 19.97C7.69 20.44 3.42 16.12 4.08 10.97C4.5 7.45 7.36 4.55 10.88 4.08C12.61 3.84 14.25 4.17 15.66 4.88C16.03 5.06 16.5 5.02 16.83 4.69C17.3 4.22 17.2 3.42 16.59 3.09C16.31 3 16.03 2.86 15.75 2.72Z',
}

export interface BadgeLook { title: string; kind: GoalKind; goal: number; picture: string | null }

/** The round picture of a badge. Decoration only: its title is always beside it. */
export function BadgeCircle({ kind, picture, size, earned = true }: {
  kind: GoalKind; picture: string | null; size: number; earned?: boolean
}) {
  return (
    <div className="badge-circle" data-earned={earned} style={{ width: size, height: size }}>
      {picture
        ? <img src={picture} alt="" />
        : (
          <svg viewBox="0 0 24 24" width={size * 0.47} height={size * 0.47} aria-hidden="true">
            <path d={icons[kind]} fill="currentColor" />
          </svg>
        )}
    </div>
  )
}

/** The three places of the app that show a badge, drawn as the app draws them (mobile:
 * today_more_screens.dart and new_badge_dialog.dart; a change there must be made here too). */
export function BadgePreview({ title, kind, goal, picture }: BadgeLook) {
  const name = title || 'Title'
  const reached = Math.floor(goal / 2) // an example: half way
  return (
    <div className="badge-preview">
      <figure>
        <div className="badge-tile">
          <BadgeCircle kind={kind} picture={picture} size={72} earned={false} />
          <strong>{name}</strong>
          <span>{reached} of {goalText(kind, goal)}</span>
          <div className="badge-bar"><div style={{ width: `${(reached / goal) * 100}%` }} /></div>
        </div>
        <figcaption>Not earned yet</figcaption>
      </figure>
      <figure>
        <div className="badge-tile">
          <BadgeCircle kind={kind} picture={picture} size={72} />
          <strong>{name}</strong>
          <span>Earned 30 Dec</span>
        </div>
        <figcaption>Earned</figcaption>
      </figure>
      <figure className="wide">
        <div className="badge-window">
          <BadgeCircle kind={kind} picture={picture} size={112} />
          <em>New badge</em>
          <h3>{name}</h3>
          <span>{earnedText(kind, goal)}</span>
          <b>Great!</b>
        </div>
        <figcaption>The moment it is earned</figcaption>
      </figure>
    </div>
  )
}
