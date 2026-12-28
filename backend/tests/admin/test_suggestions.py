"""The review list: products users typed themselves."""

from datetime import UTC, datetime, timedelta

import pytest
from sqlalchemy import func, select

from app.controllers import admin_suggestions_controller
from app.db.session import SessionLocal
from app.models import AuditLog, Product, ProductSuggestion, User
from app.repositories import suggestion_repository
from app.repositories.ingredient_repository import SAFETY_LOCK
from tests.admin.conftest import headers
from tests.admin.test_products import NEW

URL = "/admin/suggestions"


@pytest.fixture
def as_mod(client, moderator):
    return lambda method, url, **kw: client.request(method, url, headers=headers(moderator), **kw)


@pytest.fixture
def people(db) -> list[User]:
    people = [
        User(full_name=f"Private Name {n}", email=f"private{n}@example.com", password_hash="x")
        for n in range(3)
    ]
    db.add_all(people)
    db.commit()
    return people


def typed(db, person: User, name: str, step="treat", days_ago=0) -> None:
    suggestion_repository.add(db, user_id=person.id, name=name, step_category=step)
    db.flush()
    newest = db.scalar(select(ProductSuggestion).order_by(ProductSuggestion.id.desc()).limit(1))
    newest.created_at = datetime.now(UTC) - timedelta(days=days_ago)
    db.commit()


def code(response) -> str:
    return response.json()["error"]["code"]


def test_only_admins(client, user_headers):
    for method, url in (("GET", URL), ("PATCH", f"{URL}/1")):
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401


def test_the_same_name_is_one_row_and_nobody_is_named(db, as_mod, people):
    typed(db, people[0], "Night Serum", days_ago=5)
    typed(db, people[0], "Day Cream", "moisturize", days_ago=3)
    typed(db, people[1], " night   SERUM", "cleanse", days_ago=1)

    response = as_mod("GET", URL)

    first, second = response.json()
    assert (first["name"], first["users"], first["step_category"]) == (
        "night SERUM", 2, "cleanse",
    )  # fmt: skip
    assert (second["name"], second["users"], second["status"]) == ("Day Cream", 1, "pending")
    assert "rivate" not in response.text and "user_id" not in response.text
    assert response.headers["Cache-Control"] == "no-store"


def test_typing_it_again_counts_once_and_a_deleted_account_still_counts(db, as_mod, people):
    for name in ("Night Serum", "night serum", "Night  Serum"):
        typed(db, people[0], name)
    typed(db, people[1], "Night Serum")
    db.delete(people[0])
    db.commit()
    (row,) = as_mod("GET", URL).json()
    assert row["users"] == 2


def test_a_rejected_name_does_not_come_back(db, as_mod, people):
    typed(db, people[0], "Night Serum")
    typed(db, people[1], "NIGHT serum")
    (row,) = as_mod("GET", URL).json()

    rejected = as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "rejected"})
    assert (rejected.json()["status"], rejected.json()["users"]) == ("rejected", 2)

    typed(db, people[0], "Night Serum")  # the routine is saved again
    typed(db, people[2], "night serum")  # somebody else types it
    (row,) = as_mod("GET", URL).json()
    assert (row["status"], row["users"]) == ("rejected", 3)

    back = as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "pending"})
    assert (back.json()["status"], back.json()["users"]) == ("pending", 3)
    entries = db.scalars(select(AuditLog).order_by(AuditLog.id)).all()
    assert [(e.action, e.details["before"], e.details["after"]) for e in entries] == [
        ("suggestion.updated", {"status": "pending"}, {"status": "rejected"}),
        ("suggestion.updated", {"status": "rejected"}, {"status": "pending"}),
    ]


def test_other_names_are_left_alone(db, as_mod, people):
    typed(db, people[0], "Night Serum")
    typed(db, people[0], "Night Serum 2")
    first = next(r for r in as_mod("GET", URL).json() if r["name"] == "Night Serum")
    as_mod("PATCH", f"{URL}/{first['id']}", json={"status": "rejected"})
    assert {r["name"]: r["status"] for r in as_mod("GET", URL).json()} == {
        "Night Serum": "rejected", "Night Serum 2": "pending",
    }  # fmt: skip


def test_nothing_changed_writes_nothing(db, as_mod, people):
    typed(db, people[0], "Night Serum")
    (row,) = as_mod("GET", URL).json()
    same = as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "pending"})
    assert same.status_code == 200
    assert db.scalar(select(func.count(AuditLog.id))) == 0


def test_an_unknown_one_and_a_wrong_status(db, as_mod, people):
    missing = as_mod("PATCH", f"{URL}/999999", json={"status": "rejected"})
    assert (missing.status_code, code(missing)) == (404, "suggestion_not_found")
    typed(db, people[0], "Night Serum")
    (row,) = as_mod("GET", URL).json()
    # "added" only comes with a saved product
    assert as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "added"}).status_code == 422


@pytest.mark.parametrize("status", ["pending", "rejected"])
def test_adding_it_to_the_products(db, as_mod, people, status):
    typed(db, people[0], "Gentle Gel")
    typed(db, people[1], "gentle gel")
    (row,) = as_mod("GET", URL).json()
    as_mod("PATCH", f"{URL}/{row['id']}", json={"status": status})

    made = as_mod("POST", "/admin/products", json=NEW | {"suggestion_id": row["id"]})

    assert made.status_code == 201
    typed(db, people[2], "Gentle Gel")  # typed again later: known already
    (row,) = as_mod("GET", URL).json()
    assert (row["status"], row["users"]) == ("added", 3)
    assert row["product"] == "Example Brand Gentle Gel"
    entry = db.scalar(select(AuditLog).where(AuditLog.action == "product.created"))
    assert entry.details["after"]["suggestion_id"] == row["id"]

    again = as_mod("POST", "/admin/products",
                   json=NEW | {"name": "Other", "suggestion_id": row["id"]})  # fmt: skip
    assert (again.status_code, code(again)) == (409, "suggestion_added")
    undone = as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "pending"})
    assert code(undone) == "suggestion_added"


def test_a_product_that_is_refused_leaves_the_suggestion_waiting(db, as_mod, people):
    typed(db, people[0], "Gentle Gel")
    (row,) = as_mod("GET", URL).json()
    count = db.scalar(select(func.count(Product.id)))
    wrong = NEW | {"suggestion_id": row["id"], "ingredients": [{"id": 999_999}]}
    assert as_mod("POST", "/admin/products", json=wrong).status_code == 422
    unknown = as_mod("POST", "/admin/products", json=NEW | {"suggestion_id": 999_999})
    assert (unknown.status_code, code(unknown)) == (404, "suggestion_not_found")
    assert as_mod("GET", URL).json()[0]["status"] == "pending"
    assert db.scalar(select(func.count(Product.id))) == count


def test_a_routine_being_saved_waits(db, as_mod, people, monkeypatch):
    """Or the same name, typed at that moment, would stay "waiting" beside the rejected one."""
    typed(db, people[0], "Night Serum")
    (row,) = as_mod("GET", URL).json()
    free = []
    record = admin_suggestions_controller.audit_service.record

    def look(*args, **kwargs):
        with SessionLocal() as other:
            free.append(other.scalar(select(func.pg_try_advisory_xact_lock_shared(SAFETY_LOCK))))
        record(*args, **kwargs)

    monkeypatch.setattr(admin_suggestions_controller.audit_service, "record", look)
    as_mod("PATCH", f"{URL}/{row['id']}", json={"status": "rejected"})
    assert free == [False]
