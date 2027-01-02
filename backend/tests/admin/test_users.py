"""App users on the admin website (pages 15-16): account data only, and disabling an account."""

from datetime import UTC, date, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event, func, select
from sqlalchemy.orm import Session

from app.core.security import create_access_token, hash_password
from app.models import Admin, AuditLog, Notification, RefreshToken, User, UserDevice, UserProfile
from app.repositories import audit_repository
from app.services import notification_service
from tests.admin.conftest import headers
from tests.recommendations.conftest import add_scan

PASSWORD = "long-enough-1"
ACCOUNT = {
    "id", "full_name", "email", "email_verified", "signed_up_with", "created_at", "is_active",
    "scans",
}  # fmt: skip


def add_user(db: Session, name: str, email: str, *, days_ago: int = 0, **values) -> User:
    user = User(
        **{
            "full_name": name,
            "email": email,
            "password_hash": hash_password(PASSWORD),
            "email_verified": True,
            "created_at": datetime(2026, 12, 20, tzinfo=UTC) - timedelta(days=days_ago),
            "profile": UserProfile(),
        }
        | values
    )
    db.add(user)
    db.commit()
    return user


@pytest.fixture
def aya(db: Session) -> User:
    return add_user(db, "Aya Haddad", "aya@example.com")


def names(as_boss, query: str = "") -> list[str]:
    response = as_boss("GET", f"/admin/users{query}")
    assert response.status_code == 200, response.text
    return [u["full_name"] for u in response.json()["users"]]


def switch(as_boss, user: User, is_active: bool):
    return as_boss("PATCH", f"/admin/users/{user.id}", json={"is_active": is_active})


def log_in(client: TestClient, user: User):
    return client.post("/auth/login", json={"email": user.email, "password": PASSWORD})


# --- what an admin can see ---


def test_one_account(as_boss, db: Session, aya: User):
    add_scan(db, aya, acne="mild")
    add_scan(db, aya)
    add_scan(db, add_user(db, "Somebody Else", "else@example.com"))
    db.commit()

    response = as_boss("GET", f"/admin/users/{aya.id}")

    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    body = response.json()
    assert datetime.fromisoformat(body.pop("created_at")) == datetime(2026, 12, 20, tzinfo=UTC)
    assert body == {
        "id": aya.id,
        "full_name": "Aya Haddad",
        "email": "aya@example.com",
        "email_verified": True,
        "signed_up_with": "email",
        "is_active": True,
        "scans": 2,
    }


def test_private_data_never_leaves_the_server(as_boss, db: Session, aya: User):
    aya.phone_number = "+96170123456"
    aya.date_of_birth = date(1999, 7, 13)
    aya.gender = "female"
    aya.last_latitude, aya.last_longitude = 33.89, 35.5
    aya.profile_picture_url = "https://pictures.example/aya.jpg"
    aya.profile.skin_type = "combination"
    aya.profile.is_pregnant_or_breastfeeding = True
    aya.profile.other_allergies_notes = "allergy-note"
    aya.profile.skin_notes = "skin-note"
    scan = add_scan(db, aya, acne="severe")
    scan.image_public_id = "private-photo"
    db.commit()

    one = as_boss("GET", f"/admin/users/{aya.id}")
    many = as_boss("GET", "/admin/users")
    changed = switch(as_boss, aya, False)

    assert set(one.json()) == ACCOUNT
    assert set(many.json()["users"][0]) == ACCOUNT
    assert set(changed.json()) == ACCOUNT
    private = (
        "70123456", "1999", "female", "33.89", "aya.jpg", "combination", "pregnan",
        "allergy-note", "skin-note", "acne", "severe", "private-photo", "$2b$",
    )  # fmt: skip
    for answer in (one, many, changed):
        assert not [word for word in private if word in answer.text]


def test_newest_first_page_by_page(as_boss, db: Session):
    for number in range(5):
        add_user(db, f"User {number}", f"u{number}@example.com", days_ago=number)

    first = as_boss("GET", "/admin/users?limit=2").json()
    last = as_boss("GET", "/admin/users?limit=2&offset=4").json()

    assert [u["full_name"] for u in first["users"]] == ["User 0", "User 1"]
    assert [u["full_name"] for u in last["users"]] == ["User 4"]
    assert first["total"] == last["total"] == 5


def test_accounts_of_the_same_moment_are_never_shown_twice(as_boss, db: Session):
    ids = [add_user(db, "Same", f"same{n}@example.com").id for n in range(4)]

    pages = [as_boss("GET", f"/admin/users?limit=1&offset={n}").json() for n in range(4)]

    assert [page["users"][0]["id"] for page in pages] == ids[::-1]


def test_search(as_boss, db: Session, aya: User):
    add_user(db, "Karim Haddad", "karim_h@example.com", days_ago=1)
    other = add_user(db, "Lina 100%", "lina@other.com", days_ago=2)

    assert names(as_boss, "?q=HADDAD") == ["Aya Haddad", "Karim Haddad"]
    assert names(as_boss, "?q=haddad karim") == ["Karim Haddad"]  # every word, in any order
    assert names(as_boss, "?q=OTHER.com") == ["Lina 100%"]
    assert names(as_boss, "?q=%25") == ["Lina 100%"]  # a percent sign is only a percent sign
    assert names(as_boss, "?q=_") == ["Karim Haddad"]
    assert names(as_boss, f"?q=%23{other.id}") == ["Lina 100%"]  # "#41" from the audit log
    assert names(as_boss, "?q=%2399999999999999") == []
    assert names(as_boss, "?q=%23") == []
    assert names(as_boss, "?q=nobody") == []
    assert len(names(as_boss, "?q=%20")) == 3
    assert as_boss("GET", "/admin/users?q=haddad&limit=1").json()["total"] == 2


def test_filter_by_status(as_boss, db: Session, aya: User):
    add_user(db, "Blocked", "blocked@example.com", is_active=False)

    assert names(as_boss, "?status=disabled") == ["Blocked"]
    assert names(as_boss, "?status=active") == ["Aya Haddad"]
    assert len(names(as_boss)) == 2
    assert as_boss("GET", "/admin/users?status=disabled").json()["total"] == 1
    assert as_boss("GET", "/admin/users?status=other").status_code == 422


def test_a_google_account(as_boss, db: Session):
    user = add_user(
        db, "Goo", "goo@example.com", password_hash=None, google_sub="secret-sub",
        auth_provider="google",
    )  # fmt: skip

    response = as_boss("GET", f"/admin/users/{user.id}")

    assert response.json()["signed_up_with"] == "google"
    assert "secret-sub" not in response.text


def test_nobody_by_that_number(as_boss):
    for method, body in (("GET", None), ("PATCH", {"is_active": False})):
        response = as_boss(method, "/admin/users/999999", json=body)
        assert response.status_code == 404
        assert response.json()["error"]["code"] == "user_not_found"


# --- who may do what ---


def test_a_moderator_sees_users_but_cannot_disable_them(
    client: TestClient, db: Session, moderator: Admin, aya: User
):
    path = f"/admin/users/{aya.id}"
    assert client.get("/admin/users", headers=headers(moderator)).status_code == 200
    assert client.get(path, headers=headers(moderator)).status_code == 200

    response = client.patch(path, json={"is_active": False}, headers=headers(moderator))

    assert response.status_code == 403
    assert response.json()["error"]["code"] == "super_admin_required"
    db.refresh(aya)
    assert aya.is_active


def test_only_admins_get_in(client: TestClient, aya: User):
    app_user = {"Authorization": f"Bearer {create_access_token(aya.id, 'user')}"}
    path = f"/admin/users/{aya.id}"
    for auth in ({}, app_user):
        assert client.get("/admin/users", headers=auth).status_code == 401
        assert client.get(path, headers=auth).status_code == 401
        assert client.patch(path, json={"is_active": False}, headers=auth).status_code == 401


def test_nothing_else_can_be_changed(as_boss, db: Session, aya: User):
    path = f"/admin/users/{aya.id}"
    for body in ({"is_active": False, "email": "x@example.com"}, {"full_name": "X"}, {}):
        assert as_boss("PATCH", path, json=body).status_code == 422
    db.refresh(aya)
    assert (aya.email, aya.full_name, aya.is_active) == ("aya@example.com", "Aya Haddad", True)


# --- disabling and enabling ---


def test_disabled_is_logged_out_at_once_and_enabled_comes_back(
    client: TestClient, as_boss, aya: User
):
    session = log_in(client, aya).json()
    phone = {"Authorization": f"Bearer {session['access_token']}"}
    assert client.get("/me/profile", headers=phone).status_code == 200

    response = switch(as_boss, aya, False)

    assert response.status_code == 200 and response.json()["is_active"] is False
    refused = [
        client.get("/me/profile", headers=phone),
        log_in(client, aya),
    ]
    assert [r.json()["error"]["code"] for r in refused] == ["account_disabled"] * 2
    old = {"refresh_token": session["refresh_token"]}
    assert client.post("/auth/refresh", json=old).status_code in (401, 403)

    assert switch(as_boss, aya, True).json()["is_active"] is True
    assert client.post("/auth/refresh", json=old).status_code == 401  # the old session is over
    assert log_in(client, aya).status_code == 200


def test_disabling_ends_only_this_users_sessions(
    client: TestClient, as_boss, db: Session, aya: User
):
    other = add_user(db, "Other", "other@example.com")
    for user in (aya, aya, other):
        log_in(client, user)

    switch(as_boss, aya, False)

    def open_sessions(user: User) -> int:
        return db.scalar(
            select(func.count())
            .select_from(RefreshToken)
            .where(RefreshToken.user_id == user.id, RefreshToken.revoked_at.is_(None))
        )

    assert (open_sessions(aya), open_sessions(other)) == (0, 1)


def test_disabling_deletes_nothing(as_boss, db: Session, aya: User):
    add_scan(db, aya, acne="mild")
    db.add(UserDevice(user_id=aya.id, fcm_token="phone", platform="android"))
    db.commit()

    assert switch(as_boss, aya, False).json()["scans"] == 1
    assert switch(as_boss, aya, True).json()["scans"] == 1
    assert db.scalar(select(func.count()).select_from(UserDevice)) == 1


def test_a_short_email_says_what_happened(as_boss, aya: User, outbox):
    switch(as_boss, aya, False)
    switch(as_boss, aya, True)

    assert [(e.to, e.subject) for e in outbox] == [
        ("aya@example.com", "Your SkinCare account was disabled"),
        ("aya@example.com", "Your SkinCare account is enabled again"),
    ]
    assert "Hi Aya Haddad" in outbox[0].text and "Nothing was deleted" in outbox[0].text
    assert "Nothing was deleted" in outbox[0].html
    assert "You can log in" in outbox[1].text


def test_the_name_cannot_put_html_in_the_email(as_boss, db: Session, outbox):
    user = add_user(db, "<a href='x'>Win</a>", "html@example.com")

    switch(as_boss, user, False)

    assert "<a href" not in outbox[0].html and "&lt;a href" in outbox[0].html


def test_the_same_status_again_does_nothing(as_boss, db: Session, aya: User, outbox):
    assert switch(as_boss, aya, True).status_code == 200
    assert switch(as_boss, aya, False).status_code == 200
    assert switch(as_boss, aya, False).json()["is_active"] is False

    assert len(outbox) == 1
    assert db.scalar(select(func.count()).select_from(AuditLog)) == 1


def test_the_audit_log_names_the_user_by_number_only(as_boss, db: Session, aya: User):
    switch(as_boss, aya, False)
    switch(as_boss, aya, True)

    page = as_boss("GET", "/admin/audit-log?area=users")
    enabled, disabled = page.json()["entries"]

    assert (disabled["action"], enabled["action"]) == ("user.disabled", "user.enabled")
    assert disabled["label"] == f"User #{aya.id}" and disabled["target_id"] == aya.id
    assert (disabled["before"], disabled["after"]) == ({"is_active": True}, {"is_active": False})
    assert (enabled["before"], enabled["after"]) == ({"is_active": False}, {"is_active": True})
    assert "Aya" not in page.text and "aya@" not in page.text


def test_without_its_record_nothing_changes(as_boss, db: Session, aya: User, outbox, monkeypatch):
    def broken(*args, **kwargs):
        raise RuntimeError("the audit log cannot be written")

    monkeypatch.setattr(audit_repository, "add", broken)

    assert switch(as_boss, aya, False).status_code == 500

    db.rollback()  # what closing the request's session does
    db.refresh(aya)
    assert aya.is_active and outbox == []


def test_an_unconfirmed_account_cannot_be_disabled(as_boss, db: Session, outbox):
    """It is deleted after 24 hours, and the block with it: the same email could sign up again."""
    user = add_user(db, "New", "new@example.com", email_verified=False)

    response = switch(as_boss, user, False)

    assert response.status_code == 409
    assert response.json()["error"]["code"] == "email_not_confirmed"
    db.refresh(user)
    assert user.is_active and outbox == []


def test_an_unconfirmed_account_can_still_be_enabled(as_boss, db: Session):
    user = add_user(db, "Old", "old@example.com", email_verified=False, is_active=False)

    assert switch(as_boss, user, True).json()["is_active"] is True


def test_a_disabled_account_gets_around_nothing(
    client: TestClient, as_boss, db: Session, aya: User, outbox, fake_google
):
    switch(as_boss, aya, False)
    outbox.clear()

    sign_up = {"full_name": "Aya", "email": "AYA@example.com", "password": "another-pass-1"}
    assert client.post("/auth/register", json=sign_up).status_code == 409
    client.post("/auth/forgot-password", json={"email": aya.email})
    token = fake_google.token(email=aya.email)
    google = client.post("/auth/google", json={"id_token": token})

    assert google.json()["error"]["code"] == "account_disabled"
    assert outbox == []  # no code to reset the password with
    db.refresh(aya)
    assert not aya.is_active and aya.google_sub is None


def test_no_push_while_disabled(as_boss, db: Session, aya: User, fake_fcm):
    """A paused step is still told to everybody it concerns: the inbox keeps it for later."""
    db.add(UserDevice(user_id=aya.id, fcm_token="aya-phone", platform="android"))
    db.commit()

    def tell() -> None:
        note = notification_service.notify(
            db, user_id=aya.id, type="routine_paused", message="A step was paused."
        )
        db.commit()
        notification_service.push_all(db, [note])

    switch(as_boss, aya, False)
    tell()
    assert fake_fcm.sent == []
    assert db.scalar(select(func.count()).select_from(Notification)) == 1

    switch(as_boss, aya, True)
    tell()
    assert [token for token, _ in fake_fcm.sent] == ["aya-phone"]


def test_the_account_is_locked_while_it_changes(as_boss, db: Session, aya: User):
    """Two admins at the same moment: the second waits, then sees there is nothing left to do."""
    statements: list[str] = []
    engine = db.get_bind()
    listen = ("before_cursor_execute", lambda *args: statements.append(args[2]))
    event.listen(engine, *listen)
    try:
        switch(as_boss, aya, False)
    finally:
        event.remove(engine, *listen)

    lock = next(s for s in statements if "FROM users" in s and "FOR UPDATE" in s)
    locked = statements.index(lock)
    changed = next(i for i, sql in enumerate(statements) if sql.startswith("UPDATE users"))
    assert locked < changed
