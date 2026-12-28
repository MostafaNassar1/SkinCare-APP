"""What an admin's change does to saved routines, said the same way for every page that can change
what is safe (ingredients, products): first the number, then the change, then each user is told.
"""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Notification
from app.schemas.admin_content import SafetyImpact
from app.services import notification_service
from app.services.routine_safety_service import Changed

SMALL_GROUP = 5  # fewer users than this are never given as a number

# Shown on a locked phone, where others can read it: it never says why (pregnancy, allergy)
PAUSED_ONE = "A step in your routine was paused. Open the app to see why."
PAUSED_MANY = "Some steps in your routine were paused. Open the app to see why."


def confirm(
    db: Session, changes: list[Changed], *, products: int, confirmed: bool
) -> SafetyImpact | None:
    """The effect on saved routines. Not confirmed yet: everything is undone and the admin gets
    the number first (409 `confirmation_needed`)."""
    if not changes:
        return None
    small = len(changes) < SMALL_GROUP
    paused, resumed = any(c.paused for c in changes), any(c.resumed for c in changes)
    impact = SafetyImpact(
        effect="both" if paused and resumed else "pause" if paused else "resume",
        users=None if small else len(changes),
        steps=None if small else sum(c.paused + c.resumed for c in changes),
        products=products,
    )
    if not confirmed:
        db.rollback()
        raise AppError(
            409,
            "confirmation_needed",
            "This change affects saved routines",
            impact.model_dump(),
        )
    return impact


def tell(db: Session, changes: list[Changed]) -> list[Notification]:
    """In each paused user's inbox; the caller pushes them after the commit."""
    return [
        notification_service.notify(
            db,
            user_id=c.user_id,
            type="routine_paused",
            message=PAUSED_ONE if c.paused == 1 else PAUSED_MANY,
        )
        for c in changes
        if c.paused
    ]
