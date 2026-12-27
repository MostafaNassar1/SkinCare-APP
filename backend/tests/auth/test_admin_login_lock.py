"""5 wrong passwords lock an admin email for 15 minutes."""

from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete, select, update
from sqlalchemy.orm import Session

from app.controllers import admin_auth_controller
from app.core.exceptions import AppError
from app.db.session import SessionLocal
from app.models import Admin, AdminLoginAttempt, AuditLog, RefreshToken
from app.schemas.auth import LoginRequest
from app.scripts import unlock_admin as script
from app.scripts.create_admin import NewAdmin, create_admin
from app.services import auth_service, login_lock_service, maintenance_service
from tests.auth import conftest as app_user
from tests.auth.conftest import bearer

EMAIL = "boss@example.com"
PASSWORD = "admin-password-12"


@pytest.fixture
def admin(db: Session) -> Admin:
    return create_admin(db, NewAdmin(full_name="Boss Admin", email=EMAIL, password=PASSWORD))


def log_in(client: TestClient, password: str = PASSWORD, email: str = EMAIL):
    return client.post("/admin/auth/login", json={"email": email, "password": password})


def wrong(client: TestClient, times: int, email: str = EMAIL) -> list[int]:
    return [log_in(client, "wrong-password", email).status_code for _ in range(times)]


def make_older(db: Session, age: timedelta) -> None:
    db.execute(
        update(AdminLoginAttempt).values(last_attempt_at=AdminLoginAttempt.last_attempt_at - age)
    )
    db.commit()


# ---------- The lock ----------


def test_the_fifth_wrong_password_locks(client: TestClient, admin: Admin):
    assert wrong(client, 4) == [401] * 4

    fifth = log_in(client, "wrong-password")

    assert fifth.status_code == 429
    error = fifth.json()["error"]
    assert error["code"] == "login_locked"
    assert error["message"] == "Too many wrong passwords. Try again in 15 minutes."
    assert error["details"] == {"retry_after": 900}
    assert fifth.headers["Retry-After"] == "900"


def test_the_right_password_is_refused_while_locked(client: TestClient, admin: Admin):
    wrong(client, 5)

    response = log_in(client)

    assert response.status_code == 429
    assert 890 <= response.json()["error"]["details"]["retry_after"] <= 900


def test_a_locked_email_does_not_check_the_password(client, admin: Admin, monkeypatch):
    wrong(client, 5)
    checked = []
    monkeypatch.setattr(auth_service, "check_password_login", lambda *args: checked.append(args))

    assert log_in(client).status_code == 429
    assert checked == []


def test_the_lock_ends_after_15_minutes(client: TestClient, db: Session, admin: Admin):
    wrong(client, 5)

    make_older(db, timedelta(minutes=14))
    still = log_in(client)
    assert still.status_code == 429
    assert 0 < still.json()["error"]["details"]["retry_after"] <= 60
    assert still.json()["error"]["message"].endswith("in 1 minute.")

    make_older(db, timedelta(minutes=1))
    assert log_in(client).status_code == 200


def test_trying_while_locked_does_not_make_the_lock_longer(client, db: Session, admin: Admin):
    wrong(client, 5)
    make_older(db, timedelta(minutes=10))
    wrong(client, 3)

    assert log_in(client).json()["error"]["details"]["retry_after"] <= 300


def test_after_a_lock_there_are_5_new_tries(client: TestClient, db: Session, admin: Admin):
    wrong(client, 5)
    make_older(db, timedelta(minutes=15))

    assert wrong(client, 5) == [401] * 4 + [429]


def test_the_right_password_resets_the_count(client: TestClient, admin: Admin):
    wrong(client, 4)
    assert log_in(client).status_code == 200

    assert wrong(client, 5) == [401] * 4 + [429]


def test_15_minutes_without_a_wrong_password_reset_the_count(client, db: Session, admin: Admin):
    wrong(client, 4)
    make_older(db, timedelta(minutes=15))

    assert wrong(client, 4) == [401] * 4


# ---------- Which email ----------


def test_an_unknown_email_locks_with_exactly_the_same_answers(client: TestClient, admin: Admin):
    def answers(email: str) -> list[tuple]:
        responses = [log_in(client, "wrong-password", email) for _ in range(5)]
        return [(r.status_code, r.json()) for r in responses]

    assert answers("nobody@example.com") == answers(EMAIL)


def test_writing_the_email_differently_does_not_give_more_tries(client, admin: Admin):
    wrong(client, 3, EMAIL)
    assert wrong(client, 2, "  BOSS@Example.com ") == [401, 429]


def test_another_admin_is_not_locked(client: TestClient, db: Session, admin: Admin):
    create_admin(
        db, NewAdmin(full_name="Second", email="second@example.com", password=PASSWORD)
    )
    wrong(client, 5)

    assert log_in(client, email="second@example.com").status_code == 200


def test_an_open_session_goes_on_while_the_email_is_locked(client: TestClient, admin: Admin):
    session = log_in(client).json()
    wrong(client, 5)

    assert client.get("/admin/auth/me", headers=bearer(session["access_token"])).status_code == 200
    refreshed = client.post(
        "/admin/auth/refresh", json={"refresh_token": session["refresh_token"]}
    )
    assert refreshed.status_code == 200


def test_the_right_password_of_a_disabled_admin_is_not_counted(client, db: Session, admin: Admin):
    admin.is_active = False
    db.commit()

    codes = [log_in(client).json()["error"]["code"] for _ in range(6)]

    assert codes == ["account_disabled"] * 6


def test_app_users_keep_no_limit(client: TestClient, registered: dict):
    codes = [app_user.login(client, password="wrong-password").status_code for _ in range(7)]

    assert codes == [401] * 7
    assert app_user.login(client).status_code == 200


def test_the_email_itself_is_not_stored(client: TestClient, db: Session, admin: Admin):
    wrong(client, 1)

    row = db.scalars(select(AdminLoginAttempt)).one()
    assert len(row.email_hash) == 64
    assert "boss" not in row.email_hash


# ---------- Real connections: restart, and guesses at the same moment ----------


@pytest.fixture
def saved_admin(test_database) -> Generator[None, None, None]:
    with SessionLocal() as db:
        admin_id = create_admin(
            db, NewAdmin(full_name="Boss Admin", email=EMAIL, password=PASSWORD)
        ).id
    yield
    with SessionLocal() as db:
        db.execute(delete(AdminLoginAttempt))
        db.execute(delete(RefreshToken).where(RefreshToken.admin_id == admin_id))
        db.execute(delete(AuditLog).where(AuditLog.target_id == admin_id))
        db.execute(delete(Admin).where(Admin.id == admin_id))
        db.commit()


def attempt(password: str) -> str:
    """One login on its own database connection, like one request of the real server."""
    with SessionLocal() as db:
        try:
            admin_auth_controller.login(db, LoginRequest(email=EMAIL, password=password))
        except AppError as error:
            return error.code
    return "ok"


def test_the_lock_is_in_the_database_not_in_memory(saved_admin):
    """Every attempt has its own connection and nothing is kept in between: a restart too."""
    assert [attempt("wrong") for _ in range(5)] == ["invalid_credentials"] * 4 + ["login_locked"]
    assert attempt(PASSWORD) == "login_locked"


def test_guesses_at_the_same_moment_do_not_get_past_the_limit(saved_admin, monkeypatch):
    checks = []
    real = auth_service.check_password_login

    def counted(account, password):
        checks.append(password)
        real(account, password)

    monkeypatch.setattr(auth_service, "check_password_login", counted)
    with ThreadPoolExecutor(5) as pool:  # the connection pool allows 5 + 10
        answers = list(pool.map(attempt, ["wrong"] * 20))

    assert len(checks) == 5  # 20 guesses, 5 passwords checked
    assert answers.count("login_locked") == 16  # the 5th one and the 15 refused


# ---------- Unlock command and cleanup ----------


@pytest.fixture
def cli(db: Session, monkeypatch):
    monkeypatch.setattr(script, "SessionLocal", lambda: db)
    return lambda email: script.main(["--email", email])


def test_unlock_command(cli, client: TestClient, admin: Admin, capsys):
    wrong(client, 5)

    assert cli("Boss@example.com") == 0

    out = capsys.readouterr().out
    assert "Unlocked" in out
    assert "Database: " in out  # development or production: easy to mix up
    assert log_in(client).status_code == 200


def test_unlock_command_without_a_lock_or_an_admin(cli, admin: Admin, capsys):
    assert cli(EMAIL) == 0
    assert "no lock" in capsys.readouterr().out
    assert cli("nobody@example.com") == 1
    assert "No admin has this email" in capsys.readouterr().err


def test_old_attempts_are_deleted_but_never_a_lock(client, db: Session, admin: Admin):
    wrong(client, 1, "old@example.com")
    make_older(db, timedelta(hours=25))
    wrong(client, 5)

    assert maintenance_service.cleanup_login_attempts(db, datetime.now(UTC)) == 1
    assert log_in(client).status_code == 429
    assert login_lock_service.clear(db, "old@example.com") is False
