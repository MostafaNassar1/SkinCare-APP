"""What a recommendation rule may never do (Phase 7 Step 5, approved 2026-12-30).

A wrong rule reaches every user with that concern, so these limits are checked in two places:
- when a super admin saves a rule (`rule_problems`): the change is refused with the reason;
- in the rules engine itself (`offered`): a product that breaks a limit is not offered in that rule,
  however it got there. Correcting what a product contains is never refused (that is a safety
  correction), so a product already in a rule can turn out to be a retinoid or a medicine later.
"""

from collections.abc import Iterable, Mapping
from dataclasses import dataclass

from sqlalchemy.orm import Session

from app.models import ConcernRecommendationMapping, Ingredient, Product
from app.repositories import product_repository, rule_repository
from app.services.weekdays import EVERY_DAY

# found by name, so an admin can neither rename nor delete them
RETINOIDS = frozenset({"Retinol", "Retinal", "Retinyl Palmitate"})
MEDICINES = frozenset({"Adapalene", "Benzoyl Peroxide"})  # medicines in Lebanon, not cosmetics
MAX_RETINOID_DAYS = 3  # a week


@dataclass(frozen=True)
class Problem:
    code: str
    message: str


@dataclass(frozen=True)
class Content:
    """What the limits need to know about the ingredients of a product."""

    names: frozenset[str]
    pregnancy_unsafe: bool


def contents_of(db: Session, product_ids: Iterable[int]) -> dict[int, Content]:
    return {
        product_id: Content(
            names=frozenset(i.name for i in ingredients),
            pregnancy_unsafe=any(i.avoid_during_pregnancy for i in ingredients),
        )
        for product_id, ingredients in _ingredients(db, product_ids).items()
    }


def _ingredients(db: Session, product_ids: Iterable[int]) -> dict[int, list[Ingredient]]:
    found = product_repository.contents(db, product_ids)
    return {product_id: [i for i, _ in pairs] for product_id, pairs in found.items()}


def product_problem(
    rule: ConcernRecommendationMapping, product: Product, content: Content
) -> Problem | None:
    """Why this rule must not offer this product, whoever the user is."""
    name = f"“{product.brand} {product.name}”"
    if product.step_category != rule.step_category:
        return Problem("product_wrong_step", f"{name} is a product for another step")
    medicines = sorted(content.names & MEDICINES)
    if medicines:
        return Problem(
            "product_is_medicine",
            f"{name} contains {medicines[0]}, a medicine: the app never recommends medicines",
        )
    if content.names & RETINOIDS and not (
        rule.step_category == "treat"
        and rule.time_of_day == "evening"
        and rule.days_of_week.bit_count() <= MAX_RETINOID_DAYS
    ):
        return Problem(
            "retinoid_too_often",
            f"{name} contains a retinoid: only in an evening treatment, on at most "
            f"{MAX_RETINOID_DAYS} days a week",
        )
    return None


def rule_problems(
    rule: ConcernRecommendationMapping, products: list[Product], contents: Mapping[int, Content]
) -> list[Problem]:
    """Everything wrong with an active rule as it stands, the most basic first."""
    problems = []
    if rule.step_category == "protect" and rule.time_of_day != "morning":
        problems.append(Problem("sunscreen_in_the_evening", "Sunscreen is a morning step"))
    if rule.step_category != "treat" and rule.days_of_week != EVERY_DAY:
        # one cleanser, moisturizer and sunscreen per time of day: the days of the rule that wins
        # would become the days of the user's only step
        problems.append(
            Problem("step_not_every_day", "Only a treatment may have days without it")
        )
    active = [p for p in products if p.is_active]
    if not active:
        problems.append(
            Problem("rule_without_product", "An active rule needs at least one active product")
        )
    found = [product_problem(rule, p, contents[p.id]) for p in active]
    problems += [problem for problem in found if problem]
    if active and rule.skin_concern_id is None and not has_fallback(rule, active, contents):
        problems.append(
            Problem(
                "base_step_without_safe_product",
                "This base step needs a product that suits sensitive skin and contains nothing to "
                "avoid during pregnancy",
            )
        )
    return problems


def has_fallback(
    rule: ConcernRecommendationMapping,
    products: Iterable[Product],
    contents: Mapping[int, Content],
) -> bool:
    """The base steps are what is left when a product of a concern is unsafe for the user."""
    return any(
        p.is_active
        and p.suitable_for_sensitive
        and not contents[p.id].pregnancy_unsafe
        and product_problem(rule, p, contents[p.id]) is None
        for p in products
    )


def offered(
    db: Session,
    rules: Iterable[ConcernRecommendationMapping],
    products: Mapping[int, list[Product]],
) -> dict[int, list[Product]]:
    """rule id -> the products it may offer, in the same order."""
    contents = contents_of(db, {p.id for found in products.values() for p in found})
    return {
        rule.id: [
            p for p in products.get(rule.id, []) if product_problem(rule, p, contents[p.id]) is None
        ]
        for rule in rules
    }


def base_steps_needing(db: Session, product: Product) -> list[str]:
    """Titles of the base steps that would lose their last such product with this one."""
    rules = [r for r in rule_repository.with_product(db, product.id) if r.skin_concern_id is None]
    products = rule_repository.products(db, [r.id for r in rules])
    contents = contents_of(db, {p.id for found in products.values() for p in found})
    return [
        rule.step_title
        for rule in rules
        if rule.is_active
        and has_fallback(rule, products[rule.id], contents)
        and not has_fallback(rule, [p for p in products[rule.id] if p != product], contents)
    ]
