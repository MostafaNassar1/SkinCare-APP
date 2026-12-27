"""Admin accounts (page 18) and choosing one's own password."""

import time
from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.controllers import admin_accounts_controller
from app.core.exceptions import AppError
from app.db.session import SessionLocal
from app.models import Admin, AuditLog, RefreshToken
from app.models.choices import DASHBOARD_ROLES
from app.schemas.admin import AdminUpdate, DashboardRole
from tests.admin.conftest import PASSWORD, add_admin, headers, log_in

NEW = {
    "full_name": "New Admin",
    "email": "New@Example.com",
    "role": "moderator",
    "password": "temporary-pass-1",
}
OWN = "my-own-password-1"


def code(response) -> str:
    return response.json()["error"]["code"]


# ---------- Only super admins ----------


@pytest.mark.parametrize(
    ("method", "path", "body"),
    [
        ("GET", "/admin/admins", None),
        ("POST", "/admin/admins", NEW),
        ("PATCH", "/admin/admins/{id}", {"role": "super_admin"}),
        ("PUT", "/admin/admins/{id}/password", {"password": OWN}),
        ("GET", "/admin/audit-log", None),
    ],
)
def test_moderators_and_app_users_are_refused(
    client: TestClient, db: Session, moderator: Admin, user_headers, method, path, body
):
    path = path.format(id=moderator.id)

    as_moderator = client.request(method, path, json=body, headers=headers(moderator))
    assert (as_moderator.status_code, code(as_moderator)) == (403, "super_admin_required")
    assert client.request(method, path, json=body, headers=user_headers).status_code == 401
    assert client.request(method, path, json=body).status_code == 401
    assert db.query(Admin).count() == 1
    assert moderator.role == "moderator"


def test_the_roles_offered_are_the_ones_that_may_enter():
    assert set(DashboardRole.__args__) == set(DASHBOARD_ROLES)


# ---------- List and add ----------


def test_the_list_has_no_password_and_is_not_cached(as_boss, moderator: Admin):
    response = as_boss("GET", "/admin/admins")

    assert [a["full_name"] for a in response.json()] == ["Boss Admin", "Mod Admin"]
    assert "hash" not in response.text
    assert response.headers["Cache-Control"] == "no-store"


def test_a_new_admin_must_choose_their_own_password(client: TestClient, as_boss):
    created = as_boss("POST", "/admin/admins", json=NEW)
    assert created.status_code == 201
    assert created.json()["email"] == "new@example.com"

    session = log_in(client, NEW["email"], NEW["password"]).json()
    assert session["admin"]["must_change_password"] is True
    auth = {"Authorization": f"Bearer {session['access_token']}"}

    # nothing else opens, not even for a super admin (checked below), but the page knows who it is
    assert client.get("/admin/auth/me", headers=auth).json()["must_change_password"] is True
    changed = client.post(
        "/admin/auth/change-password",
        json={"current_password": NEW["password"], "new_password": OWN},
        headers=auth,
    )
    assert changed.status_code == 200

    assert log_in(client, NEW["email"], NEW["password"]).status_code == 401
    assert log_in(client, NEW["email"], OWN).json()["admin"]["must_change_password"] is False


def test_a_temporary_password_opens_no_page(client: TestClient, db: Session, boss: Admin):
    boss.must_change_password = True
    db.commit()

    response = client.get("/admin/admins", headers=headers(boss))

    assert (response.status_code, code(response)) == (403, "password_change_required")


def test_an_email_is_used_once(as_boss, db: Session):
    assert as_boss("POST", "/admin/admins", json=NEW).status_code == 201

    again = as_boss("POST", "/admin/admins", json=NEW | {"email": "NEW@example.com"})

    assert (again.status_code, code(again)) == (409, "email_taken")
    assert db.query(Admin).count() == 2


@pytest.mark.parametrize(
    "changes",
    [
        {"password": "eleven-char"},
        {"password": "a" * 73},
        {"role": "clinic_manager"},
        {"role": "owner"},
        {"email": "not-an-email"},
        {"full_name": "  "},
        {"is_active": True},  # unknown field
    ],
)
def test_wrong_new_admins_are_refused_without_echoing_the_password(as_boss, changes):
    response = as_boss("POST", "/admin/admins", json=NEW | changes)

    assert response.status_code == 422
    assert (NEW | changes)["password"] not in response.text


# ---------- Change ----------


def test_change_the_name_and_role(as_boss, moderator: Admin):
    body = {"full_name": "Better Name", "role": "super_admin"}

    response = as_boss("PATCH", f"/admin/admins/{moderator.id}", json=body)

    assert response.status_code == 200
    assert response.json() | body == response.json()


def test_disabling_ends_every_session_and_enabling_lets_them_in_again(
    client: TestClient, as_boss, moderator: Admin
):
    session = log_in(client, moderator.email).json()
    path = f"/admin/admins/{moderator.id}"

    assert as_boss("PATCH", path, json={"is_active": False}).json()["is_active"] is False

    assert code(client.get("/admin/auth/me", headers=headers(moderator))) == "account_disabled"
    assert code(log_in(client, moderator.email)) == "account_disabled"
    as_boss("PATCH", path, json={"is_active": True})
    refresh = client.post(
        "/admin/auth/refresh", json={"refresh_token": session["refresh_token"]}
    )
    assert refresh.status_code == 401  # the old session stays closed
    assert log_in(client, moderator.email).status_code == 200


@pytest.mark.parametrize(
    "body",
    [{"role": "moderator"}, {"is_active": False}, {"full_name": "X", "is_active": False}],
)
def test_nobody_disables_or_demotes_themselves(as_boss, db: Session, boss: Admin, body):
    response = as_boss("PATCH", f"/admin/admins/{boss.id}", json=body)

    assert (response.status_code, code(response)) == (409, "own_account")
    db.rollback()
    db.refresh(boss)
    assert (boss.role, boss.is_active, boss.full_name) == ("super_admin", True, "Boss Admin")


def test_changing_ones_own_name_is_allowed(as_boss, boss: Admin):
    body = {"full_name": "Boss Two", "role": "super_admin"}  # the role as it is: no change
    assert as_boss("PATCH", f"/admin/admins/{boss.id}", json=body).status_code == 200


@pytest.mark.parametrize("body", [{"role": None}, {"email": "other@example.com"}])
def test_nulls_and_the_email_are_refused(as_boss, moderator: Admin, body):
    assert as_boss("PATCH", f"/admin/admins/{moderator.id}", json=body).status_code == 422


def test_unknown_admin(as_boss):
    for method, path, body in [
        ("PATCH", "/admin/admins/999999", {"role": "moderator"}),
        ("PUT", "/admin/admins/999999/password", {"password": OWN}),
    ]:
        response = as_boss(method, path, json=body)
        assert (response.status_code, code(response)) == (404, "admin_not_found")


# ---------- Two super admins disabling each other at the same moment (real connections) ----------


@pytest.fixture
def two_bosses(test_database) -> Generator[tuple[int, int], None, None]:
    with SessionLocal() as db:
        ids = tuple(
            add_admin(db, name, f"{name}@example.com", "super_admin").id for name in ("one", "two")
        )
    yield ids
    with SessionLocal() as db:
        db.execute(delete(AuditLog).where(AuditLog.admin_id.in_(ids)))
        db.execute(delete(Admin).where(Admin.id.in_(ids)))
        db.commit()


def test_two_super_admins_cannot_disable_each_other(two_bosses, monkeypatch):
    one, two = two_bosses
    record = admin_accounts_controller.audit_service.record

    def slow_record(*args, **kwargs):  # keeps the first change open while the second arrives
        time.sleep(0.4)
        record(*args, **kwargs)

    monkeypatch.setattr(admin_accounts_controller.audit_service, "record", slow_record)

    def disable(actor_id: int, target_id: int) -> str:
        with SessionLocal() as db:
            actor = db.get(Admin, actor_id)  # active when the request starts
            time.sleep(0.1)
            try:
                admin_accounts_controller.update(
                    db, actor, target_id, AdminUpdate(is_active=False)
                )
            except AppError as error:
                return error.code
        return "ok"

    with ThreadPoolExecutor(2) as pool:
        answers = list(pool.map(disable, [one, two], [two, one]))

    assert sorted(answers) == ["account_disabled", "ok"]
    with SessionLocal() as db:
        active = db.scalars(select(Admin).where(Admin.id.in_(two_bosses), Admin.is_active)).all()
        assert len(active) == 1


# ---------- Passwords ----------


def test_a_forgotten_password(client: TestClient, as_boss, moderator: Admin):
    session = log_in(client, moderator.email).json()
    for _ in range(5):
        locked = log_in(client, moderator.email, "forgotten-it")
    assert locked.status_code == 429
    path = f"/admin/admins/{moderator.id}/password"

    assert as_boss("PUT", path, json={"password": "temporary-pass-1"}).status_code == 204

    refresh = client.post(
        "/admin/auth/refresh", json={"refresh_token": session["refresh_token"]}
    )
    assert refresh.status_code == 401
    # the lock is lifted, and the password is temporary
    login = log_in(client, moderator.email, "temporary-pass-1")
    assert login.json()["admin"]["must_change_password"] is True


def test_a_super_admin_uses_change_password_for_themselves(as_boss, boss: Admin):
    response = as_boss("PUT", f"/admin/admins/{boss.id}/password", json={"password": OWN})
    assert (response.status_code, code(response)) == (409, "own_account")


def change_own(client: TestClient, admin: Admin, current: str, new: str = OWN):
    body = {"current_password": current, "new_password": new}
    return client.post("/admin/auth/change-password", json=body, headers=headers(admin))


def test_changing_ones_password_ends_the_other_sessions(
    client: TestClient, db: Session, moderator: Admin
):
    other = log_in(client, moderator.email).json()["refresh_token"]

    mine = change_own(client, moderator, PASSWORD).json()

    live = db.scalars(select(RefreshToken).where(RefreshToken.revoked_at.is_(None))).all()
    assert len(live) == 1
    refreshed = client.post("/admin/auth/refresh", json={"refresh_token": mine["refresh_token"]})
    assert refreshed.status_code == 200
    old = client.post("/admin/auth/refresh", json={"refresh_token": other})
    assert old.status_code == 401


def test_the_current_password_is_needed_and_guesses_are_limited(
    client: TestClient, moderator: Admin
):
    codes = [code(change_own(client, moderator, "wrong")) for _ in range(5)]

    assert codes == ["reauthentication_failed"] * 4 + ["login_locked"]
    assert log_in(client, moderator.email).status_code == 429


def test_the_new_password_must_be_new_and_long(client: TestClient, moderator: Admin):
    assert code(change_own(client, moderator, PASSWORD, PASSWORD)) == "same_password"
    assert change_own(client, moderator, PASSWORD, "short").status_code == 422
    assert log_in(client, moderator.email).status_code == 200
