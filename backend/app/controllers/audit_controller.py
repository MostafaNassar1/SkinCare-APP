from datetime import UTC, datetime, timedelta

from sqlalchemy.orm import Session

from app.repositories import audit_repository
from app.schemas.audit import AuditEntry, AuditPage


def search(
    db: Session,
    *,
    limit: int,
    before_id: int | None,
    admin_id: int | None,
    area: str | None,
    days: int | None,
    text: str | None,
) -> AuditPage:
    rows = audit_repository.search(
        db,
        limit=limit + 1,  # one more, to know if there is a next page
        before_id=before_id,
        admin_id=admin_id,
        area=area,
        since=datetime.now(UTC) - timedelta(days=days) if days else None,
        text=text.strip() if text else None,
    )
    entries = [
        AuditEntry(
            id=log.id,
            at=log.created_at,
            admin_id=log.admin_id,
            admin_name=name,
            action=log.action,
            area=log.target_table,
            target_id=log.target_id,
            **(log.details or {}),
        )
        for log, name in rows[:limit]
    ]
    return AuditPage(entries=entries, has_more=len(rows) > limit)
