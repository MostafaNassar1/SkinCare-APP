"""A saved routine must not keep a product that became unsafe (decided 2026-11-30).

When the user declares a pregnancy or an allergy, every step of the active routine whose product
contains such an ingredient is paused (any step: a cleanser or a sunscreen can hold an allergen).
Unlike a dermatologist referral there is no "continue": the user picks a safe product or removes
the step (both by saving the routine: a new version, which only accepts safe products).

- Correcting the answer (e.g. an allergy ticked by mistake) brings the step back.
- The user's OWN product is paused when the problem is new. Saving it again after the warning is
  their decision (2026-10-29), so a problem they already know about never pauses it again.

How to use: `before = snapshot(...)`, change the profile or the allergies, `refresh(..., before)`.
The caller commits.

When an ADMIN changes what is unsafe (Phase 7 Step 3), `change_for_everyone` does the same for
every user whose saved routine may be concerned. The two directions wait for each other
(`ingredient_repository.hold_safety_data` / `lock_safety_data`): without it, a user saving a routine
or declaring a pregnancy at the same moment as the admin's change would be missed by both.
"""

from collections.abc import Callable
from dataclasses import dataclass

from sqlalchemy.orm import Session

from app.models import RoutineStep, User
from app.repositories import (
    ingredient_repository,
    product_repository,
    routine_pause_repository,
    routine_repository,
    user_repository,
)
from app.services import recommendation_service
from app.services.local_time import user_today

SAFETY = "safety"


@dataclass(frozen=True)
class Unsafe:
    """The ingredients this user must not use, by reason."""

    pregnancy: frozenset[int]
    allergy: frozenset[int]

    @property
    def all(self) -> frozenset[int]:
        return self.pregnancy | self.allergy


@dataclass(frozen=True)
class Problem:
    reason: str  # pregnancy | allergy
    ingredient: str


@dataclass(frozen=True)
class PausedStep:
    step: RoutineStep
    product_name: str | None
    image_url: str | None  # the catalogue product's picture (None for an own product)
    problems: list[Problem]


@dataclass(frozen=True)
class Changed:
    """What one refresh did to one user's routine."""

    user_id: int
    paused: int = 0  # steps
    resumed: int = 0


def snapshot(db: Session, user: User) -> Unsafe:
    """Call it BEFORE changing the user's answers: from here to the commit, an admin cannot change
    what is unsafe (and one who is doing it is waited for)."""
    ingredient_repository.hold_safety_data(db)
    return _unsafe(db, user)


def _unsafe(db: Session, user: User) -> Unsafe:
    safety = recommendation_service.safety_for(db, user)
    return Unsafe(
        pregnancy=safety.pregnancy_unsafe_ids if safety.pregnant else frozenset(),
        allergy=safety.avoid_ids,
    )


def refresh(db: Session, user: User, before: Unsafe) -> Changed:
    db.flush()  # the new answers must be visible to the queries
    user_repository.lock(db, user.id)  # two changes at once are judged one after the other
    routine = routine_repository.get_active(db, user.id)
    if routine is None:
        return Changed(user.id)
    unsafe = _unsafe(db, user)
    # per reason: an allergy to something already known as unsafe in pregnancy is a new problem
    new = (unsafe.pregnancy - before.pregnancy) | (unsafe.allergy - before.allergy)
    contents = _contents(db, routine.steps)
    today = user_today(user)
    paused_now = resumed = 0
    for step in routine.steps:
        inside = contents[step.id]
        if not inside & unsafe.all:
            resumed += routine_pause_repository.resume(step, today, SAFETY)
        elif step.custom_product_name is None or inside & new:
            paused_now += routine_pause_repository.pause(step, today, SAFETY)
    db.flush()
    return Changed(user.id, paused_now, resumed)


def change_for_everyone(
    db: Session, users: list[User], change: Callable[[], None]
) -> list[Changed]:
    """Make an admin's change (`change`) and pause / resume the steps it makes unsafe / safe again.
    Returns only the users whose routine changed.

    `users` = everyone it may concern, read BEFORE the change: `users_with_ingredients` when an
    ingredient changes, `users_with_product` when a product's contents change (an ingredient just
    added to a product is in nobody's routine yet, so searching by ingredient would miss them).

    The caller holds `lock_safety_data` and commits everything together, or rolls back (that is
    how the website asks "this affects N routines" first: the real change, undone).
    """
    before = {user.id: _unsafe(db, user) for user in users}
    change()
    results = [refresh(db, user, before[user.id]) for user in users]
    return [r for r in results if r.paused or r.resumed]


def paused(db: Session, user: User) -> list[PausedStep]:
    """The steps paused now, with what is unsafe in their product."""
    steps = routine_pause_repository.paused_steps(db, user.id, SAFETY)
    unsafe = _unsafe(db, user)
    contents = _contents(db, steps)
    names = {i.id: i.name for i in ingredient_repository.get_by_ids(db, unsafe.all)}
    products = product_repository.get_by_ids(db, {s.product_id for s in steps if s.product_id})

    def product_name(step: RoutineStep) -> str | None:
        product = products.get(step.product_id)
        return f"{product.brand} {product.name}" if product else step.custom_product_name

    def image_url(step: RoutineStep) -> str | None:
        product = products.get(step.product_id)
        return product.image_url if product else None

    return [
        PausedStep(
            step=step,
            product_name=product_name(step),
            image_url=image_url(step),
            problems=[
                Problem(reason, names[i])
                for reason, ids in (("pregnancy", unsafe.pregnancy), ("allergy", unsafe.allergy))
                for i in sorted(contents[step.id] & ids, key=names.get)
            ],
        )
        for step in steps
    ]


def _contents(db: Session, steps: list[RoutineStep]) -> dict[int, set[int]]:
    """step id -> ingredient ids of its product (the catalogue's, or the ones the user ticked)."""
    of_product = product_repository.ingredient_ids_of_products(
        db, {s.product_id for s in steps if s.product_id is not None}
    )
    ticked = product_repository.ticked_ingredient_ids(db, {s.id for s in steps})
    return {
        s.id: of_product.get(s.product_id, set()) | ticked.get(s.id, set()) for s in steps
    }
