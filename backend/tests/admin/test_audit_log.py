"""Every change on the admin website is recorded, with the change itself (page 19)."""

from datetime import timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Admin, AuditLog
from app.repositories import audit_repository
from app.scripts.create_admin import NewAdmin, create_admin
from app.services import audit_service
from tests.admin.conftest import PASSWORD, headers

NEW = {"full_name": "New Admin", "email": "new@example.com", "role": "moderator"}
SECRETS = ("temporary-pass-1", "my-own-password-1", PASSWORD)


def entries(as_boss, query: str = "") -> list[dict]:
    response = as_boss("GET", f"/admin/audit-log{query}")
    assert response.status_code == 200, response.text
    return response.json()["entries"]


def test_the_whole_life_of_an_account(client: TestClient, db: Session, as_boss, boss: Admin):
    new = as_boss("POST", "/admin/admins", json=NEW | {"password": SECRETS[0]}).json()
    path = f"/admin/admins/{new['id']}"
    admin = db.get(Admin, new["id"])
    client.post(
        "/admin/auth/change-password",
        json={"current_password": SECRETS[0], "new_password": SECRETS[1]},
        headers=headers(admin),
    )
    as_boss("PATCH", path, json={"full_name": "Renamed", "role": "super_admin"})
    as_boss("PATCH", path, json={"is_active": False})
    as_boss("PATCH", path, json={"is_active": True})
    as_boss("PUT", f"{path}/password", json={"password": SECRETS[0]})

    log = entries(as_boss)[::-1]

    assert [(e["admin_name"], e["action"]) for e in log] == [
        ("Boss Admin", "admin.created"),
        ("Renamed", "admin.password_changed"),  # by themselves (under their present name)
        ("Boss Admin", "admin.updated"),
        ("Boss Admin", "admin.disabled"),
        ("Boss Admin", "admin.enabled"),
        ("Boss Admin", "admin.password_set"),
    ]
    assert log[0]["after"] == NEW
    assert log[2]["before"] == {"full_name": "New Admin", "role": "moderator"}
    assert log[2]["after"] == {"full_name": "Renamed", "role": "super_admin"}
    assert log[3]["before"] == {"is_active": True}
    assert {(e["area"], e["target_id"]) for e in log} == {("admins", new["id"])}

    # no password anywhere, neither in clear nor hashed
    stored = " ".join(str(row.details) for row in db.scalars(select(AuditLog)))
    assert not any(secret in stored for secret in SECRETS)
    assert "$2b$" not in stored


def test_nothing_changed_or_refused_is_not_recorded(as_boss, boss: Admin, moderator: Admin):
    as_boss("PATCH", f"/admin/admins/{moderator.id}", json={"role": "moderator"})
    as_boss("PATCH", f"/admin/admins/{boss.id}", json={"is_active": False})
    as_boss("PATCH", "/admin/admins/999999", json={"is_active": False})

    assert entries(as_boss) == []


def test_without_its_record_a_change_is_not_saved(
    as_boss, db: Session, moderator: Admin, monkeypatch
):
    def broken(*args, **kwargs):
        raise RuntimeError("the audit log cannot be written")

    monkeypatch.setattr(audit_repository, "add", broken)

    response = as_boss("PATCH", f"/admin/admins/{moderator.id}", json={"full_name": "Changed"})

    assert response.status_code == 500
    db.rollback()  # what closing the request's session does
    db.refresh(moderator)
    assert moderator.full_name == "Mod Admin"


@pytest.mark.parametrize("values", [{"password": "x"}, {"password_hash": "x"}])
def test_a_password_cannot_be_recorded(db: Session, boss: Admin, values):
    with pytest.raises(ValueError, match="password"):
        audit_service.record(
            db, boss, "admin.updated", area="admins", target_id=1, label="x", after=values
        )


def test_an_admin_made_with_the_script_is_recorded(as_boss, db: Session):
    create_admin(
        db, NewAdmin(full_name="Script Admin", email="script@example.com", password=PASSWORD)
    )

    [entry] = entries(as_boss)

    assert (entry["admin_id"], entry["admin_name"]) == (None, None)
    assert (entry["action"], entry["label"]) == ("admin.created", "Script Admin")
    assert db.query(Admin).filter_by(email="script@example.com").one().must_change_password is False


# ---------- Filters and pages ----------


@pytest.fixture
def history(db: Session, boss: Admin, moderator: Admin) -> None:
    """Oldest first: ids grow with the time."""
    for admin, action, area, label in [
        (boss, "rule.updated", "rules", "Anti-Aging Treatment"),
        (moderator, "product.updated", "products", "Foaming 100% Cleanser"),
        (moderator, "product.updated", "products", "Gel Cleanser"),
        (boss, "user.disabled", "users", "user #41"),
    ]:
        audit_service.record(db, admin, action, area=area, target_id=1, label=label)
    oldest = db.scalars(select(AuditLog).order_by(AuditLog.id)).first()
    oldest.created_at -= timedelta(days=40)
    db.commit()


@pytest.mark.parametrize(
    ("query", "labels"),
    [
        ("", ["user #41", "Gel Cleanser", "Foaming 100% Cleanser", "Anti-Aging Treatment"]),
        ("?area=products", ["Gel Cleanser", "Foaming 100% Cleanser"]),
        ("?days=30", ["user #41", "Gel Cleanser", "Foaming 100% Cleanser"]),
        ("?q=CLEANSER", ["Gel Cleanser", "Foaming 100% Cleanser"]),
        ("?q=%25", ["Foaming 100% Cleanser"]),  # % is a character, not "anything"
        ("?q=boss", ["user #41", "Anti-Aging Treatment"]),
        ("?q=disabled", ["user #41"]),
        ("?q=nothing-like-this", []),
    ],
)
def test_filters(as_boss, history, query, labels):
    assert [e["label"] for e in entries(as_boss, query)] == labels


def test_filter_by_admin(as_boss, history, moderator: Admin):
    names = {e["admin_name"] for e in entries(as_boss, f"?admin_id={moderator.id}")}
    assert names == {"Mod Admin"}


def test_pages(as_boss, history):
    first = as_boss("GET", "/admin/audit-log?limit=3").json()
    assert first["has_more"] is True
    last = as_boss(
        "GET", f"/admin/audit-log?limit=3&before_id={first['entries'][-1]['id']}"
    ).json()

    assert last["has_more"] is False
    assert len({e["id"] for e in first["entries"] + last["entries"]}) == 4


def test_the_log_is_read_only_and_not_cached(as_boss, history):
    first = entries(as_boss)[0]["id"]
    for method in ("POST", "PUT", "PATCH", "DELETE"):
        assert as_boss(method, "/admin/audit-log").status_code == 405
        assert as_boss(method, f"/admin/audit-log/{first}").status_code == 404
    assert as_boss("GET", "/admin/audit-log").headers["Cache-Control"] == "no-store"
