from collections.abc import Iterable, Mapping

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session, aliased

from app.models import (
    ConcernRecommendationMapping,
    Ingredient,
    IngredientConflict,
    Product,
    ProductIngredient,
    ProductSuggestion,
    RoutineStepIngredient,
    RuleProduct,
    SkinConcern,
)


def list_active_rules(db: Session) -> list[tuple[ConcernRecommendationMapping, str | None]]:
    """Every active rule with its concern name (None = a base step for everyone)."""
    return [
        (rule, concern)
        for rule, concern in db.execute(
            select(ConcernRecommendationMapping, SkinConcern.name)
            .outerjoin(SkinConcern, SkinConcern.id == ConcernRecommendationMapping.skin_concern_id)
            .where(ConcernRecommendationMapping.is_active)
            .order_by(ConcernRecommendationMapping.id)
        )
    ]


def products_of_rules(db: Session, mapping_ids: Iterable[int]) -> dict[int, list[Product]]:
    """rule id -> its active products, best first (rank 1 = "Top pick")."""
    by_rule: dict[int, list[Product]] = {}
    for mapping_id, product in db.execute(
        select(RuleProduct.mapping_id, Product)
        .join(Product, Product.id == RuleProduct.product_id)
        .where(RuleProduct.mapping_id.in_(list(mapping_ids)), Product.is_active)
        .order_by(RuleProduct.mapping_id, RuleProduct.rank)
    ):
        by_rule.setdefault(mapping_id, []).append(product)
    return by_rule


def ingredient_ids_of_products(db: Session, product_ids: Iterable[int]) -> dict[int, set[int]]:
    """product id -> the ids of our ingredients (actives and allergens) it contains."""
    by_product: dict[int, set[int]] = {}
    for product_id, ingredient_id in db.execute(
        select(ProductIngredient.product_id, ProductIngredient.ingredient_id).where(
            ProductIngredient.product_id.in_(list(product_ids))
        )
    ):
        by_product.setdefault(product_id, set()).add(ingredient_id)
    return by_product


def ticked_ingredient_ids(db: Session, step_ids: Iterable[int]) -> dict[int, set[int]]:
    """routine step id -> the ingredients the user ticked for their own product."""
    rows = db.execute(
        select(RoutineStepIngredient.routine_step_id, RoutineStepIngredient.ingredient_id).where(
            RoutineStepIngredient.routine_step_id.in_(list(step_ids))
        )
    )
    ticked: dict[int, set[int]] = {}
    for step_id, ingredient_id in rows:
        ticked.setdefault(step_id, set()).add(ingredient_id)
    return ticked


def ingredient_ids_by_name(db: Session) -> dict[str, int]:
    return {name: ingredient_id for name, ingredient_id in db.execute(
        select(Ingredient.name, Ingredient.id)
    )}


def pregnancy_unsafe_ingredient_ids(db: Session) -> set[int]:
    return set(db.scalars(select(Ingredient.id).where(Ingredient.avoid_during_pregnancy)))


def conflict_pairs(db: Session) -> dict[frozenset[int], str]:
    """{ingredient a, ingredient b} -> why they should not be used together."""
    return {
        frozenset((a, b)): reason
        for a, b, reason in db.execute(
            select(
                IngredientConflict.ingredient_a_id,
                IngredientConflict.ingredient_b_id,
                IngredientConflict.reason,
            )
        )
    }


def add_suggestion(db: Session, *, user_id: int, name: str, step_category: str) -> None:
    """Put a user's own product on the admin review list (once per user and name)."""
    already = db.scalar(
        select(ProductSuggestion.id).where(
            ProductSuggestion.user_id == user_id,
            func.lower(ProductSuggestion.name) == name.lower(),
            ProductSuggestion.status == "pending",
        )
    )
    if already is None:
        db.add(ProductSuggestion(user_id=user_id, name=name, step_category=step_category))


def get_by_ids(db: Session, product_ids: Iterable[int]) -> dict[int, Product]:
    return {
        product.id: product
        for product in db.scalars(select(Product).where(Product.id.in_(list(product_ids))))
    }


def key_ingredients(db: Session, product_ids: Iterable[int]) -> dict[int, list[str]]:
    """product id -> its ACTIVE ingredients by name, with the concentration the brand states
    ("Niacinamide 15%"); allergens are only used by the filters."""
    by_product: dict[int, list[str]] = {}
    for product_id, name, concentration in db.execute(
        select(ProductIngredient.product_id, Ingredient.name, ProductIngredient.concentration)
        .join(Ingredient, Ingredient.id == ProductIngredient.ingredient_id)
        .where(ProductIngredient.product_id.in_(list(product_ids)), Ingredient.kind == "active")
        .order_by(Ingredient.name)
    ):
        label = f"{name} {concentration}" if concentration else name
        by_product.setdefault(product_id, []).append(label)
    return by_product


# ---------- The admin website (Phase 7 Step 4) ----------


def list_all(db: Session) -> list[Product]:
    return list(db.scalars(select(Product).order_by(Product.brand, Product.name)))


def get(db: Session, product_id: int) -> Product | None:
    """Read again from the database (another admin may just have changed it)."""
    return db.scalar(
        select(Product).where(Product.id == product_id).execution_options(populate_existing=True)
    )


def name_exists(db: Session, brand: str, name: str, *, except_id: int | None = None) -> bool:
    """Upper and lower case count as the same name."""
    query = select(Product.id).where(
        func.lower(Product.brand) == brand.lower(), func.lower(Product.name) == name.lower()
    )
    if except_id is not None:
        query = query.where(Product.id != except_id)
    return db.scalar(query.limit(1)) is not None


def add(db: Session, product: Product) -> Product:
    db.add(product)
    db.flush()
    return product


def contents(
    db: Session, product_ids: Iterable[int]
) -> dict[int, list[tuple[Ingredient, str | None]]]:
    """product id -> its ingredients by name, with the concentration the brand states."""
    by_product: dict[int, list[tuple[Ingredient, str | None]]] = {i: [] for i in product_ids}
    for product_id, ingredient, concentration in db.execute(
        select(ProductIngredient.product_id, Ingredient, ProductIngredient.concentration)
        .join(Ingredient, Ingredient.id == ProductIngredient.ingredient_id)
        .where(ProductIngredient.product_id.in_(list(by_product)))
        .order_by(Ingredient.name)
    ):
        by_product[product_id].append((ingredient, concentration))
    return by_product


def set_contents(db: Session, product_id: int, wanted: Mapping[int, str | None]) -> None:
    """The product contains exactly these (ingredient id -> concentration)."""
    db.execute(delete(ProductIngredient).where(ProductIngredient.product_id == product_id))
    db.add_all(
        ProductIngredient(product_id=product_id, ingredient_id=i, concentration=c)
        for i, c in wanted.items()
    )
    db.flush()


def active_rule_counts(db: Session, product_ids: Iterable[int]) -> dict[int, int]:
    """product id -> number of active rules that offer it."""
    return dict(
        db.execute(
            select(RuleProduct.product_id, func.count())
            .join(ConcernRecommendationMapping)
            .where(
                RuleProduct.product_id.in_(list(product_ids)),
                ConcernRecommendationMapping.is_active,
            )
            .group_by(RuleProduct.product_id)
        ).all()
    )


def in_a_rule(db: Session, product_id: int) -> bool:
    """Active or not: an inactive rule may be switched on again."""
    return db.scalar(select(select(1).where(RuleProduct.product_id == product_id).exists()))


def rules_left_empty(db: Session, product_id: int) -> list[str]:
    """Titles of the active rules whose only active product is this one."""
    other = aliased(RuleProduct)
    another = (
        select(1)
        .select_from(other)
        .join(Product, Product.id == other.product_id)
        .where(
            other.mapping_id == ConcernRecommendationMapping.id,
            other.product_id != product_id,
            Product.is_active,
        )
        .exists()
    )
    return list(
        db.scalars(
            select(ConcernRecommendationMapping.step_title)
            .join(RuleProduct, RuleProduct.mapping_id == ConcernRecommendationMapping.id)
            .where(
                RuleProduct.product_id == product_id,
                ConcernRecommendationMapping.is_active,
                ~another,
            )
            .order_by(ConcernRecommendationMapping.id)
        )
    )
