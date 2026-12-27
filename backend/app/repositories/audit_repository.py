from datetime import datetime
from typing import Any

from sqlalchemy import Row, or_, select
from sqlalchemy.orm import Session

from app.models import Admin, AuditLog


def add(db: Session, **values: Any) -> None:
    db.add(AuditLog(**values))
    db.flush()


def search(
    db: Session,
    *,
    limit: int,
    before_id: int | None = None,
    admin_id: int | None = None,
    area: str | None = None,
    since: datetime | None = None,
    text: str | None = None,
) -> list[Row[tuple[AuditLog, str | None]]]:
    """(entry, admin's name), newest first. `text` is looked for in the names and the action."""
    query = select(AuditLog, Admin.full_name).outerjoin(Admin, Admin.id == AuditLog.admin_id)
    if before_id is not None:
        query = query.where(AuditLog.id < before_id)
    if admin_id is not None:
        query = query.where(AuditLog.admin_id == admin_id)
    if area is not None:
        query = query.where(AuditLog.target_table == area)
    if since is not None:
        query = query.where(AuditLog.created_at >= since)
    if text:
        query = query.where(
            or_(
                AuditLog.details["label"].astext.icontains(text, autoescape=True),
                AuditLog.action.icontains(text, autoescape=True),
                Admin.full_name.icontains(text, autoescape=True),
            )
        )
    return list(db.execute(query.order_by(AuditLog.id.desc()).limit(limit)).all())
