"""Products on the admin website (pages 8 and 9): the real products the app recommends.

What a product contains decides who may use it, so changing it pauses / resumes the steps of saved
routines in the same transaction (like an ingredient's pregnancy flag). Every admin may make a
product stricter (add an ingredient, stop offering it to sensitive skin); only a super admin may
make it less strict (the student's decision, 2026-12-28).

Products are retired, never deleted: routines that already use one keep it. A new product is
offered to nobody until a rule uses it.
"""

import logging
from datetime import date

from fastapi import BackgroundTasks
from sqlalchemy.orm import Session

from app.core.admin_access import check_super_admin
from app.core.config import get_settings
from app.core.exceptions import AppError
from app.models import Admin, Product
from app.repositories import (
    ingredient_repository,
    product_repository,
    routine_repository,
    suggestion_repository,
)
from app.schemas.admin_content import (
    AdminProductOut,
    ProductContent,
    ProductCreate,
    ProductSaved,
    ProductUpdate,
)
from app.services import (
    audit_service,
    notification_service,
    product_picture_service,
    routine_safety_service,
    rule_limits_service,
    safety_change_service,
    suggestion_service,
)
from app.services.image_storage_service import ImageStorageError
from app.services.product_picture_service import PictureRefused

logger = logging.getLogger("app.products")

AREA = "products"
Contents = dict[int, str | None]  # ingredient id -> the concentration the brand states


def _label(product: Product) -> str:
    return f"{product.brand} {product.name}"


def _out(db: Session, products: list[Product]) -> list[AdminProductOut]:
    ids = [p.id for p in products]
    contents = product_repository.contents(db, ids)
    rules = product_repository.active_rule_counts(db, ids)
    fields = AdminProductOut.model_fields.keys() - {"ingredients", "rules"}
    return [
        AdminProductOut(
            **{field: getattr(p, field) for field in fields},
            ingredients=[
                ProductContent(id=i.id, name=i.name, concentration=concentration)
                for i, concentration in contents.get(p.id, [])
            ],
            rules=rules.get(p.id, 0),
        )
        for p in products
    ]


def _get(db: Session, product_id: int) -> Product:
    product = product_repository.get(db, product_id)
    if product is None:
        raise AppError(404, "product_not_found", "Product not found")
    return product


def _check_name(db: Session, brand: str, name: str, *, except_id: int | None = None) -> None:
    if product_repository.name_exists(db, brand, name, except_id=except_id):
        raise AppError(409, "product_exists", "This brand already has a product with this name")


def _names(db: Session, contents: Contents) -> list[str]:
    """For the audit log: ["Niacinamide 15%", "Retinol"]. Refuses an ingredient we don't have."""
    names = {i.id: i.name for i in ingredient_repository.get_by_ids(db, contents)}
    if names.keys() != contents.keys():
        raise AppError(422, "unknown_ingredient", "Unknown ingredient.")
    return sorted(f"{names[i]} {c}" if c else names[i] for i, c in contents.items())


def _for_audit(value: object) -> object:
    return value.isoformat() if isinstance(value, date) else value


def _check_can_retire(db: Session, product: Product) -> None:
    rules = product_repository.rules_left_empty(db, product.id)
    if rules:
        raise AppError(
            409,
            "last_product_of_rule",
            f"“{rules[0]}” would have no product left to offer",
            {"rules": rules},
        )
    base_steps = rule_limits_service.base_steps_needing(db, product)
    if base_steps:
        raise AppError(
            409,
            "last_product_of_rule",
            f"“{base_steps[0]}” would have no product left that suits sensitive skin and pregnancy",
            {"rules": base_steps},
        )


def list_all(db: Session) -> list[AdminProductOut]:
    return _out(db, product_repository.list_all(db))


def create(db: Session, admin: Admin, data: ProductCreate) -> AdminProductOut:
    ingredient_repository.lock_safety_data(db)
    suggested = None
    if data.suggestion_id is not None:
        suggested = suggestion_service.open_group(db, data.suggestion_id)
    _check_name(db, data.brand, data.name)
    contents = {i.id: i.concentration for i in data.ingredients}
    after = data.model_dump(mode="json", exclude_none=True)
    after["ingredients"] = _names(db, contents)
    values = data.model_dump(exclude={"ingredients", "suggestion_id"})
    product = product_repository.add(db, Product(**values))
    product_repository.set_contents(db, product.id, contents)
    if suggested:
        suggestion_repository.decide(db, suggested, "added", product.id)
    audit_service.record(
        db, admin, "product.created",
        area=AREA, target_id=product.id, label=_label(product), after=after,
    )  # fmt: skip
    db.commit()
    return _out(db, [product])[0]


def update(
    db: Session,
    admin: Admin,
    product_id: int,
    data: ProductUpdate,
    background: BackgroundTasks,
) -> ProductSaved:
    ingredient_repository.lock_safety_data(db)
    product = _get(db, product_id)
    label = _label(product)
    sent = data.model_dump(exclude_unset=True, exclude={"confirm", "ingredients"})
    new = {f: v for f, v in sent.items() if getattr(product, f) != v}
    old_contents = {i.id: c for i, c in product_repository.contents(db, [product.id])[product.id]}
    new_contents = old_contents
    if data.ingredients is not None:
        new_contents = {i.id: i.concentration for i in data.ingredients}
    if not new and new_contents == old_contents:
        db.rollback()  # lets go of the lock
        return ProductSaved(product=_out(db, [product])[0], impact=None)

    if old_contents.keys() - new_contents.keys() or new.get("suitable_for_sensitive"):
        check_super_admin(admin)
    if "brand" in new or "name" in new:
        _check_name(
            db, new.get("brand", product.brand), new.get("name", product.name),
            except_id=product.id,
        )  # fmt: skip
    if "step_category" in new and product_repository.in_a_rule(db, product.id):
        raise AppError(
            409, "product_in_rule", "A rule offers this product for its step: remove it there first"
        )
    if new.get("is_active") is False:
        _check_can_retire(db, product)

    before = {f: _for_audit(getattr(product, f)) for f in new}
    after = {f: _for_audit(v) for f, v in new.items()}
    if new_contents != old_contents:
        before["ingredients"] = _names(db, old_contents)
        after["ingredients"] = _names(db, new_contents)

    def change() -> None:
        for field, value in new.items():
            setattr(product, field, value)
        product_repository.set_contents(db, product.id, new_contents)

    if new_contents.keys() != old_contents.keys():
        users = routine_repository.users_with_product(db, product.id)
        changes = routine_safety_service.change_for_everyone(db, users, change)
    else:
        change()
        changes = []
    impact = safety_change_service.confirm(db, changes, products=1, confirmed=data.confirm)
    notifications = safety_change_service.tell(db, changes)
    audit_service.record(
        db, admin, "product.updated",
        area=AREA, target_id=product.id, label=label, before=before, after=after,
    )  # fmt: skip
    db.commit()
    notification_service.push_after_response(background, db, notifications)
    return ProductSaved(product=_out(db, [product])[0], impact=impact)


def picture_refused(message: str) -> AppError:
    return AppError(422, "picture_refused", message)


def change_picture(db: Session, admin: Admin, product_id: int, file: bytes) -> AdminProductOut:
    _get(db, product_id)
    try:
        picture = product_picture_service.prepare(file)
    except PictureRefused as error:
        raise picture_refused(str(error)) from error
    db.rollback()  # nothing stays open while the picture travels
    try:
        image_url = product_picture_service.store(get_settings(), picture)
    except ImageStorageError as error:
        logger.error("Product picture not stored: %s", error)
        raise AppError(503, "picture_unavailable", "The picture could not be stored") from error

    ingredient_repository.lock_safety_data(db)
    product = _get(db, product_id)
    before = product.image_url
    product.image_url = image_url
    product.image_source_url = product.source_url  # where it comes from (never shown in the app)
    audit_service.record(
        db, admin, "product.picture_changed",
        area=AREA, target_id=product.id, label=_label(product),
        before={"image_url": before}, after={"image_url": image_url},
    )  # fmt: skip
    db.commit()
    return _out(db, [product])[0]
