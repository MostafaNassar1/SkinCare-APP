"""Ingredients on the admin website (pages 5 and 6): the flags that decide which products are safe.

Flagging an ingredient "avoid during pregnancy" pauses, in the same transaction, the steps that
hold it in the saved routines of pregnant users; removing the flag brings them back. Adding a
warning protects people, so every admin may; removing one can put a product back in a pregnant
user's routine, so only a super admin may (the student's decision, 2026-12-28).
"""

from fastapi import BackgroundTasks
from sqlalchemy.orm import Session

from app.core.admin_access import check_super_admin
from app.core.exceptions import AppError
from app.models import Admin, Ingredient, Notification
from app.repositories import ingredient_repository
from app.schemas.admin_content import (
    AdminIngredientOut,
    IngredientCreate,
    IngredientSaved,
    IngredientUpdate,
    SafetyImpact,
)
from app.services import audit_service, notification_service, routine_safety_service
from app.services.recommendation_service import PROTECTED_INGREDIENTS
from app.services.routine_safety_service import Changed

AREA = "ingredients"
FLAG = "avoid_during_pregnancy"
SMALL_GROUP = 5  # fewer users than this are never given as a number

# Shown on a locked phone, where others can read it: it never says why (pregnancy, allergy)
PAUSED_ONE = "A step in your routine was paused. Open the app to see why."
PAUSED_MANY = "Some steps in your routine were paused. Open the app to see why."

USED_BY = {
    "products": "a product",
    "rules": "a rule",
    "conflicts": "a conflict",
    "allergies": "a user's allergy list",
    "own_products": "a user's own product",
    "routines": "a saved routine",
}


def _out(ingredient: Ingredient, products: int) -> AdminIngredientOut:
    return AdminIngredientOut(
        id=ingredient.id,
        name=ingredient.name,
        description=ingredient.description,
        kind=ingredient.kind,
        avoid_during_pregnancy=ingredient.avoid_during_pregnancy,
        products=products,
        protected=ingredient.name in PROTECTED_INGREDIENTS,
    )


def _name_taken() -> AppError:
    return AppError(409, "ingredient_exists", "An ingredient with this name already exists")


def _get(db: Session, ingredient_id: int) -> Ingredient:
    ingredient = ingredient_repository.get(db, ingredient_id)
    if ingredient is None:
        raise AppError(404, "ingredient_not_found", "Ingredient not found")
    return ingredient


def _check_not_protected(ingredient: Ingredient) -> None:
    if ingredient.name in PROTECTED_INGREDIENTS:
        raise AppError(
            409,
            "ingredient_protected",
            f"The fragrance allergy filter needs “{ingredient.name}”: "
            "it cannot be renamed or deleted",
        )


def _impact(changes: list[Changed], effect: str, products: int) -> SafetyImpact | None:
    if not changes:
        return None
    small = len(changes) < SMALL_GROUP
    return SafetyImpact(
        effect=effect,
        users=None if small else len(changes),
        steps=None if small else sum(c.paused + c.resumed for c in changes),
        products=products,
    )


def _tell(db: Session, changes: list[Changed]) -> list[Notification]:
    """In each user's inbox, and (after the commit) on their phones."""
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


def list_all(db: Session) -> list[AdminIngredientOut]:
    counts = ingredient_repository.product_counts(db)
    return [_out(i, counts.get(i.id, 0)) for i in ingredient_repository.list_all(db)]


def create(db: Session, admin: Admin, data: IngredientCreate) -> AdminIngredientOut:
    ingredient_repository.lock_safety_data(db)  # two admins adding the same name: one waits
    if ingredient_repository.name_exists(db, data.name):
        raise _name_taken()
    ingredient = ingredient_repository.add(db, Ingredient(**data.model_dump()))
    audit_service.record(
        db, admin, "ingredient.created",
        area=AREA, target_id=ingredient.id, label=ingredient.name, after=data.model_dump(),
    )  # fmt: skip
    db.commit()
    return _out(ingredient, 0)


def update(
    db: Session,
    admin: Admin,
    ingredient_id: int,
    data: IngredientUpdate,
    background: BackgroundTasks,
) -> IngredientSaved:
    ingredient_repository.lock_safety_data(db)
    ingredient = _get(db, ingredient_id)
    products = ingredient_repository.product_counts(db).get(ingredient.id, 0)
    sent = data.model_dump(exclude_unset=True, exclude={"confirm"})
    before = {f: getattr(ingredient, f) for f in sent if getattr(ingredient, f) != sent[f]}
    after = {f: sent[f] for f in before}
    if not before:
        db.rollback()  # lets go of the lock
        return IngredientSaved(ingredient=_out(ingredient, products), impact=None)

    if "name" in after:
        _check_not_protected(ingredient)
        if ingredient_repository.name_exists(db, after["name"], except_id=ingredient.id):
            raise _name_taken()
    if after.get(FLAG) is False:
        check_super_admin(admin)

    def change() -> None:
        for field, value in after.items():
            setattr(ingredient, field, value)
        db.flush()

    if FLAG in after:
        changes = routine_safety_service.change_for_everyone(db, [ingredient.id], change)
    else:  # a new name, kind or description makes nothing unsafe
        change()
        changes = []
    impact = _impact(changes, "pause" if after.get(FLAG) else "resume", products)
    if impact is not None and not data.confirm:
        db.rollback()  # nothing is saved: the admin sees the number first
        raise AppError(
            409,
            "confirmation_needed",
            "This change affects saved routines",
            impact.model_dump(),
        )

    notifications = _tell(db, changes)
    audit_service.record(
        db, admin, "ingredient.updated",
        area=AREA, target_id=ingredient.id, label=ingredient.name, before=before, after=after,
    )  # fmt: skip
    db.commit()
    notification_service.push_after_response(background, db, notifications)
    return IngredientSaved(ingredient=_out(ingredient, products), impact=impact)


def delete(db: Session, admin: Admin, ingredient_id: int) -> None:
    ingredient_repository.lock_safety_data(db)
    ingredient = _get(db, ingredient_id)
    _check_not_protected(ingredient)
    if ingredient.avoid_during_pregnancy:
        check_super_admin(admin)  # deleting it removes its warning too
    used_by = ingredient_repository.used_by(db, ingredient.id)
    if used_by:
        raise AppError(
            409,
            "ingredient_in_use",
            f"“{ingredient.name}” is used by {', '.join(USED_BY[u] for u in used_by)}, "
            "so it cannot be deleted",
            {"used_by": used_by},
        )
    audit_service.record(
        db, admin, "ingredient.deleted",
        area=AREA, target_id=ingredient.id, label=ingredient.name,
        before={
            "name": ingredient.name, "kind": ingredient.kind,
            "description": ingredient.description, FLAG: ingredient.avoid_during_pregnancy,
        },
    )  # fmt: skip
    ingredient_repository.remove(db, ingredient)
    db.commit()
