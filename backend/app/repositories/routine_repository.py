from collections.abc import Iterable
from datetime import date

from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.orm import Session, contains_eager, selectinload

from app.models import (
    ProductIngredient,
    Routine,
    RoutineLog,
    RoutineStep,
    RoutineStepIngredient,
    User,
    UserProfile,
)


def list_for_user(db: Session, user_id: int) -> list[Routine]:
    """All the user's routines, oldest first, with their steps loaded."""
    return list(
        db.scalars(
            select(Routine)
            .where(Routine.user_id == user_id)
            .options(selectinload(Routine.steps))
            .order_by(Routine.created_at, Routine.id)
        )
    )


def get_active(db: Session, user_id: int) -> Routine | None:
    return db.scalar(
        select(Routine)
        .where(Routine.user_id == user_id, Routine.is_active)
        .options(selectinload(Routine.steps))
    )


def users_with_ingredients(db: Session, ingredient_ids: Iterable[int]) -> list[User]:
    """Users whose active routine holds one of these, in a catalogue product or in their own
    product (as they ticked it). Always in the same order, so row locks cannot cross."""
    ids = list(ingredient_ids)
    in_products = select(ProductIngredient.product_id).where(
        ProductIngredient.ingredient_id.in_(ids)
    )
    ticked = select(RoutineStepIngredient.routine_step_id).where(
        RoutineStepIngredient.ingredient_id.in_(ids)
    )
    holding = (
        select(Routine.user_id)
        .join(RoutineStep, RoutineStep.routine_id == Routine.id)
        .where(
            Routine.is_active,
            or_(RoutineStep.product_id.in_(in_products), RoutineStep.id.in_(ticked)),
        )
    )
    return list(db.scalars(select(User).where(User.id.in_(holding)).order_by(User.id)))


def users_with_product(db: Session, product_id: int) -> list[User]:
    """Users whose active routine holds this catalogue product, in the same fixed order."""
    holding = (
        select(Routine.user_id)
        .join(RoutineStep, RoutineStep.routine_id == Routine.id)
        .where(Routine.is_active, RoutineStep.product_id == product_id)
    )
    return list(db.scalars(select(User).where(User.id.in_(holding)).order_by(User.id)))


def deactivate_all(db: Session, user_id: int) -> None:
    """Before a new routine becomes active (at most one active routine per user)."""
    db.execute(
        update(Routine).where(Routine.user_id == user_id, Routine.is_active).values(is_active=False)
    )


def create(
    db: Session, *, user_id: int, steps: list[RoutineStep], scan_result_id: int | None = None
) -> Routine:
    routine = Routine(user_id=user_id, scan_result_id=scan_result_id, is_active=True, steps=steps)
    db.add(routine)
    db.flush()
    return routine


def delete_routine(db: Session, routine: Routine) -> None:
    """Remove a routine version with its steps and their ticks (ON DELETE CASCADE)."""
    db.delete(routine)
    db.flush()


def move_logs(db: Session, *, user_id: int, log_date: date, moves: dict[int, int]) -> None:
    """Re-attach that day's ticks from old step ids to new ones (old id -> new id): a tick is
    moved, never copied, so badges that count ticks are not inflated."""
    for old_id, new_id in moves.items():
        db.execute(
            update(RoutineLog)
            .where(
                RoutineLog.user_id == user_id,
                RoutineLog.log_date == log_date,
                RoutineLog.routine_step_id == old_id,
            )
            .values(routine_step_id=new_id)
        )


def logged_step_ids(db: Session, user_id: int, log_date: date) -> set[int]:
    """Steps this user ticked on that (local) date."""
    return set(
        db.scalars(
            select(RoutineLog.routine_step_id).where(
                RoutineLog.user_id == user_id, RoutineLog.log_date == log_date
            )
        )
    )


def get_step_in_active_routine(db: Session, user_id: int, step_id: int) -> RoutineStep | None:
    """The step, only if it belongs to this user's ACTIVE routine (never someone else's)."""
    return db.scalar(
        select(RoutineStep)
        .join(Routine, Routine.id == RoutineStep.routine_id)
        .where(RoutineStep.id == step_id, Routine.user_id == user_id, Routine.is_active)
    )


def add_log(db: Session, *, user_id: int, step_id: int, log_date: date) -> None:
    """Tick a step for a day. ON CONFLICT DO NOTHING: ticking twice (or two taps at the same
    moment) leaves exactly one row, thanks to the unique (step, user, date) rule."""
    db.execute(
        pg_insert(RoutineLog)
        .values(routine_step_id=step_id, user_id=user_id, log_date=log_date)
        .on_conflict_do_nothing(
            index_elements=["routine_step_id", "user_id", "log_date"]
        )
    )


def remove_log(db: Session, *, user_id: int, step_id: int, log_date: date) -> None:
    db.execute(
        delete(RoutineLog).where(
            RoutineLog.routine_step_id == step_id,
            RoutineLog.user_id == user_id,
            RoutineLog.log_date == log_date,
        )
    )


def logs_between(db: Session, user_id: int, first: date, last: date) -> dict[date, set[int]]:
    """date -> ids of the steps ticked that day, for every day in [first, last]."""
    rows = db.execute(
        select(RoutineLog.log_date, RoutineLog.routine_step_id).where(
            RoutineLog.user_id == user_id, RoutineLog.log_date.between(first, last)
        )
    )
    by_day: dict[date, set[int]] = {}
    for log_date, step_id in rows:
        by_day.setdefault(log_date, set()).add(step_id)
    return by_day


def count_logs(db: Session, user_id: int) -> int:
    """Every step the user has ever ticked (for the "routine adherence" badges)."""
    return db.scalar(
        select(func.count()).select_from(RoutineLog).where(RoutineLog.user_id == user_id)
    )


def list_reminder_candidates(db: Session) -> list[tuple[User, Routine]]:
    """Users who may get a routine reminder: active, verified, reminders on, with an active
    routine. Loaded in one go (profile and steps included) for the scheduler."""
    return list(
        db.execute(
            select(User, Routine)
            .join(UserProfile, UserProfile.user_id == User.id)
            .join(Routine, (Routine.user_id == User.id) & Routine.is_active)
            .where(
                User.is_active,
                User.email_verified,
                UserProfile.routine_reminders_enabled,
            )
            .options(contains_eager(User.profile), selectinload(Routine.steps))
            .order_by(User.id)
        )
    )
