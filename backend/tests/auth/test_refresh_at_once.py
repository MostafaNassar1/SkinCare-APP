"""Two refreshes with the same token at the same moment: real connections and real locks, so these
tests commit (the account is deleted at the end)."""

import time
from collections.abc import Generator
from concurrent.futures import Future, ThreadPoolExecutor

import pytest
from sqlalchemy import select

from app.core.exceptions import AppError
from app.core.security import hash_token
from app.db.session import SessionLocal
from app.models import RefreshToken, User
from app.services import token_service


@pytest.fixture
def session_of_user(test_database) -> Generator[tuple[int, str], None, None]:
    """(user id, refresh token) of a saved account."""
    with SessionLocal() as db:
        user = User(full_name="Aya", email="at-once@example.com", email_verified=True)
        user.password_hash = "hash"
        db.add(user)
        db.flush()
        user_id = user.id
        token = token_service.issue_token_pair(db, user_id, "user").refresh_token
        db.commit()
    yield user_id, token
    with SessionLocal() as db:
        db.delete(db.get(User, user_id))
        db.commit()


def rotate(token: str) -> str:
    with SessionLocal() as db:
        pair = token_service.rotate_refresh_token(db, token, "user")[1]
        db.commit()
        return pair.refresh_token


def rotate_twice_at_once(token: str) -> tuple[str, Future]:
    """The second request arrives while the first one is still being handled: it must wait."""
    with ThreadPoolExecutor(1) as pool, SessionLocal() as first:
        pair = token_service.rotate_refresh_token(first, token, "user")[1]
        second = pool.submit(rotate, token)
        time.sleep(0.5)
        waited = not second.done()
        first.commit()
        second.exception(timeout=10)  # wait until it is finished
    assert waited, "the second request did not wait for the first one"
    return pair.refresh_token, second


def live_tokens(user_id: int) -> list[str]:
    with SessionLocal() as db:
        return list(
            db.scalars(
                select(RefreshToken.token_hash).where(
                    RefreshToken.user_id == user_id, RefreshToken.revoked_at.is_(None)
                )
            )
        )


def test_two_retries_at_once_leave_one_live_token(session_of_user):
    user_id, token = session_of_user
    rotate(token)  # this answer is lost

    _, second = rotate_twice_at_once(token)

    assert live_tokens(user_id) == [hash_token(second.result())]  # the latest answer wins


def test_retry_while_the_first_refresh_is_still_running(session_of_user):
    user_id, token = session_of_user

    _, second = rotate_twice_at_once(token)

    assert live_tokens(user_id) == [hash_token(second.result())]


def test_using_the_new_token_at_the_same_moment_as_a_retry(session_of_user):
    """The new token is being used (answer arrived): the retry waits and is then theft."""
    user_id, token = session_of_user
    new = rotate(token)

    with ThreadPoolExecutor(1) as pool, SessionLocal() as owner:
        token_service.rotate_refresh_token(owner, new, "user")
        retry = pool.submit(rotate, token)
        time.sleep(0.5)
        assert not retry.done()
        owner.commit()
        error = retry.exception(timeout=10)

    assert isinstance(error, AppError) and error.code == "invalid_refresh_token"
    assert live_tokens(user_id) == []
