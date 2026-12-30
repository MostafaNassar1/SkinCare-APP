"""Rules on the admin website (pages 11 and 12): which step and which products a skin concern gives.

Every admin sees them, only a super admin changes them (the student's decision, 2026-12-30): one
mistake reaches every user with that concern and no safety pause corrects it. The limits are in
services/rule_limits_service.py.

- The three base steps (no concern) are what every routine is built on: only their products and
  texts change.
- A rule keeps its concern and its kind of step for life, because saved routines point at it, and it
  is switched off, never deleted.
- Saved routines do not change by themselves: users see it the next time they open their
  recommendations.
"""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Admin, ConcernRecommendationMapping, Product
from app.repositories import (
    ingredient_repository,
    product_repository,
    rule_repository,
    skin_concern_repository,
)
from app.schemas.admin_rules import RuleConcern, RuleCreate, RuleOut, RuleProductOut, RuleUpdate
from app.services import audit_service, rule_limits_service
from app.services.weekdays import from_mask, to_mask

AREA = "concern_recommendation_mapping"
# what a rule is called in the API -> its column
COLUMNS = {"description": "notes", "days": "days_of_week"}
BASE_STEP_FIELDS = {"step_title", "product_type", "description", "products"}


def _out(db: Session, rules: list[ConcernRecommendationMapping]) -> list[RuleOut]:
    concerns = {c.id: c for c in skin_concern_repository.list_all(db)}
    products = rule_repository.products(db, [r.id for r in rules])
    contents = rule_limits_service.contents_of(
        db, {p.id for found in products.values() for p in found}
    )
    answer = []
    for rule in rules:
        concern = concerns.get(rule.skin_concern_id)
        problems = (
            rule_limits_service.rule_problems(rule, products[rule.id], contents)
            if rule.is_active
            else []
        )
        answer.append(
            RuleOut(
                id=rule.id,
                concern=concern and RuleConcern(id=concern.id, name=concern.display_name),
                step_category=rule.step_category,
                step_title=rule.step_title,
                product_type=rule.product_type,
                description=rule.notes,
                time_of_day=rule.time_of_day,
                min_severity=rule.min_severity,
                skin_type=rule.skin_type,
                days=from_mask(rule.days_of_week),
                priority=rule.priority,
                is_active=rule.is_active,
                products=[
                    RuleProductOut(
                        id=p.id, brand=p.brand, name=p.name, image_url=p.image_url,
                        is_active=p.is_active,
                    )
                    for p in products[rule.id]
                ],  # fmt: skip
                problems=[p.message for p in problems],
            )
        )
    return answer


def _label(rule: ConcernRecommendationMapping, concern: str | None) -> str:
    return f"{concern or 'Everyone'}: {rule.step_title}"


def _concern_name(db: Session, concern_id: int | None) -> str | None:
    names = {c.id: c.display_name for c in skin_concern_repository.list_all(db)}
    if concern_id is not None and concern_id not in names:
        raise AppError(422, "unknown_concern", "Unknown skin concern.")
    return names.get(concern_id)


def _products(db: Session, product_ids: list[int]) -> list[Product]:
    found = product_repository.get_by_ids(db, product_ids)
    if found.keys() != set(product_ids):
        raise AppError(422, "unknown_product", "Unknown product.")
    return [found[i] for i in product_ids]


def _names(products: list[Product]) -> list[str]:
    """For the audit log, best first."""
    return [f"{p.brand} {p.name}" for p in products]


def _check(db: Session, rule: ConcernRecommendationMapping, products: list[Product]) -> None:
    """The rule as it will be saved; refused = undone. A rule that is off offers nothing: it can
    always be switched off, and be prepared before it is switched on."""
    if rule_repository.same_exists(db, rule):
        db.rollback()
        raise AppError(
            409, "rule_exists", "There is already a rule with this title for the same people"
        )
    contents = rule_limits_service.contents_of(db, [p.id for p in products])
    if rule.is_active:
        problems = rule_limits_service.rule_problems(rule, products, contents)
    else:  # its kind of products never depends on the switch (a product's step is locked by it)
        found = (rule_limits_service.product_problem(rule, p, contents[p.id]) for p in products)
        problems = [p for p in found if p and p.code == "product_wrong_step"]
    if problems:
        db.rollback()
        raise AppError(
            409, problems[0].code, problems[0].message,
            {"problems": [p.message for p in problems]},
        )  # fmt: skip


def _forget_ingredient(
    db: Session, rule: ConcernRecommendationMapping, products: list[Product]
) -> None:
    """The ingredient a rule was written for (saved with the user's step) must stay true."""
    contents = product_repository.contents(db, [p.id for p in products])
    if rule.ingredient_id not in {i.id for found in contents.values() for i, _ in found}:
        rule.ingredient_id = None
        rule.recommended_concentration = None


def list_all(db: Session) -> list[RuleOut]:
    return _out(db, rule_repository.list_all(db))


def create(db: Session, admin: Admin, data: RuleCreate) -> RuleOut:
    ingredient_repository.lock_safety_data(db)  # no routine is saved with half a rule
    concern = _concern_name(db, data.concern_id)
    products = _products(db, data.products)
    values = data.model_dump(exclude={"concern_id", "products", "days"})
    values["notes"] = values.pop("description")
    rule = rule_repository.add(
        db,
        ConcernRecommendationMapping(
            **values, skin_concern_id=data.concern_id, days_of_week=to_mask(data.days)
        ),
    )
    _check(db, rule, products)
    rule_repository.set_products(db, rule.id, data.products)
    audit_service.record(
        db, admin, "rule.created",
        area=AREA, target_id=rule.id, label=_label(rule, concern),
        after=data.model_dump(mode="json", exclude={"concern_id"}, exclude_none=True)
        | {"days": from_mask(rule.days_of_week), "products": _names(products)},
    )  # fmt: skip
    db.commit()
    return _out(db, [rule])[0]


def _value(rule: ConcernRecommendationMapping, field: str) -> object:
    value = getattr(rule, COLUMNS.get(field, field))
    return from_mask(value) if field == "days" else value


def update(db: Session, admin: Admin, rule_id: int, data: RuleUpdate) -> RuleOut:
    ingredient_repository.lock_safety_data(db)
    rule = rule_repository.get(db, rule_id)
    if rule is None:
        raise AppError(404, "rule_not_found", "Rule not found")
    concern = _concern_name(db, rule.skin_concern_id)
    label = _label(rule, concern)
    old_products = rule_repository.products(db, [rule.id])[rule.id]
    sent = data.model_dump(exclude_unset=True)
    if "days" in sent:
        sent["days"] = from_mask(to_mask(sent["days"]))  # in weekday order, each once
    before = {f: _value(rule, f) for f in sent if f != "products"}
    before["products"] = [p.id for p in old_products]
    after = {f: v for f, v in sent.items() if v != before[f]}
    if not after:
        db.rollback()  # lets go of the lock
        return _out(db, [rule])[0]

    if rule.skin_concern_id is None and after.keys() - BASE_STEP_FIELDS:
        raise AppError(
            409,
            "base_step_locked",
            "This is a base step that every routine needs, so it cannot be switched off"
            if "is_active" in after
            else "This is a base step that every routine needs: only its products and texts change",
        )
    products = _products(db, after["products"]) if "products" in after else old_products
    for field, value in after.items():
        if field != "products":
            setattr(rule, COLUMNS.get(field, field), to_mask(value) if field == "days" else value)
    db.flush()
    _check(db, rule, products)
    before = {f: before[f] for f in after}
    if "products" in after:
        rule_repository.set_products(db, rule.id, after["products"])
        _forget_ingredient(db, rule, products)
        before["products"], after["products"] = _names(old_products), _names(products)
    audit_service.record(
        db, admin, "rule.updated",
        area=AREA, target_id=rule.id, label=label, before=before, after=after,
    )  # fmt: skip
    db.commit()
    return _out(db, [rule])[0]
