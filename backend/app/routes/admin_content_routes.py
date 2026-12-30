"""The admin website's content pages: what the app recommends and says. Super admins and
moderators; a rule that is stricter is named on its endpoint."""

from typing import Annotated

from fastapi import APIRouter, BackgroundTasks, Depends, Request, status

from app.controllers import (
    admin_conflicts_controller,
    admin_ingredients_controller,
    admin_products_controller,
    admin_rules_controller,
    admin_suggestions_controller,
)
from app.core.dependencies import CurrentAdmin, CurrentSuperAdmin
from app.core.upload import read_body
from app.routes.admin_routes import DB, private_answer
from app.schemas.admin_content import (
    AdminIngredientOut,
    AdminProductOut,
    ConflictCreate,
    ConflictOut,
    ConflictUpdate,
    IngredientCreate,
    IngredientSaved,
    IngredientUpdate,
    ProductCreate,
    ProductSaved,
    ProductUpdate,
    SuggestionOut,
    SuggestionUpdate,
)
from app.schemas.admin_rules import RuleCreate, RuleOut, RuleUpdate
from app.services.product_picture_service import MAX_BYTES

ingredients_router = APIRouter(
    prefix="/admin/ingredients",
    tags=["Admin ingredients"],
    dependencies=[Depends(private_answer)],
)
conflicts_router = APIRouter(
    prefix="/admin/conflicts", tags=["Admin conflicts"], dependencies=[Depends(private_answer)]
)
products_router = APIRouter(
    prefix="/admin/products", tags=["Admin products"], dependencies=[Depends(private_answer)]
)
rules_router = APIRouter(
    prefix="/admin/rules", tags=["Admin rules"], dependencies=[Depends(private_answer)]
)
suggestions_router = APIRouter(
    prefix="/admin/suggestions", tags=["Admin review list"], dependencies=[Depends(private_answer)]
)


@ingredients_router.get("", response_model=list[AdminIngredientOut])
def list_ingredients(admin: CurrentAdmin, db: DB):
    """Every ingredient by name, with the number of active products that contain it."""
    return admin_ingredients_controller.list_all(db)


@ingredients_router.post(
    "", response_model=AdminIngredientOut, status_code=status.HTTP_201_CREATED
)
def add_ingredient(data: IngredientCreate, admin: CurrentAdmin, db: DB):
    """409 `ingredient_exists` (upper and lower case count as the same name)."""
    return admin_ingredients_controller.create(db, admin, data)


@ingredients_router.patch("/{ingredient_id}", response_model=IngredientSaved)
def change_ingredient(
    ingredient_id: int,
    data: IngredientUpdate,
    admin: CurrentAdmin,
    db: DB,
    background: BackgroundTasks,
):
    """Changing the pregnancy flag pauses or resumes steps in saved routines: without `confirm`
    nothing is saved and 409 `confirmation_needed` says how many (details = SafetyImpact). Only a
    super admin may remove a flag (403 `super_admin_required`). 409 `ingredient_exists`,
    `ingredient_protected`; 404 `ingredient_not_found`."""
    return admin_ingredients_controller.update(db, admin, ingredient_id, data, background)


@ingredients_router.delete("/{ingredient_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_ingredient(ingredient_id: int, admin: CurrentAdmin, db: DB) -> None:
    """Only one that nothing uses: 409 `ingredient_in_use` (details.used_by)."""
    admin_ingredients_controller.delete(db, admin, ingredient_id)


@conflicts_router.get("", response_model=list[ConflictOut])
def list_conflicts(admin: CurrentAdmin, db: DB):
    """Every pair, by name."""
    return admin_conflicts_controller.list_all(db)


@conflicts_router.post("", response_model=ConflictOut, status_code=status.HTTP_201_CREATED)
def add_conflict(data: ConflictCreate, admin: CurrentAdmin, db: DB):
    """Applies the next time a routine is saved. 409 `conflict_exists` (in any order), 404
    `ingredient_not_found`."""
    return admin_conflicts_controller.create(db, admin, data)


@conflicts_router.patch("/{conflict_id}", response_model=ConflictOut)
def change_conflict(conflict_id: int, data: ConflictUpdate, admin: CurrentAdmin, db: DB):
    """The reason, which users read. 404 `conflict_not_found`."""
    return admin_conflicts_controller.update(db, admin, conflict_id, data)


@conflicts_router.delete("/{conflict_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_conflict(conflict_id: int, admin: CurrentAdmin, db: DB) -> None:
    """The two may share an evening again, from the next time a routine is saved."""
    admin_conflicts_controller.delete(db, admin, conflict_id)


@products_router.get("", response_model=list[AdminProductOut])
def list_products(admin: CurrentAdmin, db: DB):
    """Every product by brand and name, retired ones too."""
    return admin_products_controller.list_all(db)


@products_router.post("", response_model=AdminProductOut, status_code=status.HTTP_201_CREATED)
def add_product(data: ProductCreate, admin: CurrentAdmin, db: DB):
    """Offered to nobody until a rule uses it. 409 `product_exists`, 422 `unknown_ingredient`.
    With `suggestion_id` the suggestion is marked as added too: 404 `suggestion_not_found`, 409
    `suggestion_added`."""
    return admin_products_controller.create(db, admin, data)


@products_router.patch("/{product_id}", response_model=ProductSaved)
def change_product(
    product_id: int,
    data: ProductUpdate,
    admin: CurrentAdmin,
    db: DB,
    background: BackgroundTasks,
):
    """Changing the ingredients pauses or resumes steps in saved routines: without `confirm`
    nothing is saved and 409 `confirmation_needed` says how many (details = SafetyImpact). Only a
    super admin may remove an ingredient or offer the product to sensitive skin (403
    `super_admin_required`). `is_active` false = retired: 409 `last_product_of_rule`
    (details.rules). 409 `product_exists`, `product_in_rule`; 404 `product_not_found`; 422
    `unknown_ingredient`."""
    return admin_products_controller.update(db, admin, product_id, data, background)


async def picture_body(request: Request, _admin: CurrentAdmin) -> bytes:
    """Never read without a valid admin token."""
    file = await read_body(request, MAX_BYTES)
    if file is None:
        raise admin_products_controller.picture_refused("The picture is larger than 10 MB")
    return file


PICTURE_IN_DOCS = {
    "requestBody": {
        "required": True,
        "content": {
            kind: {"schema": {"type": "string", "format": "binary"}}
            for kind in ("image/jpeg", "image/png")
        },
    }
}


@products_router.put(
    "/{product_id}/picture", response_model=AdminProductOut, openapi_extra=PICTURE_IN_DOCS
)
def change_product_picture(
    product_id: int, admin: CurrentAdmin, db: DB, file: Annotated[bytes, Depends(picture_body)]
):
    """The request body is the JPEG or PNG file itself (at most 10 MB). 422 `picture_refused`,
    503 `picture_unavailable`, 404 `product_not_found`."""
    return admin_products_controller.change_picture(db, admin, product_id, file)


@rules_router.get("", response_model=list[RuleOut])
def list_rules(admin: CurrentAdmin, db: DB):
    """Every rule, the base steps first, switched off ones too."""
    return admin_rules_controller.list_all(db)


@rules_router.post("", response_model=RuleOut, status_code=status.HTTP_201_CREATED)
def add_rule(data: RuleCreate, admin: CurrentSuperAdmin, db: DB):
    """Users see it the next time they open their recommendations. 409 `rule_exists` and the limits
    of an active rule (details.problems = every reason): `rule_without_product`,
    `product_wrong_step`, `product_is_medicine`, `retinoid_too_often`, `step_not_every_day`,
    `sunscreen_in_the_evening`; 422 `unknown_concern`, `unknown_product`."""
    return admin_rules_controller.create(db, admin, data)


@rules_router.patch("/{rule_id}", response_model=RuleOut)
def change_rule(rule_id: int, data: RuleUpdate, admin: CurrentSuperAdmin, db: DB):
    """Refused like a new rule, and 409 `base_step_locked`, `base_step_without_safe_product`; 404
    `rule_not_found`. Rules are switched off, never deleted."""
    return admin_rules_controller.update(db, admin, rule_id, data)


@suggestions_router.get("", response_model=list[SuggestionOut])
def list_suggestions(admin: CurrentAdmin, db: DB):
    """Every name typed by users, the last one first, with all three statuses."""
    return admin_suggestions_controller.list_all(db)


@suggestions_router.patch("/{suggestion_id}", response_model=SuggestionOut)
def change_suggestion(suggestion_id: int, data: SuggestionUpdate, admin: CurrentAdmin, db: DB):
    """Reject it, or put it back. 404 `suggestion_not_found`, 409 `suggestion_added`."""
    return admin_suggestions_controller.update(db, admin, suggestion_id, data)
