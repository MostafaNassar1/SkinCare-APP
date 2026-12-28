"""The review list on the admin website (page 10): products users typed themselves.

An admin sees how many users asked, never who. "Add to products" is POST /admin/products with
`suggestion_id`: the suggestion is marked as added only when that product is saved.
"""

from collections.abc import Sequence

from sqlalchemy.orm import Session

from app.models import Admin, ProductSuggestion
from app.repositories import ingredient_repository, product_repository, suggestion_repository
from app.schemas.admin_content import SuggestionOut, SuggestionUpdate
from app.services import audit_service, suggestion_service

AREA = "product_suggestions"


def _out(group: Sequence[ProductSuggestion], product: str | None = None) -> SuggestionOut:
    newest = group[0]
    users = {s.user_id for s in group if s.user_id is not None}
    deleted_accounts = sum(s.user_id is None for s in group)
    return SuggestionOut(
        id=min(s.id for s in group),
        name=" ".join(newest.name.split()),
        step_category=newest.step_category,
        status=newest.status,
        sent_at=newest.created_at,
        users=len(users) + deleted_accounts,
        product=product,
    )


def list_all(db: Session) -> list[SuggestionOut]:
    groups = suggestion_repository.list_groups(db)
    products = product_repository.get_by_ids(db, {g[0].product_id for g in groups} - {None})
    names = {i: f"{p.brand} {p.name}" for i, p in products.items()}
    return [_out(g, names.get(g[0].product_id)) for g in groups]


def update(
    db: Session, admin: Admin, suggestion_id: int, data: SuggestionUpdate
) -> SuggestionOut:
    # a routine being saved may be adding the same name: one waits for the other
    ingredient_repository.lock_safety_data(db)
    group = suggestion_service.open_group(db, suggestion_id)
    before = group[0].status
    if before != data.status:
        suggestion_repository.decide(db, group, data.status)
        audit_service.record(
            db, admin, "suggestion.updated",
            area=AREA, target_id=min(s.id for s in group), label=group[0].name,
            before={"status": before}, after={"status": data.status},
        )  # fmt: skip
    db.commit()
    return _out(suggestion_repository.get_group(db, suggestion_id))
