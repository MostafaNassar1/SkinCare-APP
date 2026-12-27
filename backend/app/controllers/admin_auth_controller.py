from sqlalchemy.orm import Session

from app.core.admin_access import check_dashboard_access
from app.core.exceptions import AppError, account_disabled
from app.repositories import admin_repository
from app.schemas.admin import AdminAuthResponse, AdminOut
from app.schemas.auth import LoginRequest, RefreshTokenRequest, TokenResponse
from app.services import auth_service, login_lock_service, token_service


def login(db: Session, data: LoginRequest) -> AdminAuthResponse:
    attempt = login_lock_service.count_attempt(db, data.email)
    admin = admin_repository.get_by_email(db, data.email)
    try:
        auth_service.check_password_login(admin, data.password)
    except AppError as error:
        if error.code != "invalid_credentials":  # right password, disabled account
            login_lock_service.clear(db, data.email)
            db.commit()
        elif attempt >= login_lock_service.MAX_WRONG_PASSWORDS:
            raise login_lock_service.login_locked(login_lock_service.LOCK_TIME) from None
        raise

    login_lock_service.clear(db, data.email)
    db.commit()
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
