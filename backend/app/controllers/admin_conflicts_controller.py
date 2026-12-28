"""Conflicts on the admin website (page 7): two ingredients never used at the same time of the same
day. "Too strong together" is not "unsafe for this person": a saved routine stays as it is, and the
change applies the next time a routine is saved (routine_builder_service)."""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Admin, IngredientConflict
from app.repositories import conflict_repository, ingredient_repository
from app.schemas.admin_content import ConflictCreate, ConflictOut, ConflictUpdate, IngredientRef
from app.services import audit_service

AREA = "ingredient_conflicts"


def _out(conflict: IngredientConflict, names: dict[int, str]) -> ConflictOut:
    ids = (conflict.ingredient_a_id, conflict.ingredient_b_id)
    first, second = sorted(
        (IngredientRef(id=i, name=names[i]) for i in ids), key=lambda ref: ref.name.lower()
    )
    return ConflictOut(id=conflict.id, first=first, second=second, reason=conflict.reason)


def _names(db: Session, conflict: IngredientConflict) -> dict[int, str]:
    ids = (conflict.ingredient_a_id, conflict.ingredient_b_id)
    return {i.id: i.name for i in ingredient_repository.get_by_ids(db, ids)}


def _label(out: ConflictOut) -> str:
    return f"{out.first.name} + {out.second.name}"


def _get(db: Session, conflict_id: int) -> IngredientConflict:
    conflict = conflict_repository.get(db, conflict_id)
    if conflict is None:
        raise AppError(404, "conflict_not_found", "Conflict not found")
    return conflict


def list_all(db: Session) -> list[ConflictOut]:
    names = {i.id: i.name for i in ingredient_repository.list_all(db)}
    conflicts = [_out(c, names) for c in conflict_repository.list_all(db)]
    return sorted(conflicts, key=lambda c: (c.first.name.lower(), c.second.name.lower()))


def create(db: Session, admin: Admin, data: ConflictCreate) -> ConflictOut:
    # nobody deletes one of the two, adds the same pair or saves a routine meanwhile
    ingredient_repository.lock_safety_data(db)
    a_id, b_id = sorted(data.ingredient_ids)
    names = {i.id: i.name for i in ingredient_repository.get_by_ids(db, (a_id, b_id))}
    if len(names) < 2:
        raise AppError(404, "ingredient_not_found", "Ingredient not found")
    if conflict_repository.pair_exists(db, a_id, b_id):
        raise AppError(409, "conflict_exists", "These two are already in conflict")
    out = _out(conflict_repository.add(db, a_id=a_id, b_id=b_id, reason=data.reason), names)
    audit_service.record(
        db, admin, "conflict.created",
        area=AREA, target_id=out.id, label=_label(out), after={"reason": out.reason},
    )  # fmt: skip
    db.commit()
    return out


def update(db: Session, admin: Admin, conflict_id: int, data: ConflictUpdate) -> ConflictOut:
    ingredient_repository.lock_safety_data(db)
    conflict = _get(db, conflict_id)
    names, before = _names(db, conflict), conflict.reason
    if before == data.reason:
        db.rollback()  # lets go of the lock
        return _out(conflict, names)
    conflict.reason = data.reason
    out = _out(conflict, names)
    audit_service.record(
        db, admin, "conflict.updated",
        area=AREA, target_id=out.id, label=_label(out),
        before={"reason": before}, after={"reason": out.reason},
    )  # fmt: skip
    db.commit()
    return out


def delete(db: Session, admin: Admin, conflict_id: int) -> None:
    ingredient_repository.lock_safety_data(db)
    conflict = _get(db, conflict_id)
    out = _out(conflict, _names(db, conflict))
    audit_service.record(
        db, admin, "conflict.deleted",
        area=AREA, target_id=out.id, label=_label(out), before={"reason": out.reason},
    )  # fmt: skip
    conflict_repository.remove(db, conflict)
    db.commit()
