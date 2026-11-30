from datetime import date

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import (
    ConcernRecommendationMapping,
    Referral,
    Routine,
    RoutineStep,
    RoutineStepPause,
    SkinConcern,
)


def get(db: Session, user_id: int) -> Referral | None:
    return db.get(Referral, user_id)


def get_locked(db: Session, user_id: int) -> Referral:
    """The user's row (created when missing), locked so two requests never decide at once."""
    db.execute(insert(Referral).values(user_id=user_id).on_conflict_do_nothing())
    return db.scalars(
        select(Referral)
        .where(Referral.user_id == user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    ).one()


def treatment_steps(db: Session, user_id: int, concerns: set[str]) -> list[RoutineStep]:
    """The treatment steps of the active routine that serve one of these concerns."""
    return list(
        db.scalars(
            select(RoutineStep)
            .join(Routine, Routine.id == RoutineStep.routine_id)
            .join(
                ConcernRecommendationMapping,
                ConcernRecommendationMapping.id == RoutineStep.mapping_id,
            )
            .join(SkinConcern, SkinConcern.id == ConcernRecommendationMapping.skin_concern_id)
            .where(
                Routine.user_id == user_id,
                Routine.is_active,
                RoutineStep.step_category == "treat",
                SkinConcern.name.in_(concerns),
            )
            .order_by(RoutineStep.id)
        )
    )


def paused_steps(db: Session, user_id: int) -> list[RoutineStep]:
    """The steps of the active routine that are paused now."""
    return list(
        db.scalars(
            select(RoutineStep)
            .join(Routine, Routine.id == RoutineStep.routine_id)
            .join(RoutineStepPause, RoutineStepPause.routine_step_id == RoutineStep.id)
            .where(
                Routine.user_id == user_id,
                Routine.is_active,
                RoutineStepPause.resumed_on.is_(None),
            )
            .order_by(RoutineStep.time_of_day.desc(), RoutineStep.step_order)  # morning first
        )
    )


def pause(step: RoutineStep, today: date) -> None:
    """Does nothing when the step is already paused."""
    if any(p.resumed_on is None for p in step.pauses):
        return
    # resumed earlier today: that pause simply goes on
    again = next((p for p in step.pauses if p.resumed_on == today), None)
    if again is not None:
        again.resumed_on = None
    else:
        step.pauses.append(RoutineStepPause(paused_on=today))


def resume(step: RoutineStep, today: date) -> None:
    for open_pause in [p for p in step.pauses if p.resumed_on is None]:
        if open_pause.paused_on >= today:
            step.pauses.remove(open_pause)  # paused and resumed on one day: it never counted
        else:
            open_pause.resumed_on = today
