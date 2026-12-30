"""Badges on the admin website (page 14).

- A badge someone has earned is theirs forever: it is switched off, never deleted (they still see
  it), and its goal no longer changes (the student's decision, 2026-12-30): a "3-Day Streak" that
  became 5 days would show them a goal they never reached.
- A new badge is given to everybody who already reached its goal, at their next tick or scan.
"""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Achievement, Admin
from app.repositories import achievement_repository
from app.schemas.admin_daily import BadgeCreate, BadgeOut, BadgeUpdate
from app.services import admin_picture_service, audit_service, wording_service
from app.services.safety_change_service import SMALL_GROUP

AREA = "achievements"
GOAL_FIELDS = {"criteria_type", "criteria_value"}
PICTURE_FOLDER = "skincare/badges"
PICTURE_SIDE = 400  # drawn in a circle of 72 points


def _out(badge: Achievement, users: int) -> BadgeOut:
    return BadgeOut(
        id=badge.id,
        title=badge.title,
        description=badge.description,
        icon_url=badge.icon_url,
        criteria_type=badge.criteria_type,
        criteria_value=badge.criteria_value,
        is_active=badge.is_active,
        users=None if 0 < users < SMALL_GROUP else users,
        goal_locked=users > 0,
    )


def _one(db: Session, badge: Achievement) -> BadgeOut:
    return _out(badge, achievement_repository.users_by_badge(db).get(badge.id, 0))


def _get(db: Session, badge_id: int) -> Achievement:
    badge = achievement_repository.get_locked(db, badge_id)
    if badge is None:
        raise AppError(404, "badge_not_found", "Badge not found")
    return badge


def _check_not_twice(db: Session, badge: Achievement) -> None:
    code = None
    if achievement_repository.title_exists(db, badge):
        code, message = "badge_exists", "There is already a badge with this title"
    elif badge.is_active and achievement_repository.goal_exists(db, badge):
        code, message = "badge_goal_exists", "Another active badge has the same goal"
    if code:
        db.rollback()
        raise AppError(409, code, message)


def list_all(db: Session) -> list[BadgeOut]:
    users = achievement_repository.users_by_badge(db)
    return [_out(badge, users.get(badge.id, 0)) for badge in achievement_repository.list_all(db)]


def create(db: Session, admin: Admin, data: BadgeCreate) -> BadgeOut:
    wording_service.check(data.title, data.description)
    achievement_repository.lock_list(db)
    badge = Achievement(**data.model_dump())
    _check_not_twice(db, badge)
    db.add(badge)
    db.flush()
    audit_service.record(
        db, admin, "badge.created",
        area=AREA, target_id=badge.id, label=badge.title, after=data.model_dump(),
    )  # fmt: skip
    db.commit()
    return _out(badge, 0)


def update(db: Session, admin: Admin, badge_id: int, data: BadgeUpdate) -> BadgeOut:
    achievement_repository.lock_list(db)
    # locked: nobody can be given this badge while its goal changes
    badge = _get(db, badge_id)
    label = badge.title
    sent = data.model_dump(exclude_unset=True)
    after = {field: value for field, value in sent.items() if value != getattr(badge, field)}
    if not after:
        db.rollback()  # lets go of the lock
        return _one(db, badge)
    before = {field: getattr(badge, field) for field in after}
    wording_service.check(after.get("title"), after.get("description"))
    if after.keys() & GOAL_FIELDS and achievement_repository.users_by_badge(db).get(badge.id):
        db.rollback()
        raise AppError(
            409,
            "badge_goal_locked",
            "Somebody has already earned this badge: switch it off and add a new one instead",
        )
    for field, value in after.items():
        setattr(badge, field, value)
    _check_not_twice(db, badge)  # nothing is written yet (the session has no autoflush)
    audit_service.record(
        db, admin, "badge.updated",
        area=AREA, target_id=badge.id, label=label, before=before, after=after,
    )  # fmt: skip
    db.commit()
    return _one(db, badge)


def change_picture(db: Session, admin: Admin, badge_id: int, file: bytes) -> BadgeOut:
    _get(db, badge_id)
    url = admin_picture_service.save(db, file, folder=PICTURE_FOLDER, max_side=PICTURE_SIDE)
    return _set_picture(db, admin, badge_id, url)


def remove_picture(db: Session, admin: Admin, badge_id: int) -> BadgeOut:
    """Back to the app's own icon."""
    return _set_picture(db, admin, badge_id, None)


def _set_picture(db: Session, admin: Admin, badge_id: int, url: str | None) -> BadgeOut:
    badge = _get(db, badge_id)
    before = badge.icon_url
    if before != url:
        badge.icon_url = url
        audit_service.record(
            db, admin, "badge.picture_changed",
            area=AREA, target_id=badge.id, label=badge.title,
            before={"icon_url": before}, after={"icon_url": url},
        )  # fmt: skip
    db.commit()
    return _one(db, badge)
