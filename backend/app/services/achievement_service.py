"""Achievement progress and automatic awarding.

- streak_days: progress shows the CURRENT streak; the badge is awarded when the LONGEST streak
  reaches the goal (a user who already had 7 days in a row is not left out).
- routine_adherence: steps ticked in total.
- scans_completed: scans taken (Phase 3 calls award_new after a scan).
A badge, once earned, is kept forever, even if steps are unticked or the streak breaks later.
"""

from dataclasses import dataclass
from datetime import date

from sqlalchemy.orm import Session

from app.models import Achievement, Notification, User
from app.repositories import achievement_repository, routine_repository, scan_repository
from app.services import notification_service, streak_service


@dataclass(frozen=True)
class Stats:
    current_streak: int
    longest_streak: int
    steps_logged: int
    scans: int


def user_stats(db: Session, user: User, today: date) -> Stats:
    streak = streak_service.compute_streak(db, user, today)
    return Stats(
        current_streak=streak.current_days,
        longest_streak=streak.longest_days,
        steps_logged=routine_repository.count_logs(db, user.id),
        scans=scan_repository.count_for_user(db, user.id),
    )


def progress(achievement: Achievement, stats: Stats) -> int:
    """How far along the user is, capped at the goal (e.g. 4 for "4 / 7 days")."""
    value = {
        "streak_days": stats.current_streak,
        "routine_adherence": stats.steps_logged,
        "scans_completed": stats.scans,
    }[achievement.criteria_type]
    return min(value, achievement.criteria_value)


def is_reached(achievement: Achievement, stats: Stats) -> bool:
    value = {
        "streak_days": stats.longest_streak,
        "routine_adherence": stats.steps_logged,
        "scans_completed": stats.scans,
    }[achievement.criteria_type]
    return value >= achievement.criteria_value


def earned_text(achievement: Achievement) -> str | None:
    """What the user DID to earn the badge, e.g. "You completed your routine 3 days in a row."

    Said when the badge is earned (push, inbox, the app's pop-up). The badge's description stays
    the goal ("Log your routine 3 days in a row.") for the list of badges still to earn. Built
    from what is counted, so a badge added later by an admin gets a sentence too; None for a
    kind this code does not know.
    """
    n = achievement.criteria_value
    match achievement.criteria_type:
        case "streak_days":
            if n == 1:
                return "You completed your whole routine for a day."
            return f"You completed your routine {n} days in a row."
        case "routine_adherence":
            if n == 1:
                return "You ticked your first routine step."
            return f"You've ticked {n} routine steps."
        case "scans_completed":
            if n == 1:
                return "You took your first skin scan."
            return f"You've taken {n} skin scans."
    return None


@dataclass(frozen=True)
class Awarded:
    achievements: list[Achievement]  # for the app's celebration pop-up
    notifications: list[Notification]  # to push after the commit


def award_new(db: Session, user: User, today: date) -> Awarded:
    """Award every active badge whose goal is now reached, each with a notification.

    The caller commits, then pushes `notifications` (notification_service.push_all).
    """
    stats = user_stats(db, user, today)
    already = achievement_repository.earned_dates(db, user.id)
    achievements, notifications = [], []
    for achievement in achievement_repository.list_active(db):
        if achievement.id in already or not is_reached(achievement, stats):
            continue
        if achievement_repository.award(db, user_id=user.id, achievement_id=achievement.id):
            message = f"You earned “{achievement.title}”! {earned_text(achievement) or ''}"
            notification = notification_service.notify(
                db,
                user_id=user.id,
                type="achievement",
                message=message.strip(),
                dedupe_key=f"achievement:{achievement.id}",
            )
            achievements.append(achievement)
            if notification is not None:
                notifications.append(notification)
    return Awarded(achievements=achievements, notifications=notifications)
