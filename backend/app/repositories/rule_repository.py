"""The recommendation rules, as the admin website sees them (Phase 7 Step 5). What the engine reads
is in product_repository (`list_active_rules`, `products_of_rules`)."""

from collections.abc import Iterable

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.models import ConcernRecommendationMapping, Product, RuleProduct


def list_all(db: Session) -> list[ConcernRecommendationMapping]:
    """The base steps first, then concern by concern."""
    rule = ConcernRecommendationMapping
    return list(db.scalars(select(rule).order_by(rule.skin_concern_id.nulls_first(), rule.id)))


def get(db: Session, rule_id: int) -> ConcernRecommendationMapping | None:
    """Read again from the database (another admin may just have changed it)."""
    return db.scalar(
        select(ConcernRecommendationMapping)
        .where(ConcernRecommendationMapping.id == rule_id)
        .execution_options(populate_existing=True)
    )


def add(db: Session, rule: ConcernRecommendationMapping) -> ConcernRecommendationMapping:
    db.add(rule)
    db.flush()
    return rule


def same_exists(db: Session, rule: ConcernRecommendationMapping) -> bool:
    """Another rule with the same title for the same people at the same time."""
    other = ConcernRecommendationMapping
    return db.scalar(
        select(
            select(1)
            .where(
                other.id != rule.id,
                other.skin_concern_id.is_not_distinct_from(rule.skin_concern_id),
                other.skin_type.is_not_distinct_from(rule.skin_type),
                other.step_category == rule.step_category,
                func.lower(other.step_title) == rule.step_title.lower(),
                other.time_of_day == rule.time_of_day,
                other.min_severity == rule.min_severity,
            )
            .exists()
        )
    )


def with_product(db: Session, product_id: int) -> list[ConcernRecommendationMapping]:
    return list(
        db.scalars(
            select(ConcernRecommendationMapping)
            .join(RuleProduct, RuleProduct.mapping_id == ConcernRecommendationMapping.id)
            .where(RuleProduct.product_id == product_id)
            .order_by(ConcernRecommendationMapping.id)
        )
    )


def products(db: Session, rule_ids: Iterable[int]) -> dict[int, list[Product]]:
    """rule id -> all its products, best first, retired ones too."""
    by_rule: dict[int, list[Product]] = {i: [] for i in rule_ids}
    for rule_id, product in db.execute(
        select(RuleProduct.mapping_id, Product)
        .join(Product, Product.id == RuleProduct.product_id)
        .where(RuleProduct.mapping_id.in_(list(by_rule)))
        .order_by(RuleProduct.mapping_id, RuleProduct.rank)
    ):
        by_rule[rule_id].append(product)
    return by_rule


def set_products(db: Session, rule_id: int, product_ids: list[int]) -> None:
    """The rule offers exactly these, best first."""
    db.execute(delete(RuleProduct).where(RuleProduct.mapping_id == rule_id))
    db.add_all(
        RuleProduct(mapping_id=rule_id, product_id=product_id, rank=rank)
        for rank, product_id in enumerate(product_ids, start=1)
    )
    db.flush()
