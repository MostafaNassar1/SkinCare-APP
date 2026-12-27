"""Admin accounts, managed by super admins (page 18). Accounts are never deleted: the audit log
must always be able to say who did something."""

from datetime import UTC, datetime

from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.admin_access import check_dashboard_access, check_super_admin
from app.core.exceptions import AppError
from app.core.security import hash_password
from app.models import Admin
from app.repositories import admin_repository, refresh_token_repository
from app.schemas.admin import AdminCreate, AdminUpdate
from app.services import audit_service, login_lock_service

AREA = "admins"


def _email_taken() -> AppError:
    return AppError(409, "email_taken", "An admin with this email already exists")


def _own_account(message: str) -> AppError:
    return AppError(409, "own_account", message)


def _locked_pair(db: Session, actor: Admin, admin_id: int) -> Admin:
    """The account to change, with both rows locked and read again.

    Two super admins disabling each other at the same moment would leave nobody: the second one
    waits here, then finds itself disabled. As nobody can disable or demote themselves, the admin
    who makes a change is always a super admin who stays.
    """
    rows = {a.id: a for a in admin_repository.lock(db, {actor.id, admin_id})}
    check_dashboard_access(rows[actor.id])
    check_super_admin(rows[actor.id])
    if admin_id not in rows:
        raise AppError(404, "admin_not_found", "Admin not found")
    return rows[admin_id]


def _end_sessions(db: Session, admin: Admin) -> None:
    refresh_token_repository.revoke_all_active(
        db, revoked_at=datetime.now(UTC), admin_id=admin.id
    )


def list_all(db: Session) -> list[Admin]:
    return admin_repository.list_all(db)


def create(db: Session, actor: Admin, data: AdminCreate) -> Admin:
    if admin_repository.get_by_email(db, data.email) is not None:
        raise _email_taken()
    try:
        admin = admin_repository.create(
            db,
            full_name=data.full_name,
            email=data.email,
            password_hash=hash_password(data.password),
            role=data.role,
            must_change_password=True,
        )
    except IntegrityError:  # the same email added twice at the same moment
        db.rollback()
        raise _email_taken() from None
    after = {"full_name": admin.full_name, "email": admin.email, "role": admin.role}
    audit_service.record(
        db, actor, "admin.created",
        area=AREA, target_id=admin.id, label=admin.full_name, after=after,
    )  # fmt: skip
    db.commit()
    return admin


def update(db: Session, actor: Admin, admin_id: int, data: AdminUpdate) -> Admin:
    admin = _locked_pair(db, actor, admin_id)
    sent = data.model_dump(exclude_unset=True)
    before = {field: getattr(admin, field) for field in sent}
    changed = [field for field in sent if before[field] != sent[field]]
    if not changed:
        db.rollback()  # lets go of the locks
        return admin
    if admin.id == actor.id and changed != ["full_name"]:
        raise _own_account("You cannot change your own role or disable yourself")

    for field in changed:
        setattr(admin, field, sent[field])
    if "role" in changed:
        admin.clinic_id = None  # only clinic managers have one
    if "is_active" in changed and not admin.is_active:
        _end_sessions(db, admin)

    action = "admin.updated"
    if changed == ["is_active"]:
        action = "admin.enabled" if admin.is_active else "admin.disabled"
    audit_service.record(
        db, actor, action,
        area=AREA, target_id=admin.id, label=admin.full_name,
        before={field: before[field] for field in changed},
        after={field: sent[field] for field in changed},
    )  # fmt: skip
    db.commit()
    return admin


def set_password(db: Session, actor: Admin, admin_id: int, password: str) -> None:
    """For an admin who forgot theirs: temporary, so they choose their own at the next login."""
    admin = _locked_pair(db, actor, admin_id)
    if admin.id == actor.id:
        raise _own_account("Use “Change password” for your own account")
    admin.password_hash = hash_password(password)
    admin.must_change_password = True
    _end_sessions(db, admin)
    login_lock_service.clear(db, admin.email)
    audit_service.record(
        db, actor, "admin.password_set", area=AREA, target_id=admin.id, label=admin.full_name
    )
    db.commit()
