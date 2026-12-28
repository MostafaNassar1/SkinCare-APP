"""One suggestion of the review list = every row with the same name (see its repository)."""

from collections.abc import Sequence

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import ProductSuggestion
from app.repositories import suggestion_repository


def open_group(db: Session, suggestion_id: int) -> Sequence[ProductSuggestion]:
    """Refused once it became a product: that is not undone here (the product can be retired)."""
    group = suggestion_repository.get_group(db, suggestion_id)
    if not group:
        raise AppError(404, "suggestion_not_found", "Suggestion not found")
    if group[0].status == "added":
        raise AppError(409, "suggestion_added", "This suggestion is already a product")
    return group
