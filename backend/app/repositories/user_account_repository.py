"""Account data for the admin website. Only these columns are read from the database: health data
(pregnancy, allergies, notes), birth date, phone, location, scan results and photos never are."""

from sqlalchemy import ColumnElement, Row, func, or_, select
from sqlalchemy.orm import Session

from app.models import ScanResult, User

_scans = (
    select(func.count())
    .select_from(ScanResult)
    .where(ScanResult.user_id == User.id)
    .scalar_subquery()
)
_account = select(
    User.id,
    User.full_name,
    User.email,
    User.email_verified,
    User.auth_provider.label("signed_up_with"),
    User.created_at,
    User.is_active,
    _scans.label("scans"),
)


def _matches(word: str) -> ColumnElement[bool]:
    found = or_(
        User.full_name.icontains(word, autoescape=True),
        User.email.icontains(word, autoescape=True),
    )
    number = word.removeprefix("#")
    if word.startswith("#") and number.isascii() and number.isdigit() and len(number) < 10:
        return or_(found, User.id == int(number))  # "#41", as the audit log names a user
    return found


def search(
    db: Session, *, words: list[str], is_active: bool | None, limit: int, offset: int
) -> tuple[list[Row], int]:
    """One page of accounts, newest first, and how many there are in all."""
    wanted = [_matches(word) for word in words]
    if is_active is not None:
        wanted.append(User.is_active.is_(is_active))
    total = db.scalar(select(func.count()).select_from(User).where(*wanted))
    rows = db.execute(
        _account.where(*wanted)
        .order_by(User.created_at.desc(), User.id.desc())
        .limit(limit)
        .offset(offset)
    ).all()
    return list(rows), total


def get(db: Session, user_id: int) -> Row | None:
    return db.execute(_account.where(User.id == user_id)).one_or_none()
