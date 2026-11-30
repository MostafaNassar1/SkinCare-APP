from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.models import (
    ConcernRecommendationMapping,
    Referral,
    Routine,
    RoutineStep,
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
