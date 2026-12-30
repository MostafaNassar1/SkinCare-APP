from datetime import datetime

from sqlalchemy import func, or_, select, text
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.orm import Session

from app.models import Achievement, UserAchievement


def list_active(db: Session) -> list[Achievement]:
    """Badges currently offered (an admin can switch one off without deleting history)."""
    return list(
        db.scalars(select(Achievement).where(Achievement.is_active).order_by(Achievement.id))
    )


def list_active_or_earned(db: Session, user_id: int) -> list[Achievement]:
    """For one user: a badge they earned stays theirs when it is switched off."""
    mine = select(UserAchievement.achievement_id).where(UserAchievement.user_id == user_id)
    return list(
        db.scalars(
            select(Achievement)
            .where(or_(Achievement.is_active, Achievement.id.in_(mine)))
            .order_by(Achievement.id)
        )
    )


def earned_dates(db: Session, user_id: int) -> dict[int, datetime]:
    """achievement id -> when this user earned it."""
    rows = db.execute(
        select(UserAchievement.achievement_id, UserAchievement.earned_at).where(
            UserAchievement.user_id == user_id
        )
    )
    return {achievement_id: earned_at for achievement_id, earned_at in rows}


def award(db: Session, *, user_id: int, achievement_id: int) -> bool:
    """Save an earned badge. Returns False if the user already had it (ON CONFLICT DO NOTHING:
    two requests reaching the goal at the same moment cannot award it twice).

    RETURNING id tells whether a row was really inserted; rowcount is not reliable here (the
    driver reports -1 for inserts sent through the ORM session).
    """
    new_id = db.scalar(
        pg_insert(UserAchievement)
        .values(user_id=user_id, achievement_id=achievement_id)
        .on_conflict_do_nothing(index_elements=["user_id", "achievement_id"])
        .returning(UserAchievement.id)
    )
    return new_id is not None


# ---------- The admin website (Phase 7 Step 6) ----------


def list_all(db: Session) -> list[Achievement]:
    return list(db.scalars(select(Achievement).order_by(Achievement.id)))


def users_by_badge(db: Session) -> dict[int, int]:
    """badge id -> how many users have it (badges nobody has are left out)."""
    badge = UserAchievement.achievement_id
    return {i: n for i, n in db.execute(select(badge, func.count()).group_by(badge))}


def lock_list(db: Session) -> None:
    """Until the commit, no other admin changes a badge (users go on earning them)."""
    db.execute(text("LOCK TABLE achievements IN SHARE ROW EXCLUSIVE MODE"))


def get_locked(db: Session, badge_id: int) -> Achievement | None:
    """Waits for a badge being given to somebody right now, and makes the next one wait."""
    return db.scalar(
        select(Achievement)
        .where(Achievement.id == badge_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )


def title_exists(db: Session, badge: Achievement) -> bool:
    return db.scalar(
        select(
            select(1)
            .where(
                Achievement.id.is_distinct_from(badge.id),
                func.lower(Achievement.title) == badge.title.lower(),
            )
            .exists()
        )
    )


def goal_exists(db: Session, badge: Achievement) -> bool:
    return db.scalar(
        select(
            select(1)
            .where(
                Achievement.id.is_distinct_from(badge.id),
                Achievement.is_active,
                Achievement.criteria_type == badge.criteria_type,
                Achievement.criteria_value == badge.criteria_value,
            )
            .exists()
        )
    )
