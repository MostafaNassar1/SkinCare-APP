"""The admin website's own pages. Every router here asks for an admin token."""

from typing import Annotated, Literal

from fastapi import APIRouter, BackgroundTasks, Depends, Query, Response, status
from sqlalchemy.orm import Session

from app.controllers import admin_accounts_controller, admin_users_controller, audit_controller
from app.core.dependencies import CurrentAdmin, CurrentSuperAdmin, get_db
from app.schemas.admin import AdminCreate, AdminOut, AdminPasswordSet, AdminUpdate
from app.schemas.admin_users import UserAccount, UserAccountPage, UserStatusUpdate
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
users_router = APIRouter(
    prefix="/admin/users", tags=["Admin users"], dependencies=[Depends(private_answer)]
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


@users_router.get("", response_model=UserAccountPage)
def list_users(
    admin: CurrentAdmin,
    db: DB,
    q: Annotated[str | None, Query(max_length=100)] = None,
    status: Literal["active", "disabled"] | None = None,
    limit: Annotated[int, Query(ge=1, le=100)] = 10,
    offset: Annotated[int, Query(ge=0, le=1_000_000)] = 0,
):
    """Account data only, newest first. `q`: a name, an email, or a number as in the audit log
    (#41)."""
    return admin_users_controller.search(
        db,
        text=q,
        is_active=None if status is None else status == "active",
        limit=limit,
        offset=offset,
    )


@users_router.get("/{user_id}", response_model=UserAccount)
def get_user(user_id: int, admin: CurrentAdmin, db: DB):
    """404 `user_not_found`."""
    return admin_users_controller.get(db, user_id)


@users_router.patch("/{user_id}", response_model=UserAccount)
def change_user_status(
    user_id: int,
    data: UserStatusUpdate,
    admin: CurrentSuperAdmin,
    db: DB,
    background: BackgroundTasks,
):
    """Disable (logged out everywhere, no reminders, nothing deleted) or enable again; the user
    gets an email. 409 `email_not_confirmed`, 404 `user_not_found`."""
    return admin_users_controller.set_active(db, admin, user_id, data.is_active, background)
