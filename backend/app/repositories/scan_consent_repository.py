from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.models import ScanConsent


def in_force(db: Session, user_id: int) -> ScanConsent | None:
    """The user's agreement that was not withdrawn (any version), if there is one."""
    return db.scalars(
        select(ScanConsent).where(
            ScanConsent.user_id == user_id, ScanConsent.withdrawn_at.is_(None)
        )
    ).one_or_none()


def add(db: Session, user_id: int, version: int) -> ScanConsent:
    consent = ScanConsent(user_id=user_id, version=version)
    db.add(consent)
    db.flush()
    return consent


def withdraw(db: Session, user_id: int) -> int:
    """Closes the agreement in force; returns how many were closed (0 or 1). The time comes from
    the database clock, like agreed_at, so withdrawn_at >= agreed_at always holds."""
    result = db.execute(
        update(ScanConsent)
        .where(ScanConsent.user_id == user_id, ScanConsent.withdrawn_at.is_(None))
        .values(withdrawn_at=func.now())
        .returning(ScanConsent.id)
    )
    return len(result.all())
