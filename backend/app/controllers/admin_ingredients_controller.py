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
from app.models import Admin, Ingredient
from app.repositories import ingredient_repository, routine_repository
from app.schemas.admin_content import (
    AdminIngredientOut,
    IngredientCreate,
    IngredientSaved,
    IngredientUpdate,
)
from app.services import (
    audit_service,
    notification_service,
    routine_safety_service,
    safety_change_service,
)
from app.services.recommendation_service import PROTECTED_INGREDIENTS

AREA = "ingredients"
FLAG = "avoid_during_pregnancy"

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
            f"The safety checks find “{ingredient.name}” by its name: "
            "it cannot be renamed or deleted",
        )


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
        users = routine_repository.users_with_ingredients(db, [ingredient.id])
        changes = routine_safety_service.change_for_everyone(db, users, change)
    else:  # a new name, kind or description makes nothing unsafe
        change()
        changes = []
    impact = safety_change_service.confirm(
        db, changes, products=products, confirmed=data.confirm
    )
    notifications = safety_change_service.tell(db, changes)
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
