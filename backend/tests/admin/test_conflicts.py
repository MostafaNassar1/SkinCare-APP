"""Conflicts on the admin website: pairs of ingredients never used at the same time of a day."""

import time
from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor

import pytest
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.controllers import admin_conflicts_controller
from app.core.exceptions import AppError
from app.db.session import SessionLocal
from app.models import Admin, AuditLog, Ingredient, IngredientConflict
from app.schemas.admin_content import ConflictCreate
from app.services.weekdays import EVERY_DAY
from tests.admin.conftest import add_admin, headers
from tests.recommendations.conftest import add_scan
from tests.recommendations.test_save_routine import by_title, ingredient_id, save, top_picks

REASON = "Together they can sting."


def code(response) -> str:
    return response.json()["error"]["code"]


@pytest.fixture
def as_mod(client, moderator: Admin):
    return lambda method, url, **kw: client.request(method, url, headers=headers(moderator), **kw)


@pytest.fixture
def pair(db: Session) -> list[int]:
    """Two ingredients that are not in conflict."""
    return [ingredient_id(db, "Retinol"), ingredient_id(db, "Niacinamide")]


def add(call, ids: list[int], reason: str = REASON):
    return call("POST", "/admin/conflicts", json={"ingredient_ids": ids, "reason": reason})


def test_only_admins(client, user_headers):
    calls = (("GET", ""), ("POST", ""), ("PATCH", "/1"), ("DELETE", "/1"))
    for method, end in calls:
        url = f"/admin/conflicts{end}"
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401


def test_the_list_is_by_name(db, as_mod):
    response = as_mod("GET", "/admin/conflicts")
    pairs = [(c["first"]["name"].lower(), c["second"]["name"].lower()) for c in response.json()]
    assert len(pairs) == db.scalar(select(func.count(IngredientConflict.id))) == 32
    assert pairs == sorted(pairs)
    assert all(a < b for a, b in pairs)
    assert response.headers["Cache-Control"] == "no-store"


@pytest.mark.parametrize("order", [1, -1])
def test_adding_a_pair_in_any_order(db, as_mod, moderator, pair, order):
    made = add(as_mod, pair[::order], "  Together  they can sting ")
    assert made.status_code == 201
    assert [made.json()[k]["name"] for k in ("first", "second")] == ["Niacinamide", "Retinol"]
    assert made.json()["reason"] == REASON  # tidied into a sentence

    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id) == ("conflict.created", moderator.id)
    assert entry.details["label"] == "Niacinamide + Retinol"

    again = add(as_mod, pair[::-order])
    assert (again.status_code, code(again)) == (409, "conflict_exists")


def test_wrong_pairs_and_reasons(as_mod, pair):
    one, two = pair
    for ids in ([one, one], [one], [one, two, 1], []):
        assert add(as_mod, ids).status_code == 422
    for reason in ("", "  ", "x" * 301, "a\x00b"):
        assert add(as_mod, pair, reason).status_code == 422
    missing = add(as_mod, [one, 999999])
    assert (missing.status_code, code(missing)) == (404, "ingredient_not_found")


def test_changing_the_reason(db, as_mod, pair):
    url = f"/admin/conflicts/{add(as_mod, pair).json()['id']}"
    same = as_mod("PATCH", url, json={"reason": REASON})
    assert same.json()["reason"] == REASON
    assert db.scalar(select(func.count(AuditLog.id))) == 1  # only the creation

    changed = as_mod("PATCH", url, json={"reason": "Too strong!"})
    assert changed.json()["reason"] == "Too strong!"
    entry = db.scalars(select(AuditLog).order_by(AuditLog.id.desc())).first()
    assert (entry.details["before"], entry.details["after"]) == (
        {"reason": REASON}, {"reason": "Too strong!"},
    )  # fmt: skip
    assert as_mod("PATCH", url, json={"ingredient_ids": pair}).status_code == 422


def test_removing_one(db, as_mod, pair):
    url = f"/admin/conflicts/{add(as_mod, pair).json()['id']}"
    assert as_mod("DELETE", url).status_code == 204
    entry = db.scalars(select(AuditLog).order_by(AuditLog.id.desc())).first()
    assert (entry.action, entry.details["before"]) == ("conflict.deleted", {"reason": REASON})
    for method in ("DELETE", "PATCH"):
        gone = as_mod(method, url, json={"reason": "x"})
        assert (gone.status_code, code(gone)) == (404, "conflict_not_found")


def test_it_applies_at_the_next_save_and_not_before(db, as_mod, app_user, pair):
    add_scan(db, app_user, acne="mild", wrinkles="mild")
    own = {"product_id": None, "own_product_name": "My serum",
           "own_ingredient_ids": frozenset({pair[1]})}  # fmt: skip
    choices = top_picks(db, app_user, acne_treatment=own)  # niacinamide, beside the retinol
    old = save(db, app_user, choices)
    assert old.kept_apart == []

    made = add(as_mod, pair).json()

    db.expire_all()
    assert by_title(old.routine, "evening", "Acne Treatment").days_of_week == EVERY_DAY
    apart = {k.step_title: k.reason for k in save(db, app_user, choices).kept_apart}
    # the peptide serum of the catalogue holds niacinamide too
    assert apart == {"Acne Treatment": REASON, "Firming Serum": REASON}

    as_mod("DELETE", f"/admin/conflicts/{made['id']}")
    assert save(db, app_user, choices).kept_apart == []


# ---------- At the same moment (real transactions) ----------


@pytest.fixture
def real_admin() -> Generator[int, None, None]:
    with SessionLocal() as db:
        admin_id = add_admin(db, "Race Admin", "race2@example.com", "moderator").id
    yield admin_id
    with SessionLocal() as db:
        ids = db.scalars(select(AuditLog.target_id).where(AuditLog.admin_id == admin_id)).all()
        db.execute(delete(IngredientConflict).where(IngredientConflict.id.in_(ids)))
        db.execute(delete(AuditLog).where(AuditLog.admin_id == admin_id))
        db.execute(delete(Admin).where(Admin.id == admin_id))
        db.commit()


def test_the_same_pair_added_twice_at_once(real_admin, monkeypatch):
    record = admin_conflicts_controller.audit_service.record

    def slow_record(*args, **kwargs):  # keeps the first one open while the second arrives
        record(*args, **kwargs)
        time.sleep(0.4)

    monkeypatch.setattr(admin_conflicts_controller.audit_service, "record", slow_record)

    def create(names: tuple[str, str]) -> str:
        with SessionLocal() as db:
            ids = [db.scalar(select(Ingredient.id).where(Ingredient.name == n)) for n in names]
            data = ConflictCreate(ingredient_ids=ids, reason=REASON)
            try:
                admin_conflicts_controller.create(db, db.get(Admin, real_admin), data)
            except AppError as error:
                return error.code
        return "ok"

    with ThreadPoolExecutor(2) as pool:
        answers = pool.map(create, [("Retinol", "Niacinamide"), ("Niacinamide", "Retinol")])
        assert sorted(answers) == ["conflict_exists", "ok"]
