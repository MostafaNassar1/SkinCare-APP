from datetime import datetime
from typing import Any

from pydantic import BaseModel


class AuditEntry(BaseModel):
    id: int
    at: datetime
    admin_id: int | None  # null = done on the server with a script
    admin_name: str | None
    action: str  # e.g. "admin.updated"
    area: str | None  # e.g. "admins"
    target_id: int | None
    label: str = ""
    before: dict[str, Any] = {}
    after: dict[str, Any] = {}


class AuditPage(BaseModel):
    entries: list[AuditEntry]
    has_more: bool  # ask again with before_id = the last entry's id
