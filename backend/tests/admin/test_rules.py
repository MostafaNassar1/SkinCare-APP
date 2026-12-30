"""Rules on the admin website: who may change them, what is refused, and what users then see."""

from datetime import date

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import (
    AuditLog,
    ConcernRecommendationMapping,
    Ingredient,
    Product,
    ProductIngredient,
    RuleProduct,
    SkinConcern,
)
from app.repositories import ingredient_repository
from app.services import recommendation_service
from tests.admin.conftest import headers

URL = "/admin/rules"
Rule = ConcernRecommendationMapping


def code(response) -> str:
    return response.json()["error"]["code"]


@pytest.fixture
def as_mod(client, moderator):
    return lambda method, url, **kw: client.request(method, url, headers=headers(moderator), **kw)


@pytest.fixture
def concern(db: Session) -> dict[str, int]:
    return {name: i for i, name in db.execute(select(SkinConcern.id, SkinConcern.name))}


@pytest.fixture
def rule_of(db: Session, concern):
    """rule_of("wrinkles", "Anti-Aging Treatment"); None = a base step."""

    def find(name: str | None, title: str, active: bool = True) -> Rule:
        return db.scalars(
            select(Rule).where(
                Rule.skin_concern_id.is_not_distinct_from(concern[name] if name else None),
                Rule.step_title == title,
                Rule.is_active == active,
            )
        ).one()

    return find


@pytest.fixture
def make(db: Session):
    """make("treat", "Peptides", sensitive=True): a new product no rule uses."""

    def add(step: str, *ingredients: str, sensitive: bool = False, active: bool = True) -> Product:
        number = db.scalar(select(func.count(Product.id)))
        product = Product(
            brand="Example Brand", name=f"Test {number}", step_category=step, directions="Apply.",
            inci_list="Aqua", source_url="https://example.com/x", checked_on=date(2026, 10, 28),
            suitable_for_sensitive=sensitive, is_active=active,
        )  # fmt: skip
        db.add(product)
        db.flush()
        for ingredient_id in db.scalars(
            select(Ingredient.id).where(Ingredient.name.in_(ingredients))
        ):
            db.add(ProductIngredient(product_id=product.id, ingredient_id=ingredient_id))
        db.commit()
        return product

    return add


@pytest.fixture
def new(concern, make) -> dict:
    return {
        "concern_id": concern["dryness"], "step_category": "treat", "step_title": "Night Serum",
        "product_type": "Peptide serum", "time_of_day": "evening", "min_severity": "moderate",
        "days": ["mon", "wed"], "priority": 7, "products": [make("treat", "Peptides").id],
        "is_active": True,
    }  # fmt: skip


def path(rule: Rule) -> str:
    return f"{URL}/{rule.id}"


def steps(db: Session, user, concerns: dict) -> dict[tuple[str, str], list[int]]:
    """(time of day, title) -> the products the user is offered, best first."""
    db.expire_all()
    proposal = recommendation_service.propose(db, user, concerns)
    return {(s.time_of_day, s.title): [p.id for p in s.products] for s in proposal.steps}


# ---------- Who may ----------


def test_everyone_else_is_refused(client, db, user_headers, as_mod, new, rule_of):
    rule = rule_of("wrinkles", "Firming Serum")
    for method, url in (("GET", URL), ("POST", URL), ("PATCH", path(rule))):
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401
    # a moderator sees the rules and changes none
    assert as_mod("GET", URL).status_code == 200
    for method, url, body in (("POST", URL, new), ("PATCH", path(rule), {"priority": 9})):
        refused = as_mod(method, url, json=body)
        assert (refused.status_code, code(refused)) == (403, "super_admin_required")
    db.expire_all()
    assert rule.priority == 5
    assert db.scalar(select(func.count(Rule.id))) == 24


# ---------- The list ----------


def test_the_list(as_mod, concern):
    response = as_mod("GET", URL)
    assert response.headers["Cache-Control"] == "no-store"
    items = response.json()
    assert len(items) == 24
    assert [i["step_title"] for i in items[:3]] == ["Cleanse", "Moisturize", "Sunscreen"]
    assert [i["concern"] for i in items[:3]] == [None] * 3
    assert all(i["concern"] for i in items[3:])

    retinol = next(i for i in items if i["step_title"] == "Anti-Aging Treatment")
    products = retinol.pop("products")
    assert [p["name"] for p in products] == [
        "The Retinol 0.1 Cream", "Retinol B3 Serum",
        "Revitalift Laser 0.2% Pure Retinol Night Serum",
    ]  # fmt: skip
    assert products[0].keys() == {"id", "brand", "name", "image_url", "is_active"}
    assert retinol == {
        "id": retinol["id"], "concern": {"id": concern["wrinkles"], "name": "Wrinkles"},
        "step_category": "treat", "step_title": "Anti-Aging Treatment",
        "product_type": "Retinol serum or cream", "time_of_day": "evening",
        "description": "Promotes cell turnover; start 2-3 nights a week.",
        "min_severity": "mild", "skin_type": None, "days": ["mon", "wed", "fri"], "priority": 15,
        "is_active": True, "problems": [],
    }  # fmt: skip


def test_the_rules_of_the_app_respect_every_limit(as_mod):
    items = as_mod("GET", URL).json()
    assert [i["step_title"] for i in items if i["problems"]] == []
    assert [(i["concern"]["name"], i["products"]) for i in items if not i["is_active"]] == [
        ("Acne", [])  # adapalene
    ]


# ---------- Add ----------


def test_a_new_rule_reaches_users(db, as_boss, app_user, new):
    assert ("evening", "Night Serum") not in steps(db, app_user, {"dryness": "moderate"})
    response = as_boss("POST", URL, json=new)
    assert response.status_code == 201
    made = response.json()
    assert made["concern"]["name"] == "Dryness"
    assert (made["days"], made["description"], made["skin_type"]) == (["mon", "wed"], None, None)
    assert made["is_active"] and made["priority"] == 7
    assert steps(db, app_user, {"dryness": "moderate"})[("evening", "Night Serum")] == new["products"]
    # from its level on, and never for a severe concern
    assert ("evening", "Night Serum") not in steps(db, app_user, {"dryness": "mild"})
    assert ("evening", "Night Serum") not in steps(db, app_user, {"dryness": "severe"})

    line = db.scalars(select(AuditLog).order_by(AuditLog.id.desc())).first()
    assert (line.action, line.target_id) == ("rule.created", made["id"])
    assert line.details["label"] == "Dryness: Night Serum"
    assert line.details["after"]["products"] == [
        f"{p['brand']} {p['name']}" for p in made["products"]
    ]
    assert line.details["after"]["days"] == ["mon", "wed"]


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("min_severity", "severe"), ("days", []), ("days", ["monday"]), ("priority", 0),
        ("priority", 101), ("step_title", "  "), ("product_type", ""), ("time_of_day", "noon"),
        ("skin_type", "any"), ("concern_id", None), ("extra", 1), ("is_active", None),
    ],
)  # fmt: skip
def test_a_wrong_form_is_refused(db, as_boss, new, field, value):
    refused = as_boss("POST", URL, json=new | {field: value})
    assert (refused.status_code, code(refused)) == (422, "validation_error")
    assert db.scalar(select(func.count(Rule.id))) == 24


def test_unknown_things(as_boss, new, rule_of):
    assert code(as_boss("POST", URL, json=new | {"concern_id": 999})) == "unknown_concern"
    assert code(as_boss("POST", URL, json=new | {"products": [99999]})) == "unknown_product"
    twice = as_boss("POST", URL, json=new | {"products": new["products"] * 2})
    assert twice.status_code == 422
    missing = as_boss("PATCH", f"{URL}/99999", json={"priority": 3})
    assert (missing.status_code, code(missing)) == (404, "rule_not_found")


def test_the_same_rule_twice(db, as_boss, new):
    first = as_boss("POST", URL, json=new).json()
    again = as_boss("POST", URL, json=new | {"step_title": "night  serum"})
    assert (again.status_code, code(again)) == (409, "rule_exists")
    # another level, time or skin type is another rule
    other = as_boss("POST", URL, json=new | {"min_severity": "mild"})
    assert other.status_code == 201
    assert as_boss("POST", URL, json=new | {"skin_type": "dry"}).status_code == 201
    back = as_boss("PATCH", f"{URL}/{other.json()['id']}", json={"min_severity": "moderate"})
    assert code(back) == "rule_exists"
    assert as_boss("PATCH", f"{URL}/{first['id']}", json={"priority": 8}).status_code == 200


# ---------- The limits ----------


def test_an_active_rule_needs_an_active_product(as_boss, new, make):
    for products in ([], [make("treat", active=False).id]):
        refused = as_boss("POST", URL, json=new | {"products": products})
        assert (refused.status_code, code(refused)) == (409, "rule_without_product")
    # it may be prepared while it is off, but not switched on
    off = as_boss("POST", URL, json=new | {"products": [], "is_active": False})
    assert off.status_code == 201
    on = as_boss("PATCH", f"{URL}/{off.json()['id']}", json={"is_active": True})
    assert code(on) == "rule_without_product"


@pytest.mark.parametrize("active", [True, False])
def test_a_product_of_another_step(as_boss, new, make, active):
    both = {"products": [*new["products"], make("cleanse").id], "is_active": active}
    refused = as_boss("POST", URL, json=new | both)
    assert (refused.status_code, code(refused)) == (409, "product_wrong_step")


@pytest.mark.parametrize("medicine", ["Adapalene", "Benzoyl Peroxide"])
def test_never_a_medicine(as_boss, new, make, medicine):
    products = [*new["products"], make("treat", medicine).id]
    refused = as_boss("POST", URL, json=new | {"products": products})
    assert (refused.status_code, code(refused)) == (409, "product_is_medicine")
    assert medicine in refused.json()["error"]["message"]


def test_the_adapalene_rule_stays_off(as_boss, rule_of):
    refused = as_boss("PATCH", path(rule_of("acne", "Acne Treatment", active=False)),
                      json={"is_active": True})  # fmt: skip
    assert refused.status_code == 409


@pytest.mark.parametrize("retinoid", ["Retinol", "Retinal", "Retinyl Palmitate"])
def test_a_retinoid_only_in_the_evening_and_three_days(as_boss, new, make, retinoid):
    good = new | {"products": [make("treat", retinoid).id], "days": ["mon", "wed", "fri"]}
    for change in ({"time_of_day": "morning"}, {"time_of_day": "both"},
                   {"days": ["mon", "tue", "wed", "fri"]}):  # fmt: skip
        refused = as_boss("POST", URL, json=good | change)
        assert (refused.status_code, code(refused)) == (409, "retinoid_too_often")
    made = as_boss("POST", URL, json=good)
    assert made.status_code == 201
    for change in ({"time_of_day": "both"}, {"days": ["mon", "tue", "wed", "fri"]}):
        assert code(as_boss("PATCH", f"{URL}/{made.json()['id']}", json=change)) == (
            "retinoid_too_often"
        )


def test_a_rule_that_is_off_waits_for_its_limits(as_boss, rule_of):
    """It offers nothing, so it can be half ready; switching it on checks everything."""
    url = path(rule_of("wrinkles", "Anti-Aging Treatment"))
    half = as_boss("PATCH", url, json={"is_active": False, "time_of_day": "morning"})
    assert (half.status_code, half.json()["problems"]) == (200, [])
    assert code(as_boss("PATCH", url, json={"is_active": True})) == "retinoid_too_often"
    back = as_boss("PATCH", url, json={"is_active": True, "time_of_day": "evening"})
    assert back.status_code == 200


def test_a_retinoid_is_never_a_daily_step(as_boss, new, make):
    cream = make("moisturize", "Retinol")
    every_day = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    rule = new | {"step_category": "moisturize", "products": [cream.id]}
    assert code(as_boss("POST", URL, json=rule | {"days": every_day})) == "retinoid_too_often"
    # nor by leaving days without moisturizer; every reason is said
    refused = as_boss("POST", URL, json=rule)
    assert code(refused) == "step_not_every_day"
    assert len(refused.json()["error"]["details"]["problems"]) == 2


@pytest.mark.parametrize("step", ["cleanse", "moisturize", "protect"])
def test_only_a_treatment_has_days_off(as_boss, new, make, step):
    rule = new | {"step_category": step, "products": [make(step).id], "time_of_day": "morning"}
    assert code(as_boss("POST", URL, json=rule)) == "step_not_every_day"


@pytest.mark.parametrize("time", ["evening", "both"])
def test_sunscreen_is_a_morning_step(as_boss, new, make, time):
    rule = new | {
        "step_category": "protect", "products": [make("protect").id], "time_of_day": time,
        "days": ["mon", "tue", "wed", "thu", "fri", "sat", "sun"],
    }  # fmt: skip
    assert code(as_boss("POST", URL, json=rule)) == "sunscreen_in_the_evening"
    assert as_boss("POST", URL, json=rule | {"time_of_day": "morning"}).status_code == 201


# ---------- Change ----------


def test_the_first_product_becomes_the_top_pick(db, as_boss, app_user, rule_of, make):
    rule, slot = rule_of("acne", "Acne Treatment"), ("evening", "Acne Treatment")
    old = steps(db, app_user, {"acne": "mild"})[slot]
    mine = make("treat", sensitive=True)
    wanted = [mine.id, *reversed(old[1:])]  # one added, one removed, the others moved
    response = as_boss("PATCH", path(rule), json={"products": wanted})
    assert [p["id"] for p in response.json()["products"]] == wanted
    assert steps(db, app_user, {"acne": "mild"})[slot] == wanted

    line = db.scalars(select(AuditLog).order_by(AuditLog.id.desc())).first()
    assert line.action == "rule.updated"
    assert line.details["before"].keys() == line.details["after"].keys() == {"products"}
    assert line.details["after"]["products"][0] == f"{mine.brand} {mine.name}"


def test_only_what_changed_is_written(db, as_boss, rule_of):
    rule = rule_of("wrinkles", "Firming Serum")
    lines = select(func.count(AuditLog.id)).where(AuditLog.action == "rule.updated")
    same = {"priority": rule.priority, "step_title": " Firming  Serum", "skin_type": None,
            "days": ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]}  # fmt: skip
    assert as_boss("PATCH", path(rule), json=same).status_code == 200
    assert db.scalar(lines) == 0

    changed = as_boss("PATCH", path(rule), json=same | {"days": ["fri", "mon", "mon"],
                      "skin_type": "oily", "description": " "}).json()  # fmt: skip
    assert (changed["days"], changed["skin_type"]) == (["mon", "fri"], "oily")
    assert changed["description"] is None
    line = db.scalars(select(AuditLog).order_by(AuditLog.id.desc())).first()
    assert line.details["after"] == {
        "days": ["mon", "fri"], "skin_type": "oily", "description": None
    }  # fmt: skip
    assert line.details["before"]["days"][-1] == "sun"
    assert line.details["label"] == "Wrinkles: Firming Serum"


def test_off_and_on_again(db, as_boss, app_user, rule_of):
    rule, slot = rule_of("wrinkles", "Firming Serum"), ("evening", "Firming Serum")
    assert slot in steps(db, app_user, {"wrinkles": "mild"})
    assert as_boss("PATCH", path(rule), json={"is_active": False}).json()["is_active"] is False
    assert slot not in steps(db, app_user, {"wrinkles": "mild"})
    assert as_boss("PATCH", path(rule), json={"is_active": True}).status_code == 200
    assert slot in steps(db, app_user, {"wrinkles": "mild"})


def test_the_concern_and_the_kind_of_step_never_change(as_boss, rule_of, concern):
    rule = rule_of("wrinkles", "Firming Serum")
    for change in ({"concern_id": concern["acne"]}, {"step_category": "cleanse"}):
        assert as_boss("PATCH", path(rule), json=change).status_code == 422
    assert as_boss("PATCH", path(rule), json={"priority": None}).status_code == 422


def test_the_ingredient_of_a_rule_stays_true(db, as_boss, rule_of, make):
    """Users' routines carry it: a rule that no longer offers retinol must not say retinol."""
    rule = rule_of("wrinkles", "Anti-Aging Treatment")
    ids = [p["id"] for p in as_boss("PATCH", path(rule), json={"priority": 16}).json()["products"]]
    as_boss("PATCH", path(rule), json={"products": ids[:1]})
    db.expire_all()
    assert rule.ingredient_id and rule.recommended_concentration
    as_boss("PATCH", path(rule), json={"products": [make("treat", "Peptides").id]})
    db.expire_all()
    assert rule.ingredient_id is None and rule.recommended_concentration is None


# ---------- The base steps ----------


@pytest.mark.parametrize(
    "change",
    [{"is_active": False}, {"time_of_day": "morning"}, {"min_severity": "moderate"},
     {"skin_type": "dry"}, {"days": ["mon"]}, {"priority": 50}],
)  # fmt: skip
def test_a_base_step_is_for_everyone(as_boss, rule_of, change):
    refused = as_boss("PATCH", path(rule_of(None, "Cleanse")), json=change)
    assert (refused.status_code, code(refused)) == (409, "base_step_locked")
    said = refused.json()["error"]["message"]
    assert ("switched off" in said) == ("is_active" in change)


def test_a_base_step_changes_its_products_and_texts(as_boss, rule_of, make):
    mine = make("cleanse", "Glycerin", sensitive=True)
    # what the form sends back unchanged is no change
    body = {"products": [mine.id], "step_title": "Wash", "is_active": True, "min_severity": "mild"}
    changed = as_boss("PATCH", path(rule_of(None, "Cleanse")), json=body)
    assert changed.status_code == 200
    assert changed.json()["step_title"] == "Wash"


def test_a_base_step_keeps_a_product_for_everyone(db, as_boss, rule_of, make):
    peptides = db.scalar(select(Ingredient).where(Ingredient.name == "Peptides"))
    peptides.avoid_during_pregnancy = True
    rule = rule_of(None, "Moisturize")
    flagged = make("moisturize", "Adapalene", sensitive=True)
    strong, gentle = make("moisturize"), make("moisturize", sensitive=True)
    retired = make("moisturize", sensitive=True, active=False)
    not_pregnant = make("moisturize", "Peptides", sensitive=True)
    for products in ([strong.id], [strong.id, retired.id], [strong.id, not_pregnant.id]):
        refused = as_boss("PATCH", path(rule), json={"products": products})
        assert (refused.status_code, code(refused)) == (409, "base_step_without_safe_product")
    unsafe = as_boss("PATCH", path(rule), json={"products": [strong.id, flagged.id]})
    assert len(unsafe.json()["error"]["details"]["problems"]) == 2  # a medicine, and no fallback
    ok = as_boss("PATCH", path(rule), json={"products": [strong.id, gentle.id]})
    assert ok.status_code == 200


def test_the_last_gentle_product_of_a_base_step_cannot_be_retired(as_boss, rule_of, make):
    strong, gentle = make("moisturize"), make("moisturize", sensitive=True)
    retired = make("moisturize", sensitive=True, active=False)
    as_boss("PATCH", path(rule_of(None, "Moisturize")),
            json={"products": [strong.id, retired.id, gentle.id]})  # fmt: skip
    refused = as_boss("PATCH", f"/admin/products/{gentle.id}", json={"is_active": False})
    assert (refused.status_code, code(refused)) == (409, "last_product_of_rule")
    assert refused.json()["error"]["details"] == {"rules": ["Moisturize"]}
    assert as_boss("PATCH", f"/admin/products/{strong.id}",
                   json={"is_active": False}).status_code == 200  # fmt: skip


def test_a_product_that_is_no_longer_offered_is_no_fallback(db, as_boss, rule_of, make):
    """Benzoyl peroxide is not flagged for pregnancy, but the engine never offers it."""
    medicine, gentle = make("moisturize", sensitive=True), make("moisturize", sensitive=True)
    rule = rule_of(None, "Moisturize")
    as_boss("PATCH", path(rule), json={"products": [medicine.id, gentle.id]})
    peroxide = db.scalar(select(Ingredient).where(Ingredient.name == "Benzoyl Peroxide"))
    peroxide.avoid_during_pregnancy = False
    db.add(ProductIngredient(product_id=medicine.id, ingredient_id=peroxide.id))
    db.commit()
    refused = as_boss("PATCH", f"/admin/products/{gentle.id}", json={"is_active": False})
    assert code(refused) == "last_product_of_rule"


def test_no_routine_is_saved_with_half_a_rule(as_boss, new, rule_of, monkeypatch):
    locked = []
    monkeypatch.setattr(ingredient_repository, "lock_safety_data", locked.append)
    assert as_boss("POST", URL, json=new).status_code == 201
    assert len(locked) == 1
    as_boss("PATCH", path(rule_of("wrinkles", "Firming Serum")), json={"priority": 6})
    assert len(locked) == 2


# ---------- A product that changes later ----------


@pytest.mark.parametrize("ingredient", ["Retinol", "Adapalene"])
def test_a_product_that_breaks_a_limit_later_is_not_offered(
    db, as_boss, as_mod, app_user, rule_of, ingredient
):
    """Saying what a product really contains is never refused; the engine stops offering it."""
    rule, slot = rule_of("acne", "Acne Treatment"), ("evening", "Acne Treatment")
    first, *others = steps(db, app_user, {"acne": "mild"})[slot]
    added = db.scalar(select(Ingredient.id).where(Ingredient.name == ingredient))
    kept = [{"id": i} for i in db.scalars(
        select(ProductIngredient.ingredient_id).where(ProductIngredient.product_id == first))]  # fmt: skip
    saved = as_mod(
        "PATCH", f"/admin/products/{first}", json={"ingredients": [*kept, {"id": added}]}
    )
    assert saved.status_code == 200
    assert steps(db, app_user, {"acne": "mild"})[slot] == others

    listed = next(i for i in as_boss("GET", URL).json() if i["id"] == rule.id)
    assert len(listed["problems"]) == 1 and ingredient.lower()[:6] in listed["problems"][0].lower()
    # the rule can be switched off, or saved without that product, but not as it is
    assert as_boss("PATCH", path(rule), json={"priority": 11}).status_code == 409
    assert as_boss("PATCH", path(rule), json={"products": others}).status_code == 200
    as_boss("PATCH", path(rule), json={"products": others})
    assert as_boss("PATCH", path(rule), json={"is_active": False}).status_code == 200


def test_the_names_the_limits_need_are_protected(db, as_boss):
    for name in ("Retinol", "Retinal", "Retinyl Palmitate", "Adapalene", "Benzoyl Peroxide"):
        item = db.scalar(select(Ingredient.id).where(Ingredient.name == name))
        renamed = as_boss("PATCH", f"/admin/ingredients/{item}", json={"name": "Vitamin A"})
        assert code(renamed) == "ingredient_protected"


def test_a_refused_change_leaves_nothing(db, as_boss, rule_of, make):
    rule = rule_of("wrinkles", "Anti-Aging Treatment")
    before = list(db.scalars(select(RuleProduct.product_id).where(
        RuleProduct.mapping_id == rule.id).order_by(RuleProduct.rank)))  # fmt: skip
    body = {"step_title": "Every Night", "days": ["mon", "tue", "wed", "thu"]}
    assert as_boss("PATCH", path(rule), json=body).status_code == 409
    db.expire_all()
    assert rule.step_title == "Anti-Aging Treatment" and rule.days_of_week == 21
    assert before == list(db.scalars(select(RuleProduct.product_id).where(
        RuleProduct.mapping_id == rule.id).order_by(RuleProduct.rank)))  # fmt: skip
    assert db.scalar(select(func.count(AuditLog.id)).where(AuditLog.action.like("rule.%"))) == 0
