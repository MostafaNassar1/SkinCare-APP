"""The audit log: who changed what on the admin website, when, before and after.

`record` never commits: the change and its record are saved by the same commit, or neither is.
There is no function to edit or delete an entry. Rules for every caller:
- passwords are never written (refused here),
- app users are named by number only ("user #41"), so a deleted account leaves nothing personal.
"""

from typing import Any

from sqlalchemy.orm import Session

from app.models import Admin
from app.repositories import audit_repository


def record(
    db: Session,
    admin: Admin | None,  # None = done on the server with a script
    action: str,  # e.g. "admin.updated"
    *,
    area: str,  # the table that changed
    target_id: int,
    label: str,  # what a person calls it, e.g. the product's name
    before: dict[str, Any] | None = None,
    after: dict[str, Any] | None = None,
) -> None:
    for values in (before, after):
        if any("password" in key for key in values or {}):
            raise ValueError("A password must never be written to the audit log")
    audit_repository.add(
        db,
        admin_id=admin.id if admin else None,
        action=action,
        target_table=area,
        target_id=target_id,
        details={"label": label, "before": before or {}, "after": after or {}},
    )
