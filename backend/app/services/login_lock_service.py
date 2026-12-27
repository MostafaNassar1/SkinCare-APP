"""Admin login lock: 5 wrong passwords lock an email for 15 minutes (admins only; app users have no
limit, the student's decision).

The lock belongs to the typed email, not to the internet address: an attacker changes address
easily. The price: someone who knows an admin's email can lock that admin out on purpose. Sessions
already open go on, and `python -m app.scripts.unlock_admin` on the server lifts the lock.
"""

import math
from datetime import UTC, datetime, timedelta

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.core.security import hash_token
from app.repositories import login_attempt_repository

MAX_WRONG_PASSWORDS = 5
LOCK_TIME = timedelta(minutes=15)


def _key(email: str) -> str:
    return hash_token(email.strip().lower())


def login_locked(wait: timedelta) -> AppError:
    seconds = max(1, math.ceil(wait.total_seconds()))
    minutes = math.ceil(seconds / 60)
    return AppError(
        429,
        "login_locked",
        f"Too many wrong passwords. Try again in {minutes} minute{'s' if minutes > 1 else ''}.",
        details={"retry_after": seconds},
        headers={"Retry-After": str(seconds)},
    )


def count_attempt(db: Session, email: str) -> int:
    """Count this attempt BEFORE its password is checked; raises if the email is locked.

    Counting only after a wrong password would let many guesses sent at the same moment all pass
    before the count reaches the limit. Commits, so that other requests see it at once.
    """
    now = datetime.now(UTC)
    attempt = login_attempt_repository.count(
        db, _key(email), now=now, forget_before=now - LOCK_TIME, limit=MAX_WRONG_PASSWORDS
    )
    db.commit()
    if attempt is None:
        last = login_attempt_repository.last_attempt_at(db, _key(email)) or now
        raise login_locked(last + LOCK_TIME - now)
    return attempt


def clear(db: Session, email: str) -> bool:
    """The right password was given, or the lock is lifted by hand. The caller commits."""
    return login_attempt_repository.clear(db, _key(email))
