from datetime import datetime

from sqlalchemy import case, delete, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import AdminLoginAttempt


def count(
    db: Session, email_hash: str, *, now: datetime, forget_before: datetime, limit: int
) -> int | None:
    """Count one more attempt and return the new number, or None if the email is locked.

    One SQL statement: PostgreSQL locks the row, so attempts sent at the same moment are counted
    one after the other and never more than `limit` get a number.
    """
    old = AdminLoginAttempt.last_attempt_at <= forget_before
    statement = (
        insert(AdminLoginAttempt)
        .values(email_hash=email_hash, failures=1, last_attempt_at=now)
        .on_conflict_do_update(
            index_elements=[AdminLoginAttempt.email_hash],
            set_={
                "failures": case((old, 1), else_=AdminLoginAttempt.failures + 1),
                "last_attempt_at": now,
            },
            where=or_(old, AdminLoginAttempt.failures < limit),
        )
        .returning(AdminLoginAttempt.failures)
    )
    return db.scalar(statement)


def last_attempt_at(db: Session, email_hash: str) -> datetime | None:
    return db.scalar(
        select(AdminLoginAttempt.last_attempt_at).where(AdminLoginAttempt.email_hash == email_hash)
    )


def clear(db: Session, email_hash: str) -> bool:
    """Forget the attempts of one email; True if there were any."""
    statement = (
        delete(AdminLoginAttempt)
        .where(AdminLoginAttempt.email_hash == email_hash)
        .returning(AdminLoginAttempt.email_hash)
    )
    return db.scalar(statement) is not None


def delete_older_than(db: Session, before: datetime) -> int:
    statement = (
        delete(AdminLoginAttempt)
        .where(AdminLoginAttempt.last_attempt_at <= before)
        .returning(AdminLoginAttempt.email_hash)
    )
    return len(db.execute(statement).all())
