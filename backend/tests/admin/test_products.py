"""Products on the admin website, and what a change of their contents does to saved routines."""

from datetime import date, timedelta

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.controllers import admin_products_controller
from app.db.session import SessionLocal
from app.models import (
    AuditLog,
    ConcernRecommendationMapping,
    Ingredient,
    Notification,
    Product,
    ProductIngredient,
    RoutineStepPause,
    RuleProduct,
    User,
    UserAllergy,
)
from app.repositories.ingredient_repository import SAFETY_LOCK
from app.repositories.routine_pause_repository import paused_steps
from app.services import recommendation_service
from tests.admin.conftest import headers
from tests.admin.test_ingredients import user_with

URL = "/admin/products"
NEW = {
    "brand": "Example Brand",
    "name": "Gentle Gel",
    "step_category": "cleanse",
    "directions": "Massage on a wet face, rinse.",
    "inci_list": "Aqua, Glycerin,\nNiacinamide",
    "ingredients": [],
    "suitable_for_sensitive": False,
    "source_url": "https://example.com/gentle-gel",
    "checked_on": "2026-10-28",
}


def code(response) -> str:
    return response.json()["error"]["code"]


def paused(db: Session, person: User) -> list[str]:
    db.expire_all()
    return [s.title for s in paused_steps(db, person.id, "safety")]


def path(product: Product) -> str:
    return f"{URL}/{product.id}"


@pytest.fixture
def ids(db: Session) -> dict[str, int]:
    return {name: i for i, name in db.execute(select(Ingredient.id, Ingredient.name))}


@pytest.fixture
def as_mod(client, moderator):
    return lambda method, url, **kw: client.request(method, url, headers=headers(moderator), **kw)


@pytest.fixture
def serum(db: Session, ids) -> Product:
    """A product no rule uses, with Niacinamide 10%."""
    values = NEW | {"checked_on": date(2026, 10, 28), "step_category": "treat"}
    del values["ingredients"]
    product = Product(**values)
    db.add(product)
    db.flush()
    db.add(
        ProductIngredient(
            product_id=product.id, ingredient_id=ids["Niacinamide"], concentration="10%"
        )
    )
    db.commit()
    return product


def holds(*ingredient_ids: int) -> dict:
    return {"ingredients": [{"id": i} for i in ingredient_ids]}


# ---------- Who may ----------


def test_only_admins(client, user_headers, serum):
    for method, url in (("GET", URL), ("POST", URL), ("PATCH", path(serum))):
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401


def test_a_moderator_may_only_make_a_product_stricter(db, as_mod, as_boss, serum, ids):
    niacinamide, retinol = ids["Niacinamide"], ids["Retinol"]
    assert as_mod("PATCH", path(serum), json=holds(niacinamide, retinol)).status_code == 200
    # one swapped for another is a removal too
    for less_strict in (holds(niacinamide), holds(niacinamide, ids["Peptides"]), holds(),
                        {"suitable_for_sensitive": True}):  # fmt: skip
        refused = as_mod("PATCH", path(serum), json=less_strict | {"confirm": True})
        assert (refused.status_code, code(refused)) == (403, "super_admin_required")
    db.expire_all()
    assert serum.suitable_for_sensitive is False

    assert as_boss("PATCH", path(serum), json=holds(niacinamide)).status_code == 200
    assert as_boss("PATCH", path(serum), json={"suitable_for_sensitive": True}).status_code == 200
    stricter = as_mod("PATCH", path(serum), json={"suitable_for_sensitive": False})
    assert stricter.json()["product"]["suitable_for_sensitive"] is False


# ---------- List, add, edit ----------


def test_the_list(db, as_mod):
    response = as_mod("GET", URL)
    items = {i["name"]: i for i in response.json()}
    assert len(items) == db.scalar(select(func.count(Product.id)))
    assert [(i["brand"], i["name"]) for i in response.json()] == list(
        db.execute(select(Product.brand, Product.name).order_by(Product.brand, Product.name))
    )
    niacin = items["The Niacinamide 15 Serum"]
    assert "Niacinamide" in {i["name"] for i in niacin["ingredients"]}
    assert response.headers["Cache-Control"] == "no-store"


def test_only_active_rules_are_counted(db, as_mod):
    rule = db.scalar(select(ConcernRecommendationMapping).join(RuleProduct).where(
        ConcernRecommendationMapping.is_active).limit(1))  # fmt: skip
    product_id = db.scalar(
        select(RuleProduct.product_id).where(RuleProduct.mapping_id == rule.id).limit(1)
    )

    def rules() -> int:
        return next(i["rules"] for i in as_mod("GET", URL).json() if i["id"] == product_id)

    before = rules()
    assert before >= 1
    rule.is_active = False
    db.commit()
    assert rules() == before - 1


def test_adding_one(db, as_mod, moderator, ids):
    contents = [{"id": ids["Retinol"], "concentration": " 0.3% "}, {"id": ids["Ceramides"]}]
    made = as_mod("POST", URL, json=NEW | {"name": " Gentle   Gel ", "ingredients": contents})
    assert made.status_code == 201
    assert made.json() | {"id": 0} == NEW | {
        "id": 0, "image_url": None, "is_active": True, "rules": 0,
        "ingredients": [
            {"id": ids["Ceramides"], "name": "Ceramides", "concentration": None},
            {"id": ids["Retinol"], "name": "Retinol", "concentration": "0.3%"},
        ],
    }  # fmt: skip
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id, entry.target_table, entry.details["label"]) == (
        "product.created", moderator.id, "products", "Example Brand Gentle Gel",
    )  # fmt: skip
    assert entry.details["after"]["ingredients"] == ["Ceramides", "Retinol 0.3%"]

    twice = as_mod("POST", URL, json=NEW | {"brand": "EXAMPLE brand", "name": "gentle gel"})
    assert (twice.status_code, code(twice)) == (409, "product_exists")
    assert as_mod("POST", URL, json=NEW | {"brand": "Another"}).status_code == 201


def test_a_new_product_is_offered_to_nobody_until_a_rule_uses_it(db, as_mod, app_user):
    made = as_mod("POST", URL, json=NEW).json()
    proposal = recommendation_service.propose(db, app_user, {})
    assert proposal.steps
    assert made["id"] not in {p.id for step in proposal.steps for p in step.candidates}


@pytest.mark.parametrize(
    "wrong",
    [{"brand": " "}, {"name": "x" * 201}, {"step_category": "tone"}, {"directions": " \n"},
     {"inci_list": ""}, {"inci_list": "a\x00b"}, {"source_url": "http://example.com"},
     {"source_url": "javascript:alert(1)"}, {"source_url": "https://exa mple.com"},
     {"checked_on": (date.today() + timedelta(days=2)).isoformat()}, {"image_url": "https://x.y"},
     {"ingredients": [{"id": 1}, {"id": 1}]}, {"ingredients": None}],
)  # fmt: skip
def test_wrong_values_are_refused(as_mod, wrong):
    assert as_mod("POST", URL, json=NEW | wrong).status_code == 422


def test_the_contents_must_be_sent(as_mod):
    for field in ("ingredients", "suitable_for_sensitive"):  # never guessed: they are safety data
        without = {k: v for k, v in NEW.items() if k != field}
        assert as_mod("POST", URL, json=without).status_code == 422


def test_an_unknown_ingredient(db, as_mod, serum, ids):
    count = db.scalar(select(func.count(Product.id)))
    made = as_mod("POST", URL, json=NEW | {"brand": "Another"} | holds(999_999))
    assert (made.status_code, code(made)) == (422, "unknown_ingredient")
    changed = as_mod("PATCH", path(serum), json=holds(ids["Niacinamide"], 999_999))
    assert (changed.status_code, code(changed)) == (422, "unknown_ingredient")
    assert db.scalar(select(func.count(Product.id))) == count


def test_editing_keeps_what_is_not_sent(db, as_mod, serum):
    answer = as_mod("PATCH", path(serum), json={"name": "Night Gel", "checked_on": "2026-12-01"})
    product = answer.json()["product"]
    assert (product["name"], product["checked_on"]) == ("Night Gel", "2026-12-01")
    assert (product["brand"], product["inci_list"]) == (NEW["brand"], NEW["inci_list"])
    assert [i["concentration"] for i in product["ingredients"]] == ["10%"]
    entry = db.scalar(select(AuditLog))
    assert entry.details["before"] == {"name": "Gentle Gel", "checked_on": "2026-10-28"}
    assert entry.details["after"] == {"name": "Night Gel", "checked_on": "2026-12-01"}


def test_a_new_concentration_is_a_change_anyone_may_make(db, as_mod, serum, ids):
    user_with(db, serum)
    new = {"ingredients": [{"id": ids["Niacinamide"], "concentration": "12%"}]}
    answer = as_mod("PATCH", path(serum), json=new).json()
    assert answer["impact"] is None
    assert answer["product"]["ingredients"][0]["concentration"] == "12%"
    details = db.scalar(select(AuditLog)).details
    assert details["before"] == {"ingredients": ["Niacinamide 10%"]}
    assert details["after"] == {"ingredients": ["Niacinamide 12%"]}


def test_nothing_changed_writes_nothing(db, as_mod, serum, ids):
    same = {"name": "Gentle Gel", "is_active": True, "confirm": True,
            "ingredients": [{"id": ids["Niacinamide"], "concentration": "10%"}]}  # fmt: skip
    assert as_mod("PATCH", path(serum), json=same).status_code == 200
    assert db.scalar(select(func.count(AuditLog.id))) == 0


def test_a_taken_name_a_null_and_an_unknown_one(as_mod, serum):
    as_mod("POST", URL, json=NEW | {"name": "Taken"})
    assert code(as_mod("PATCH", path(serum), json={"name": "TAKEN"})) == "product_exists"
    own = as_mod("PATCH", path(serum), json={"name": "GENTLE GEL"})  # its own name: not "taken"
    assert own.status_code == 200
    assert as_mod("PATCH", path(serum), json={"name": None}).status_code == 422
    missing = as_mod("PATCH", f"{URL}/999999", json={"name": "X"})
    assert (missing.status_code, code(missing)) == (404, "product_not_found")


# ---------- Rules ----------


@pytest.fixture
def rule(db: Session, serum: Product) -> ConcernRecommendationMapping:
    """A rule that offers only the serum."""
    rule = ConcernRecommendationMapping(
        step_category="treat", step_title="Glow Treatment", product_type="Serum"
    )
    db.add(rule)
    db.flush()
    db.add(RuleProduct(mapping_id=rule.id, product_id=serum.id, rank=1))
    db.commit()
    return rule


@pytest.mark.parametrize("active", [True, False])
def test_the_step_cannot_change_while_a_rule_uses_the_product(db, as_boss, serum, rule, active):
    rule.is_active = active
    db.commit()
    refused = as_boss("PATCH", path(serum), json={"step_category": "cleanse"})
    assert (refused.status_code, code(refused)) == (409, "product_in_rule")
    db.delete(rule)
    db.commit()
    assert as_boss("PATCH", path(serum), json={"step_category": "cleanse"}).status_code == 200


def test_the_last_product_of_a_rule_cannot_be_retired(db, as_mod, serum, rule):
    refused = as_mod("PATCH", path(serum), json={"is_active": False})
    assert (refused.status_code, code(refused)) == (409, "last_product_of_rule")
    assert refused.json()["error"]["details"] == {"rules": ["Glow Treatment"]}

    other = db.scalar(select(Product).where(Product.id != serum.id).limit(1))
    other.is_active = False  # a retired one does not count
    db.add(RuleProduct(mapping_id=rule.id, product_id=other.id, rank=2))
    db.commit()
    assert as_mod("PATCH", path(serum), json={"is_active": False}).status_code == 409

    other.is_active = True
    db.commit()
    assert as_mod("PATCH", path(serum), json={"is_active": False}).status_code == 200


def test_an_inactive_rule_does_not_stop_it(db, as_mod, serum, rule):
    rule.is_active = False
    db.commit()
    assert as_mod("PATCH", path(serum), json={"is_active": False}).status_code == 200


def test_a_retired_product_stays_in_saved_routines(db, as_mod, serum):
    person = user_with(db, serum, pregnant=False)
    retired = as_mod("PATCH", path(serum), json={"is_active": False}).json()
    assert (retired["product"]["is_active"], retired["impact"]) == (False, None)
    assert paused(db, person) == []
    assert db.scalar(select(func.count(Notification.id))) == 0
    back = as_mod("PATCH", path(serum), json={"is_active": True})
    assert back.json()["product"]["is_active"] is True


# ---------- The safety refresh ----------


def test_an_ingredient_added_to_a_product_reaches_its_users(db, as_mod, serum, ids):
    """Nobody's routine held Retinol before: a search by ingredient would miss them all."""
    people = [user_with(db, serum, n=n) for n in range(5)]
    not_pregnant = user_with(db, serum, pregnant=False, n=5)
    another_product = user_with(db, None, n=6)
    new = holds(ids["Niacinamide"], ids["Retinol"])

    asked = as_mod("PATCH", path(serum), json=new | {"name": "Other"})

    assert (asked.status_code, code(asked)) == (409, "confirmation_needed")
    assert asked.json()["error"]["details"] == {
        "effect": "pause", "users": 5, "steps": 5, "products": 1,
    }  # fmt: skip
    assert [paused(db, p) for p in people] == [[]] * 5
    assert serum.name == "Gentle Gel"
    assert db.scalar(select(func.count(ProductIngredient.id)).where(
        ProductIngredient.product_id == serum.id)) == 1  # fmt: skip
    for table in (AuditLog, Notification, RoutineStepPause):
        assert db.scalar(select(func.count(table.id))) == 0

    saved = as_mod("PATCH", path(serum), json=new | {"confirm": True})

    assert saved.json()["impact"]["users"] == 5
    assert [paused(db, p) for p in people] == [["Treatment"]] * 5
    assert paused(db, not_pregnant) == paused(db, another_product) == []
    told = db.scalars(select(Notification)).all()
    assert {(n.user_id, n.type) for n in told} == {(p.id, "routine_paused") for p in people}
    assert not any("retinol" in f"{n.title} {n.message}".lower() for n in told)
    assert "confirm" not in db.scalar(select(AuditLog)).details["after"]


def test_users_of_a_product_that_held_none_of_our_ingredients_are_found(db, as_boss, serum, ids):
    as_boss("PATCH", path(serum), json=holds())
    person = user_with(db, serum)
    as_boss("PATCH", path(serum), json=holds(ids["Retinol"]) | {"confirm": True})
    assert paused(db, person) == ["Treatment"]


def test_an_allergen_removed_brings_the_step_back(db, as_boss, serum, ids):
    person = user_with(db, serum, pregnant=False)
    db.add(UserAllergy(user_id=person.id, ingredient_id=ids["Lanolin"]))
    db.commit()
    as_boss("PATCH", path(serum), json=holds(ids["Lanolin"], ids["Niacinamide"]) | {"confirm": True})
    assert paused(db, person) == ["Treatment"]

    less = holds(ids["Niacinamide"])
    asked = as_boss("PATCH", path(serum), json=less).json()["error"]["details"]
    assert (asked["effect"], asked["users"], asked["steps"]) == ("resume", None, None)
    as_boss("PATCH", path(serum), json=less | {"confirm": True})
    assert paused(db, person) == []
    assert db.scalar(select(func.count(Notification.id))) == 1  # not told again


def test_one_change_can_pause_some_and_bring_others_back(db, as_boss, serum, ids):
    allergic = user_with(db, serum, pregnant=False, n=1)
    pregnant = user_with(db, serum, n=2)
    db.add(UserAllergy(user_id=allergic.id, ingredient_id=ids["Lanolin"]))
    db.commit()
    as_boss("PATCH", path(serum), json=holds(ids["Lanolin"], ids["Niacinamide"]) | {"confirm": True})

    swap = holds(ids["Retinol"], ids["Niacinamide"]) | {"confirm": True}
    assert as_boss("PATCH", path(serum), json=swap).json()["impact"]["effect"] == "both"
    assert (paused(db, allergic), paused(db, pregnant)) == ([], ["Treatment"])


@pytest.mark.parametrize("method", ["PATCH", "POST"])
def test_users_requests_wait_until_the_change_is_saved(as_mod, serum, monkeypatch, method):
    """A routine saved or an allergy declared meanwhile would read the old contents."""
    free = []
    record = admin_products_controller.audit_service.record

    def look(*args, **kwargs):
        with SessionLocal() as other:
            free.append(other.scalar(select(func.pg_try_advisory_xact_lock_shared(SAFETY_LOCK))))
        record(*args, **kwargs)

    monkeypatch.setattr(admin_products_controller.audit_service, "record", look)
    url, body = (path(serum), {}) if method == "PATCH" else (URL, NEW)
    assert as_mod(method, url, json=body | {"name": "Other"}).is_success
    assert free == [False]
