from datetime import datetime

from sqlalchemy import delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session, selectinload

from app.models import ScanPhotoDeletion, ScanResult, ScanResultConcern, SkinConcern


def count_for_user(db: Session, user_id: int) -> int:
    """Scans taken (for the "scans completed" badges)."""
    return db.scalar(
        select(func.count()).select_from(ScanResult).where(ScanResult.user_id == user_id)
    )


def latest_scan_concerns(db: Session, user_id: int) -> tuple[int | None, dict[str, str]]:
    """(id of the user's most recent scan, concern name -> severity); (None, {}) before any."""
    scan_id = db.scalar(
        select(ScanResult.id)
        .where(ScanResult.user_id == user_id)
        .order_by(ScanResult.scanned_at.desc(), ScanResult.id.desc())
        .limit(1)
    )
    if scan_id is None:
        return None, {}
    rows = db.execute(
        select(SkinConcern.name, ScanResultConcern.severity)
        .join(SkinConcern, SkinConcern.id == ScanResultConcern.skin_concern_id)
        .where(ScanResultConcern.scan_result_id == scan_id)
    )
    return scan_id, {name: severity for name, severity in rows}


def get_for_user(db: Session, user_id: int, scan_id: int) -> ScanResult | None:
    return db.scalar(
        select(ScanResult)
        .where(ScanResult.id == scan_id, ScanResult.user_id == user_id)
        .options(selectinload(ScanResult.concerns))
    )


def list_for_user(
    db: Session, user_id: int, *, limit: int, before_id: int | None
) -> list[ScanResult]:
    """Newest first (ids grow with time); `before_id` continues after the last one shown."""
    query = (
        select(ScanResult)
        .where(ScanResult.user_id == user_id)
        .options(selectinload(ScanResult.concerns))
        .order_by(ScanResult.id.desc())
        .limit(limit)
    )
    if before_id is not None:
        query = query.where(ScanResult.id < before_id)
    return list(db.scalars(query))


def list_since(db: Session, user_id: int, since: datetime) -> list[ScanResult]:
    """Oldest first."""
    return list(
        db.scalars(
            select(ScanResult)
            .where(ScanResult.user_id == user_id, ScanResult.scanned_at >= since)
            .order_by(ScanResult.scanned_at, ScanResult.id)
        )
    )


def delete_for_user(db: Session, user_id: int, scan_id: int) -> bool:
    """False when the user has no such scan. The trigger queues its photo for deletion."""
    deleted = db.execute(
        delete(ScanResult)
        .where(ScanResult.id == scan_id, ScanResult.user_id == user_id)
        .returning(ScanResult.id)
    )
    return deleted.first() is not None


def queue_photo_deletion(db: Session, public_id: str, due_at: datetime) -> None:
    db.execute(insert(ScanPhotoDeletion).values(public_id=public_id, due_at=due_at))


def keep_photo(db: Session, public_id: str) -> None:
    db.execute(delete(ScanPhotoDeletion).where(ScanPhotoDeletion.public_id == public_id))


def due_photo_deletions(db: Session, now: datetime, limit: int) -> list[ScanPhotoDeletion]:
    """Locked until the commit, so two server processes never take the same photo."""
    return list(
        db.scalars(
            select(ScanPhotoDeletion)
            .where(ScanPhotoDeletion.due_at <= now)
            .order_by(ScanPhotoDeletion.due_at)
            .limit(limit)
            .with_for_update(skip_locked=True)
        )
    )
