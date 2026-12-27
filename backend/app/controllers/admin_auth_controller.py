from datetime import UTC, datetime

from sqlalchemy.orm import Session

from app.core.admin_access import check_dashboard_access
from app.core.exceptions import AppError, account_disabled
from app.core.security import hash_password
from app.models import Admin
from app.repositories import admin_repository, refresh_token_repository
from app.schemas.admin import AdminAuthResponse, AdminOut, OwnPasswordChange
from app.schemas.auth import LoginRequest, RefreshTokenRequest, TokenResponse
from app.services import audit_service, auth_service, login_lock_service, token_service


def _check_password(db: Session, email: str, password: str) -> Admin:
    """The admin with this email and password. Wrong ones are counted: the 5th locks the email."""
    attempt = login_lock_service.count_attempt(db, email)
    admin = admin_repository.get_by_email(db, email)
    try:
        auth_service.check_password_login(admin, password)
    except AppError as error:
        if error.code != "invalid_credentials":  # right password, disabled account
            login_lock_service.clear(db, email)
            db.commit()
        elif attempt >= login_lock_service.MAX_WRONG_PASSWORDS:
            raise login_lock_service.login_locked(login_lock_service.LOCK_TIME) from None
        raise

    login_lock_service.clear(db, email)
    db.commit()
    return admin


def login(db: Session, data: LoginRequest) -> AdminAuthResponse:
    admin = _check_password(db, data.email, data.password)
    check_dashboard_access(admin)

    tokens = token_service.issue_token_pair(db, admin.id, "admin")
    db.commit()
    return AdminAuthResponse(
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
        expires_in=tokens.expires_in,
        admin=AdminOut.model_validate(admin),
    )


def refresh(db: Session, data: RefreshTokenRequest) -> TokenResponse:
    admin_id, tokens = token_service.rotate_refresh_token(db, data.refresh_token, "admin")

    admin = admin_repository.get_by_id(db, admin_id)
    try:
        if admin is None:
            raise account_disabled()
        check_dashboard_access(admin)
    except AppError:
        db.rollback()
        raise

    db.commit()
    return TokenResponse(
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
        expires_in=tokens.expires_in,
    )


def logout(db: Session, data: RefreshTokenRequest) -> None:
    token_service.revoke_refresh_token(db, data.refresh_token, "admin")
    db.commit()


def change_password(db: Session, admin: Admin, data: OwnPasswordChange) -> TokenResponse:
    """The admin chooses their own password. The current one is asked again: an open session on a
    borrowed computer is not enough to take over the account."""
    try:
        _check_password(db, admin.email, data.current_password)
    except AppError as error:
        if error.code != "invalid_credentials":
            raise
        # not 401: the session itself is fine
        raise AppError(
            403, "reauthentication_failed", "The current password is not correct"
        ) from None
    if data.new_password == data.current_password:
        raise AppError(422, "same_password", "Choose a password different from the current one")

    admin.password_hash = hash_password(data.new_password)
    admin.must_change_password = False
    refresh_token_repository.revoke_all_active(
        db, revoked_at=datetime.now(UTC), admin_id=admin.id
    )
    tokens = token_service.issue_token_pair(db, admin.id, "admin")
    audit_service.record(
        db, admin, "admin.password_changed",
        area="admins", target_id=admin.id, label=admin.full_name,
    )  # fmt: skip
    db.commit()
    return TokenResponse(
        access_token=tokens.access_token,
        refresh_token=tokens.refresh_token,
        expires_in=tokens.expires_in,
    )
