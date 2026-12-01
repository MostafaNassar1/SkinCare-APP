from datetime import UTC, datetime, timedelta

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.security import hash_token
from app.models import Admin, RefreshToken, User
from app.services import token_service
from tests.auth.conftest import PASSWORD, bearer, last_code, login, sign_up, verify


def refresh(client: TestClient, token: str):
    return client.post("/auth/refresh", json={"refresh_token": token})


def assert_rejected(response):
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "invalid_refresh_token"


def refresh_and_use(client: TestClient, token: str) -> str:
    """Refresh twice: the first new token arrived and was used. Returns the live token."""
    first = refresh(client, token).json()["refresh_token"]
    return refresh(client, first).json()["refresh_token"]


def stored_token(db: Session, token: str) -> RefreshToken:
    return db.scalar(select(RefreshToken).where(RefreshToken.token_hash == hash_token(token)))


def rotated_ago(db: Session, token: str, seconds: float) -> None:
    """Pretend the token was rotated `seconds` ago."""
    stored_token(db, token).revoked_at = datetime.now(UTC) - timedelta(seconds=seconds)
    db.flush()


# ---------- Rotation ----------


def test_refresh_returns_a_new_working_pair(client: TestClient, registered: dict):
    response = refresh(client, registered["refresh_token"])

    assert response.status_code == 200
    body = response.json()
    assert body["refresh_token"] != registered["refresh_token"]
    assert body["expires_in"] == 15 * 60
    # the new access token works, and so does the new refresh token
    assert client.get("/auth/me", headers=bearer(body["access_token"])).status_code == 200
    assert refresh(client, body["refresh_token"]).status_code == 200


def test_old_refresh_token_cannot_be_used_twice(client: TestClient, registered: dict):
    refresh_and_use(client, registered["refresh_token"])

    assert_rejected(refresh(client, registered["refresh_token"]))


def test_reuse_revokes_every_session_of_the_account(client: TestClient, registered: dict):
    phone = registered["refresh_token"]
    tablet = login(client).json()["refresh_token"]
    new_phone = refresh_and_use(client, phone)

    # an attacker replays the stolen, already-rotated phone token
    assert_rejected(refresh(client, phone))

    # every session of that account is now closed and needs a fresh login
    assert_rejected(refresh(client, new_phone))
    assert_rejected(refresh(client, tablet))


def test_reuse_does_not_affect_other_accounts(client: TestClient, outbox, registered: dict):
    sign_up(client, email="other@example.com")
    other = verify(client, last_code(outbox, to="other@example.com"), email="other@example.com")
    other = other.json()
    refresh_and_use(client, registered["refresh_token"])
    assert_rejected(refresh(client, registered["refresh_token"]))  # reuse on the first account

    assert refresh(client, other["refresh_token"]).status_code == 200


# ---------- Retry after a lost answer (weak signal) ----------


def test_lost_answer_the_phone_may_retry(client: TestClient, db: Session, registered: dict):
    phone = registered["refresh_token"]
    lost = refresh(client, phone).json()["refresh_token"]  # this answer never arrives

    retry = refresh(client, phone)

    assert retry.status_code == 200
    body = retry.json()
    assert client.get("/auth/me", headers=bearer(body["access_token"])).status_code == 200
    # the lost token is cancelled: one phone, one live session
    live = db.scalars(
        select(RefreshToken).where(
            RefreshToken.user_id == registered["user"]["id"], RefreshToken.revoked_at.is_(None)
        )
    ).all()
    assert [t.token_hash for t in live] == [hash_token(body["refresh_token"])]
    assert stored_token(db, lost).revoked_at is not None
    assert refresh(client, body["refresh_token"]).status_code == 200


def test_several_lost_answers(client: TestClient, registered: dict):
    phone = registered["refresh_token"]
    for _ in range(3):
        refresh(client, phone)

    last = refresh(client, phone)

    assert last.status_code == 200
    assert refresh(client, last.json()["refresh_token"]).status_code == 200


def test_retry_does_not_close_the_other_devices(client: TestClient, registered: dict):
    tablet = login(client).json()["refresh_token"]
    refresh(client, registered["refresh_token"])
    assert refresh(client, registered["refresh_token"]).status_code == 200

    assert refresh(client, tablet).status_code == 200


def test_retry_window(client: TestClient, db: Session, registered: dict):
    phone = registered["refresh_token"]
    window = get_settings().refresh_retry_seconds
    assert window == 30
    refresh(client, phone)

    rotated_ago(db, phone, window - 5)
    latest = refresh(client, phone)
    assert latest.status_code == 200

    # retrying did not restart the window
    rotated_at = stored_token(db, phone).revoked_at
    assert datetime.now(UTC) - rotated_at >= timedelta(seconds=window - 5)

    rotated_ago(db, phone, window)
    assert_rejected(refresh(client, phone))
    assert_rejected(refresh(client, latest.json()["refresh_token"]))  # treated as theft


def test_window_of_zero_means_no_retry(client: TestClient, registered: dict, monkeypatch):
    monkeypatch.setattr(get_settings(), "refresh_retry_seconds", 0)
    refresh(client, registered["refresh_token"])

    assert_rejected(refresh(client, registered["refresh_token"]))


def test_no_retry_once_the_new_token_was_used(client: TestClient, registered: dict):
    live = refresh_and_use(client, registered["refresh_token"])  # within the window

    assert_rejected(refresh(client, registered["refresh_token"]))
    assert_rejected(refresh(client, live))


def test_thief_retrying_in_the_window_is_detected_later(client: TestClient, registered: dict):
    phone = registered["refresh_token"]
    owner = refresh(client, phone).json()["refresh_token"]  # arrived, not used yet
    thief = refresh(client, phone).json()["refresh_token"]

    # the owner's next refresh reveals the theft and closes the thief's session too
    assert_rejected(refresh(client, owner))
    assert_rejected(refresh(client, thief))


def test_no_retry_after_logout(client: TestClient, registered: dict):
    phone = registered["refresh_token"]
    new = refresh(client, phone).json()["refresh_token"]
    client.post("/auth/logout", json={"refresh_token": new})

    assert_rejected(refresh(client, phone))


def test_a_logged_out_token_itself_cannot_be_retried(client: TestClient, registered: dict):
    client.post("/auth/logout", json={"refresh_token": registered["refresh_token"]})

    assert_rejected(refresh(client, registered["refresh_token"]))


def test_no_retry_after_a_password_reset(client: TestClient, outbox, registered: dict):
    phone = registered["refresh_token"]
    email = registered["user"]["email"]
    refresh(client, phone)
    client.post("/auth/forgot-password", json={"email": email})
    reset = client.post(
        "/auth/reset-password",
        json={"email": email, "code": last_code(outbox), "new_password": "another-long-one"},
    )
    assert reset.status_code == 200

    assert_rejected(refresh(client, phone))


def test_no_retry_when_the_replacement_is_gone(client: TestClient, db: Session, registered: dict):
    phone = registered["refresh_token"]
    new = refresh(client, phone).json()["refresh_token"]
    db.delete(stored_token(db, new))
    db.flush()
    db.expire_all()

    assert_rejected(refresh(client, phone))


def test_disabled_account_cannot_retry(client: TestClient, db: Session, registered: dict):
    refresh(client, registered["refresh_token"])
    db.get(User, registered["user"]["id"]).is_active = False
    db.flush()

    assert refresh(client, registered["refresh_token"]).status_code == 403


def test_admins_never_get_a_retry(client: TestClient, db: Session):
    admin = Admin(full_name="Admin", email="admin@example.com", password_hash="hash")
    db.add(admin)
    db.flush()
    old = token_service.issue_token_pair(db, admin.id, "admin").refresh_token
    new = client.post("/admin/auth/refresh", json={"refresh_token": old})
    assert new.status_code == 200

    assert_rejected(client.post("/admin/auth/refresh", json={"refresh_token": old}))
    assert_rejected(
        client.post("/admin/auth/refresh", json={"refresh_token": new.json()["refresh_token"]})
    )


def test_account_with_replaced_tokens_can_be_deleted(
    client: TestClient, db: Session, registered: dict
):
    live = refresh_and_use(client, registered["refresh_token"])
    access = refresh(client, live).json()["access_token"]

    response = client.request("DELETE", "/me", headers=bearer(access), json={"password": PASSWORD})

    assert response.status_code == 204
    assert db.scalar(select(RefreshToken.id)) is None


# ---------- Rejected tokens ----------


def test_expired_refresh_token_is_rejected(client: TestClient, db: Session, registered: dict):
    stored = db.scalar(
        select(RefreshToken).where(
            RefreshToken.token_hash == hash_token(registered["refresh_token"])
        )
    )
    stored.expires_at = datetime.now(UTC) - timedelta(seconds=1)
    db.flush()

    assert_rejected(refresh(client, registered["refresh_token"]))


def test_unknown_refresh_token_is_rejected(client: TestClient):
    assert_rejected(refresh(client, "made-up-token"))


def test_admin_refresh_token_does_not_work_for_users(client: TestClient, db: Session):
    admin = Admin(full_name="Admin", email="admin@example.com", password_hash="hash")
    db.add(admin)
    db.flush()
    admin_tokens = token_service.issue_token_pair(db, admin.id, "admin")

    assert_rejected(refresh(client, admin_tokens.refresh_token))


def test_disabled_account_cannot_refresh(client: TestClient, db: Session, registered: dict):
    db.get(User, registered["user"]["id"]).is_active = False
    db.flush()

    response = refresh(client, registered["refresh_token"])

    assert response.status_code == 403
    assert response.json()["error"]["code"] == "account_disabled"
