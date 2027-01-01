"""App users on the admin website (pages 15-16): account data, and disabling an account.

Disabling deletes nothing and can be undone. The account is refused at login, at refresh and on
every request (`account_disabled`), so an open app stops working at once.
"""

from datetime import UTC, datetime

from fastapi import BackgroundTasks
from sqlalchemy import Row
from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Admin
from app.repositories import refresh_token_repository, user_account_repository, user_repository
from app.schemas.admin_users import UserAccountPage
from app.services import audit_service, email_service
from app.services.email_templates import account_disabled_email, account_enabled_email

AREA = "users"


def _not_found() -> AppError:
    return AppError(404, "user_not_found", "User not found")


def search(
    db: Session, *, text: str | None, is_active: bool | None, limit: int, offset: int
) -> UserAccountPage:
    rows, total = user_account_repository.search(
        db, words=(text or "").split(), is_active=is_active, limit=limit, offset=offset
    )
    return UserAccountPage(users=rows, total=total)


def get(db: Session, user_id: int) -> Row:
    account = user_account_repository.get(db, user_id)
    if account is None:
        raise _not_found()
    return account


def set_active(
    db: Session, admin: Admin, user_id: int, is_active: bool, background: BackgroundTasks
) -> Row:
    user = user_repository.get_for_update(db, user_id)
    if user is None:
        raise _not_found()
    if user.is_active == is_active:
        db.rollback()  # lets go of the lock; nothing to record, nobody to tell
        return get(db, user_id)
    if not is_active and not user.email_verified:
        # it cannot be used, and it is deleted after 24 h: the block would vanish with it
        raise AppError(
            409,
            "email_not_confirmed",
            "This account never confirmed its email. It cannot be used, and it is deleted "
            "automatically after 24 hours.",
        )

    user.is_active = is_active
    if not is_active:
        refresh_token_repository.revoke_all_active(
            db, revoked_at=datetime.now(UTC), user_id=user.id
        )
    audit_service.record(
        db, admin, "user.enabled" if is_active else "user.disabled",
        area=AREA, target_id=user.id, label=f"User #{user.id}",  # never a name or an email
        before={"is_active": not is_active}, after={"is_active": is_active},
    )  # fmt: skip
    db.commit()

    email = account_enabled_email if is_active else account_disabled_email
    background.add_task(email_service.send_email, email(user.email, user.full_name))
    return get(db, user_id)
