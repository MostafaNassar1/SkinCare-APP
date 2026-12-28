from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import IngredientConflict


def list_all(db: Session) -> list[IngredientConflict]:
    return list(db.scalars(select(IngredientConflict).order_by(IngredientConflict.id)))


def get(db: Session, conflict_id: int) -> IngredientConflict | None:
    """Read again from the database (another admin may just have changed it)."""
    return db.scalar(
        select(IngredientConflict)
        .where(IngredientConflict.id == conflict_id)
        .execution_options(populate_existing=True)
    )


def pair_exists(db: Session, a_id: int, b_id: int) -> bool:
    """a_id < b_id: each pair is stored once, the smaller id first."""
    query = select(IngredientConflict.id).where(
        IngredientConflict.ingredient_a_id == a_id, IngredientConflict.ingredient_b_id == b_id
    )
    return db.scalar(query) is not None


def add(db: Session, *, a_id: int, b_id: int, reason: str) -> IngredientConflict:
    conflict = IngredientConflict(ingredient_a_id=a_id, ingredient_b_id=b_id, reason=reason)
    db.add(conflict)
    db.flush()
    return conflict


def remove(db: Session, conflict: IngredientConflict) -> None:
    db.delete(conflict)
    db.flush()
