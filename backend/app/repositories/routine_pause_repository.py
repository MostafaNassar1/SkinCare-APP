"""Pausing steps of the active routine: "referral" (services/referral_service.py) and "safety"
(services/routine_safety_service.py). The two never touch each other's pauses."""

from datetime import date

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Routine, RoutineStep, RoutineStepPause


def paused_steps(db: Session, user_id: int, reason: str) -> list[RoutineStep]:
    """The steps of the active routine that are paused now for this reason, morning first."""
    return list(
        db.scalars(
            select(RoutineStep)
            .join(Routine, Routine.id == RoutineStep.routine_id)
            .join(RoutineStepPause, RoutineStepPause.routine_step_id == RoutineStep.id)
            .where(
                Routine.user_id == user_id,
                Routine.is_active,
                RoutineStepPause.resumed_on.is_(None),
                RoutineStepPause.reason == reason,
            )
            .order_by(RoutineStep.time_of_day.desc(), RoutineStep.step_order)
        )
    )


def pause(step: RoutineStep, today: date, reason: str) -> bool:
    """False (and nothing changes) when the step is already paused for this reason."""
    mine = [p for p in step.pauses if p.reason == reason]
    if any(p.resumed_on is None for p in mine):
        return False
    # resumed earlier today: that pause simply goes on
    again = next((p for p in mine if p.resumed_on == today), None)
    if again is not None:
        again.resumed_on = None
    else:
        step.pauses.append(RoutineStepPause(paused_on=today, reason=reason))
    return True


def resume(step: RoutineStep, today: date, reason: str) -> bool:
    """False when the step was not paused for this reason."""
    open_pauses = [p for p in step.pauses if p.reason == reason and p.resumed_on is None]
    for open_pause in open_pauses:
        if open_pause.paused_on >= today:
            step.pauses.remove(open_pause)  # paused and resumed on one day: it never counted
        else:
            open_pause.resumed_on = today
    return bool(open_pauses)
