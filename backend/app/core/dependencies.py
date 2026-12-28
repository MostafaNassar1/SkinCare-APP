from collections.abc import Generator
from typing import Annotated

from fastapi import Depends, HTTPException, Response, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.admin_access import (
    check_dashboard_access,
    check_own_password,
    check_super_admin,
)
from app.core.exceptions import account_disabled
from app.core.security import InvalidTokenError, SubjectType, decode_access_token
from app.db.session import SessionLocal
from app.models import Admin, User
from app.repositories import admin_repository, user_repository


def get_db() -> Generator[Session, None, None]:
    """Give each request its own database session and always close it afterwards."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


# Reads "Authorization: Bearer <token>" and adds the "Authorize" button to /docs.
# auto_error=False so a missing token gets the same 401 response as an invalid one.
bearer_scheme = HTTPBearer(auto_error=False)


def _unauthorized(detail: str) -> HTTPException:
    # WWW-Authenticate tells the client which kind of credentials to send (RFC 6750)
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail=detail,
        headers={"WWW-Authenticate": "Bearer"},
    )


def _subject_id_from_token(
    credentials: HTTPAuthorizationCredentials | None, expected_type: SubjectType
) -> int:
    """Return the account id in a valid access token of the expected type, else raise 401."""
    if credentials is None:
        raise _unauthorized("Not authenticated")
    try:
        token_data = decode_access_token(credentials.credentials)
    except InvalidTokenError:
        raise _unauthorized("Invalid or expired token") from None
    # users and admins have separate id sequences: user 5 and admin 5 are different people
    if token_data.subject_type != expected_type:
        raise _unauthorized("Invalid or expired token")
    return token_data.subject_id


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)],
    db: Annotated[Session, Depends(get_db)],
) -> User:
    """The logged-in mobile app user. Add to a route to make it require a user token."""
    user = user_repository.get_by_id(db, _subject_id_from_token(credentials, "user"))
    if user is None:  # deleted after the token was issued
        raise _unauthorized("Invalid or expired token")
    if not user.is_active:
        raise account_disabled()
    return user


def get_signed_in_admin(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer_scheme)],
    db: Annotated[Session, Depends(get_db)],
) -> Admin:
    """An admin with a valid session, even with a temporary password: only for /admin/auth.

    The role comes from the database on every request, not from the token: disabling or demoting
    an admin works at once.
    """
    admin = admin_repository.get_by_id(db, _subject_id_from_token(credentials, "admin"))
    if admin is None:
        raise _unauthorized("Invalid or expired token")
    check_dashboard_access(admin)
    return admin


def get_current_admin(admin: Annotated[Admin, Depends(get_signed_in_admin)]) -> Admin:
    """The logged-in super admin or moderator, with their own password. Add to a route to make it
    require an admin token."""
    check_own_password(admin)
    return admin


def get_current_super_admin(admin: Annotated[Admin, Depends(get_current_admin)]) -> Admin:
    """For what moderators may not do (admin accounts, disabling users, audit log)."""
    check_super_admin(admin)
    return admin


REFERENCE_CACHE_SECONDS = 3600


def reference_cache(response: Response) -> None:
    """For reference lists that rarely change (ingredients, skin concerns, achievements): the
    phone may reuse the answer for an hour instead of asking again. Only successful answers
    carry this header (errors build a new response)."""
    response.headers["Cache-Control"] = f"public, max-age={REFERENCE_CACHE_SECONDS}"


# Short forms for route signatures, e.g. `def get_profile(user: CurrentUser): ...`
CurrentUser = Annotated[User, Depends(get_current_user)]
SignedInAdmin = Annotated[Admin, Depends(get_signed_in_admin)]
CurrentAdmin = Annotated[Admin, Depends(get_current_admin)]
CurrentSuperAdmin = Annotated[Admin, Depends(get_current_super_admin)]
