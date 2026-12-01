"""Issuing, rotating and revoking token pairs; shared by user and admin authentication."""

from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.core.security import (
    SubjectType,
    create_access_token,
    generate_token,
    hash_token,
    refresh_token_expires_at,
)
from app.models import RefreshToken
from app.repositories import refresh_token_repository


@dataclass(frozen=True)
class TokenPair:
    access_token: str
    refresh_token: str  # the raw token: sent to the client once, only its hash is stored
    expires_in: int  # access token lifetime in seconds


def _invalid_refresh_token() -> AppError:
    return AppError(401, "invalid_refresh_token", "Session expired. Please log in again.")


def _owner_id(token: RefreshToken, subject_type: SubjectType) -> int | None:
    return token.user_id if subject_type == "user" else token.admin_id


def issue_token_pair(db: Session, subject_id: int, subject_type: SubjectType) -> TokenPair:
    """Create an access token and store a new refresh token. The caller commits."""
    return _issue(db, subject_id, subject_type)[0]


def _issue(
    db: Session, subject_id: int, subject_type: SubjectType
) -> tuple[TokenPair, RefreshToken]:
    refresh_token = generate_token()
    stored = refresh_token_repository.create(
        db,
        token_hash=hash_token(refresh_token),
        expires_at=refresh_token_expires_at(subject_type),
        user_id=subject_id if subject_type == "user" else None,
        admin_id=subject_id if subject_type == "admin" else None,
    )
    pair = TokenPair(
        access_token=create_access_token(subject_id, subject_type),
        refresh_token=refresh_token,
        expires_in=get_settings().access_token_expire_minutes * 60,
    )
    return pair, stored


def _unused_replacement(
    db: Session, stored: RefreshToken, subject_type: SubjectType, now: datetime
) -> RefreshToken | None:
    """The replacement of a rotated token that a phone may ask for again, else None.

    When the answer to a refresh is lost (weak signal), the phone only has its old token and tries
    it again: without this, an honest user would be logged out everywhere. Accepted only for app
    users, shortly after the rotation, and while the replacement is still live: a used one proves
    the answer arrived, a revoked one means logout, password reset or detected theft.
    """
    if subject_type != "user" or stored.replaced_by_id is None:
        return None
    if now - stored.revoked_at >= timedelta(seconds=get_settings().refresh_retry_seconds):
        return None
    replacement = refresh_token_repository.get_by_id_for_update(db, stored.replaced_by_id)
    if replacement is None or replacement.revoked_at is not None:
        return None
    return replacement if replacement.expires_at > now else None


def rotate_refresh_token(
    db: Session, raw_token: str, subject_type: SubjectType
) -> tuple[int, TokenPair]:
    """Exchange a valid refresh token for a new pair; the old one can never be used again.

    Returns the owner's id and the new pair. The caller commits.
    """
    now = datetime.now(UTC)
    stored = refresh_token_repository.get_by_hash_for_update(db, hash_token(raw_token))
    owner_id = _owner_id(stored, subject_type) if stored is not None else None
    if owner_id is None:  # unknown token, or a token of the other account type
        raise _invalid_refresh_token()

    lost = _unused_replacement(db, stored, subject_type, now) if stored.revoked_at else None
    if lost is not None:
        # Cancelled, not kept as a second session: if a thief was the one retrying, the owner's
        # next refresh with it is detected below and closes every session, the thief's included.
        # stored.revoked_at stays: retrying never makes the retry window longer.
        lost.revoked_at = now
    elif stored.revoked_at is not None:
        # Reuse of an already rotated/revoked token: it was probably stolen and both the
        # attacker and the real owner hold a copy. Revoke the whole family of this account's
        # tokens so everyone must log in again (OAuth 2.0 Security Best Current Practice).
        refresh_token_repository.revoke_all_active(
            db, revoked_at=now, **{f"{subject_type}_id": owner_id}
        )
        db.commit()  # must be saved even though this request fails
        raise _invalid_refresh_token()

    if stored.expires_at <= now:
        raise _invalid_refresh_token()

    if stored.revoked_at is None:
        stored.revoked_at = now
    pair, replacement = _issue(db, owner_id, subject_type)
    stored.replaced_by_id = replacement.id
    return owner_id, pair


def revoke_refresh_token(db: Session, raw_token: str, subject_type: SubjectType) -> None:
    """Logout: revoke the token if it is a live token of this account type. The caller commits."""
    stored = refresh_token_repository.get_by_hash_for_update(db, hash_token(raw_token))
    if stored is not None and _owner_id(stored, subject_type) and stored.revoked_at is None:
        stored.revoked_at = datetime.now(UTC)
