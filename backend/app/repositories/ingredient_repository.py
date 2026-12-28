from collections.abc import Iterable

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.models import (
    ConcernRecommendationMapping,
    Ingredient,
    IngredientConflict,
    Product,
    ProductIngredient,
    RoutineStep,
    RoutineStepIngredient,
    UserAllergy,
)

SAFETY_LOCK = 7_300_001  # any fixed number: PostgreSQL's advisory locks are named by a number


def hold_safety_data(db: Session) -> None:
    """For a user's request that reads what is unsafe and then writes (saving a routine, declaring a
    pregnancy or an allergy). Users never wait for each other, only for `lock_safety_data`. Released
    at the end of the transaction."""
    db.execute(select(func.pg_advisory_xact_lock_shared(SAFETY_LOCK)))


def lock_safety_data(db: Session) -> None:
    """For an admin changing ingredients: waits for the users' requests above, and they wait for
    the admin's commit. Take it BEFORE any other lock."""
    db.execute(select(func.pg_advisory_xact_lock(SAFETY_LOCK)))


def list_all(db: Session) -> list[Ingredient]:
    return list(db.scalars(select(Ingredient).order_by(Ingredient.name)))


def get_by_ids(db: Session, ingredient_ids: Iterable[int]) -> list[Ingredient]:
    return list(db.scalars(select(Ingredient).where(Ingredient.id.in_(list(ingredient_ids)))))


def get(db: Session, ingredient_id: int) -> Ingredient | None:
    """Read again from the database (another admin may just have changed it)."""
    return db.scalar(
        select(Ingredient)
        .where(Ingredient.id == ingredient_id)
        .execution_options(populate_existing=True)
    )


def name_exists(db: Session, name: str, *, except_id: int | None = None) -> bool:
    """Upper and lower case count as the same name."""
    query = select(Ingredient.id).where(func.lower(Ingredient.name) == name.lower())
    if except_id is not None:
        query = query.where(Ingredient.id != except_id)
    return db.scalar(query.limit(1)) is not None


def add(db: Session, ingredient: Ingredient) -> Ingredient:
    db.add(ingredient)
    db.flush()
    return ingredient


def remove(db: Session, ingredient: Ingredient) -> None:
    db.delete(ingredient)
    db.flush()


def product_counts(db: Session) -> dict[int, int]:
    """ingredient id -> number of active products that contain it."""
    return dict(
        db.execute(
            select(ProductIngredient.ingredient_id, func.count())
            .join(Product, Product.id == ProductIngredient.product_id)
            .where(Product.is_active)
            .group_by(ProductIngredient.ingredient_id)
        ).all()
    )


def used_by(db: Session, ingredient_id: int) -> list[str]:
    """Everything that would lose something if this ingredient were deleted. The database would
    delete allergies and conflicts silently (ON DELETE CASCADE), so the check is done here."""
    places = {
        "products": ProductIngredient.ingredient_id == ingredient_id,
        "rules": ConcernRecommendationMapping.ingredient_id == ingredient_id,
        "conflicts": (IngredientConflict.ingredient_a_id == ingredient_id)
        | (IngredientConflict.ingredient_b_id == ingredient_id),
        "allergies": UserAllergy.ingredient_id == ingredient_id,
        "own_products": RoutineStepIngredient.ingredient_id == ingredient_id,
        "routines": RoutineStep.ingredient_id == ingredient_id,
    }
    return [name for name, uses in places.items() if db.scalar(select(select(1).where(uses).exists()))]


def list_allergies(db: Session, user_id: int) -> list[Ingredient]:
    """The ingredients this user is allergic to, by name."""
    return list(
        db.scalars(
            select(Ingredient)
            .join(UserAllergy, UserAllergy.ingredient_id == Ingredient.id)
            .where(UserAllergy.user_id == user_id)
            .order_by(Ingredient.name)
        )
    )


def replace_allergies(db: Session, user_id: int, ingredient_ids: set[int]) -> None:
    """Make the user's allergy list exactly `ingredient_ids`. The caller commits."""
    db.execute(delete(UserAllergy).where(UserAllergy.user_id == user_id))
    db.add_all(UserAllergy(user_id=user_id, ingredient_id=i) for i in sorted(ingredient_ids))
    db.flush()
