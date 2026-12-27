"""The admin website's own pages. Every router here asks for an admin token."""

from typing import Annotated

from fastapi import APIRouter, Depends, Query, Response, status
from sqlalchemy.orm import Session

from app.controllers import admin_accounts_controller, audit_controller
from app.core.dependencies import CurrentSuperAdmin, get_db
from app.schemas.admin import AdminCreate, AdminOut, AdminPasswordSet, AdminUpdate
from app.schemas.audit import AuditPage

DB = Annotated[Session, Depends(get_db)]


def private_answer(response: Response) -> None:
    response.headers["Cache-Control"] = "no-store"


accounts_router = APIRouter(
    prefix="/admin/admins", tags=["Admin accounts"], dependencies=[Depends(private_answer)]
)
audit_router = APIRouter(
    prefix="/admin/audit-log", tags=["Admin audit log"], dependencies=[Depends(private_answer)]
)


@accounts_router.get("", response_model=list[AdminOut])
def list_admins(admin: CurrentSuperAdmin, db: DB):
    return admin_accounts_controller.list_all(db)


@accounts_router.post("", response_model=AdminOut, status_code=status.HTTP_201_CREATED)
def add_admin(data: AdminCreate, admin: CurrentSuperAdmin, db: DB):
    """The password is temporary: the new admin chooses their own at the first login. 409
    `email_taken`."""
    return admin_accounts_controller.create(db, admin, data)


@accounts_router.patch("/{admin_id}", response_model=AdminOut)
def change_admin(admin_id: int, data: AdminUpdate, admin: CurrentSuperAdmin, db: DB):
    """Name, role, active or disabled. Disabling ends every session. 409 `own_account` for your
    own role or status, 404 `admin_not_found`."""
    return admin_accounts_controller.update(db, admin, admin_id, data)


@accounts_router.put("/{admin_id}/password", status_code=status.HTTP_204_NO_CONTENT)
def set_admin_password(
    admin_id: int, data: AdminPasswordSet, admin: CurrentSuperAdmin, db: DB
) -> None:
    """A temporary password for an admin who forgot theirs: ends their sessions and lifts their
    login lock. 409 `own_account` for yourself (POST /admin/auth/change-password)."""
    admin_accounts_controller.set_password(db, admin, admin_id, data.password)


@audit_router.get("", response_model=AuditPage)
def audit_log(
    admin: CurrentSuperAdmin,
    db: DB,
    limit: Annotated[int, Query(ge=1, le=100)] = 30,
    before_id: Annotated[int | None, Query(ge=1)] = None,
    admin_id: int | None = None,
    area: Annotated[str | None, Query(max_length=100)] = None,
    days: Annotated[int | None, Query(ge=1, le=3650)] = None,
    q: Annotated[str | None, Query(max_length=100)] = None,
):
    """Every change, newest first. Read only: nothing can edit or delete an entry."""
    return audit_controller.search(
        db, limit=limit, before_id=before_id, admin_id=admin_id, area=area, days=days, text=q
    )
