"""Products users typed themselves ("I'll use my own product"): the admin review list.

The same name typed by several users is ONE suggestion for the admins: capitals and extra spaces do
not count. Every row of a name always has the same status.
"""

from collections.abc import Sequence

from sqlalchemy import ColumnElement, func, select, update
from sqlalchemy.orm import Session

from app.models import ProductSuggestion


def _plain(name: str | ColumnElement[str]) -> ColumnElement[str]:
    return func.lower(func.regexp_replace(func.trim(name), r"\s+", " ", "g"))


def add(db: Session, *, user_id: int, name: str, step_category: str) -> None:
    """Once per user and name. A name the admins already decided about keeps their decision: it
    does not come back to the waiting list when a routine is saved again."""
    same = select(ProductSuggestion).where(_plain(ProductSuggestion.name) == _plain(name))
    if db.scalar(same.where(ProductSuggestion.user_id == user_id).limit(1)) is not None:
        return
    known = db.scalar(same.order_by(ProductSuggestion.id).limit(1))
    db.add(
        ProductSuggestion(
            user_id=user_id,
            name=name,
            step_category=step_category,
            status=known.status if known else "pending",
            product_id=known.product_id if known else None,
        )
    )


def list_groups(db: Session) -> list[list[ProductSuggestion]]:
    """The rows of each name, newest first; the name typed last comes first."""
    groups: dict[str, list[ProductSuggestion]] = {}
    for suggestion, key in db.execute(
        select(ProductSuggestion, _plain(ProductSuggestion.name)).order_by(
            ProductSuggestion.created_at.desc(), ProductSuggestion.id.desc()
        )
    ):
        groups.setdefault(key, []).append(suggestion)
    return list(groups.values())


def count_waiting(db: Session) -> int:
    """How many names wait for a decision, as the review list shows them."""
    return db.scalar(
        select(func.count(_plain(ProductSuggestion.name).distinct())).where(
            ProductSuggestion.status == "pending"
        )
    )


def get_group(db: Session, suggestion_id: int) -> Sequence[ProductSuggestion]:
    """Every row with the same name as this one, newest first (empty = unknown id)."""
    name = (
        select(_plain(ProductSuggestion.name))
        .where(ProductSuggestion.id == suggestion_id)
        .scalar_subquery()
    )
    return db.scalars(
        select(ProductSuggestion)
        .where(_plain(ProductSuggestion.name) == name)
        .order_by(ProductSuggestion.created_at.desc(), ProductSuggestion.id.desc())
        .execution_options(populate_existing=True)
    ).all()


def decide(
    db: Session, group: Sequence[ProductSuggestion], status: str, product_id: int | None = None
) -> None:
    db.execute(
        update(ProductSuggestion)
        .where(ProductSuggestion.id.in_([s.id for s in group]))
        .values(status=status, product_id=product_id)
    )
