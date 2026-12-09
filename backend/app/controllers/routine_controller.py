from datetime import date, timedelta

from fastapi import BackgroundTasks
from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import RoutineStep, User
from app.repositories import ingredient_repository, product_repository, routine_repository
from app.schemas.recommendation import (
    IngredientWarningOut,
    OwnProductCheckIn,
    OwnProductCheckOut,
    OwnProductWarningOut,
    ProductCardOut,
    RoutineIn,
)
from app.schemas.reference import AchievementOut, NewAchievementOut
from app.schemas.routine import (
    HistoryDayOut,
    HistoryOut,
    KeptApartOut,
    PausedForSafetyOut,
    RoutineDayOut,
    RoutineSavedOut,
    RoutineStepOut,
    SafetyProblemOut,
    StepIngredientOut,
    StepLogOut,
    StreakOut,
    UnsafeStepOut,
)
from app.services import (
    achievement_service,
    concern_service,
    notification_service,
    recommendation_service,
    referral_service,
    routine_builder_service,
    routine_safety_service,
    routine_service,
    streak_service,
)
from app.services.local_time import user_today
from app.services.routine_builder_service import StepChoice, check_own_product
from app.services.weekdays import days_sentence, from_mask, to_mask

WARNING_MESSAGES = {
    "pregnancy": "{ingredient} is not advised during pregnancy or breastfeeding.",
    "allergy": "You told us you are allergic to {ingredient}.",
}


PAUSED_MESSAGES = {
    "referral": "This step is paused. You can continue it from the referral alert.",
    "safety": "This step is paused: its product is not safe for you. Choose another product.",
}
SAFETY_MESSAGES = {
    "pregnancy": "Contains {ingredient}, which is not advised during pregnancy or breastfeeding.",
    "allergy": "Contains {ingredient}, which your declared allergies rule out.",
}
PAUSED_FOR_SAFETY_MESSAGE = (
    "These steps are paused because their product is not safe for you. Choose another product, or "
    "remove the step."
)
NO_OTHER_PRODUCT_NOTE = "None of our products for this step is safe for you now, so remove it."


def _no_routine() -> AppError:
    return AppError(
        404, "no_routine", "No routine yet. Take the skin quiz or a scan, then save your routine."
    )


HISTORY_DEFAULT_DAYS = 30
HISTORY_MAX_DAYS = 92  # about 3 months per request


def get_streak(db: Session, user: User) -> StreakOut:
    streak = streak_service.compute_streak(db, user, user_today(user))
    return StreakOut(
        current_days=streak.current_days,
        longest_days=streak.longest_days,
        today_complete=streak.today_complete,
    )


def get_history(db: Session, user: User, start: date | None, end: date | None) -> HistoryOut:
    """The calendar: each day with done/scheduled counts and whether it was complete."""
    today = user_today(user)
    end = end or today
    start = start or end - timedelta(days=HISTORY_DEFAULT_DAYS - 1)
    if end > today:
        raise AppError(422, "date_in_future", "The history cannot include future days.")
    if start > end:
        raise AppError(422, "invalid_date_range", "The start date must be before the end date.")
    if (end - start).days + 1 > HISTORY_MAX_DAYS:
        raise AppError(
            422, "invalid_date_range", f"At most {HISTORY_MAX_DAYS} days can be requested."
        )

    return HistoryOut(
        start=start,
        end=end,
        days=[
            HistoryDayOut(
                date=status.day,
                scheduled_count=status.scheduled_count,
                done_count=status.done_count,
                complete=status.complete,
            )
            for status in streak_service.day_statuses(db, user, start, end)
        ],
    )


def _step_not_found() -> AppError:
    # same answer for a step of another user, of an old routine, or that does not exist
    return AppError(404, "step_not_found", "This step is not part of your current routine.")


def log_step(
    db: Session, user: User, step_id: int, background: BackgroundTasks
) -> StepLogOut:
    """Tick a step as done TODAY (there is no date parameter: past days cannot be changed)."""
    step = routine_repository.get_step_in_active_routine(db, user.id, step_id)
    if step is None:
        raise _step_not_found()
    today = user_today(user)
    if step.needs_product:
        raise AppError(
            409, "product_not_ready", "Tap \"I have it now\" once you have this step's product."
        )
    reason = routine_service.pause_reason(step, today)
    if reason is not None:
        raise AppError(409, "step_paused", PAUSED_MESSAGES[reason], {"reason": reason})
    if not routine_service.step_counts_on(step, today):
        # e.g. a retinoid advised 2-3 nights a week, on one of its rest days
        raise AppError(
            409, "step_not_scheduled_today", "This step is not part of today's routine."
        )

    routine_repository.add_log(db, user_id=user.id, step_id=step.id, log_date=today)
    awarded = achievement_service.award_new(db, user, today)
    db.commit()
    # only after the commit, and once the answer has gone back to the phone
    notification_service.push_after_response(background, db, awarded.notifications)
    return StepLogOut(
        day=get_day(db, user, today),
        new_achievements=[
            NewAchievementOut(
                **AchievementOut.model_validate(a).model_dump(),
                earned_text=achievement_service.earned_text(a),
            )
            for a in awarded.achievements
        ],
    )


def unlog_step(db: Session, user: User, step_id: int) -> StepLogOut:
    """Un-tick a step for today (e.g. tapped by mistake)."""
    step = routine_repository.get_step_in_active_routine(db, user.id, step_id)
    if step is None:
        raise _step_not_found()
    today = user_today(user)
    routine_repository.remove_log(db, user_id=user.id, step_id=step.id, log_date=today)
    db.commit()
    # badges already earned are kept: unticking never takes one away
    return StepLogOut(day=get_day(db, user, today), new_achievements=[])


def get_day(db: Session, user: User, day: date | None) -> RoutineDayOut:
    """The routine as it applied on `day` (default: the user's today), with what was done."""
    today = user_today(user)
    day = day or today
    if day > today:
        raise AppError(422, "date_in_future", "Only today and past days can be viewed.")

    routine = routine_service.find_routine_on(db, user, day)
    if routine is None:
        raise _no_routine()

    done_ids = routine_repository.logged_step_ids(db, user.id, day)
    ticked = product_repository.ticked_ingredient_ids(
        db, [s.id for s in routine.steps if s.custom_product_name is not None]
    )
    ingredient_ids = {s.ingredient_id for s in routine.steps if s.ingredient_id is not None}
    ingredient_ids |= {i for ids in ticked.values() for i in ids}
    names = {i.id: i.name for i in ingredient_repository.get_by_ids(db, ingredient_ids)}
    products = product_repository.get_by_ids(
        db, {s.product_id for s in routine.steps if s.product_id is not None}
    )

    def step_out(step: RoutineStep) -> RoutineStepOut:
        return RoutineStepOut(
            id=step.id,
            mapping_id=step.mapping_id,
            time_of_day=step.time_of_day,
            step_order=step.step_order,
            step_category=step.step_category,
            title=step.title,
            description=step.description,
            product_type=step.product_type,
            ingredient=(
                StepIngredientOut(id=step.ingredient_id, name=names[step.ingredient_id])
                if step.ingredient_id in names
                else None
            ),
            recommended_concentration=step.recommended_concentration,
            days=from_mask(step.days_of_week),
            scheduled=routine_service.step_counts_on(step, day),
            product=(
                ProductCardOut.model_validate(products[step.product_id])
                if step.product_id in products
                else None
            ),
            own_product_name=step.custom_product_name,
            own_product_ingredients=[
                StepIngredientOut(id=i, name=names[i])
                for i in sorted(ticked.get(step.id, ()), key=lambda i: names[i])
            ],
            needs_product=step.needs_product,
            paused=routine_service.is_paused(step, day),
            pause_reason=routine_service.pause_reason(step, day),
            done=step.id in done_ids,
        )

    steps = sorted(routine.steps, key=lambda s: s.step_order)
    scheduled = routine_service.scheduled_steps(routine, day)
    done_count = sum(1 for step in scheduled if step.id in done_ids)
    return RoutineDayOut(
        date=day,
        is_today=day == today,
        can_log=day == today and routine.is_active,
        routine_id=routine.id,
        morning=[step_out(s) for s in steps if s.time_of_day == "morning"],
        evening=[step_out(s) for s in steps if s.time_of_day == "evening"],
        scheduled_count=len(scheduled),
        done_count=done_count,
        complete=bool(scheduled) and done_count == len(scheduled),
    )


def get_paused_for_safety(db: Session, user: User) -> PausedForSafetyOut:
    paused = routine_safety_service.paused(db, user)
    # "choose another product" only where the recommendations still offer this step
    offered: set[tuple[str, int]] = set()
    if paused:
        concerns = concern_service.current_concerns(db, user).concerns
        proposal = recommendation_service.propose(db, user, concerns)
        offered = {(s.time_of_day, s.mapping_id) for s in proposal.steps}

    def can_choose(step: RoutineStep) -> bool:
        return (step.time_of_day, step.mapping_id) in offered

    return PausedForSafetyOut(
        steps=[
            UnsafeStepOut(
                id=p.step.id,
                mapping_id=p.step.mapping_id,
                time_of_day=p.step.time_of_day,
                title=p.step.title,
                product_name=p.product_name,
                image_url=p.image_url,
                problems=[
                    SafetyProblemOut(
                        reason=q.reason,
                        ingredient=q.ingredient,
                        message=SAFETY_MESSAGES[q.reason].format(ingredient=q.ingredient),
                    )
                    for q in p.problems
                ],
                can_choose_another=can_choose(p.step),
                note=None if can_choose(p.step) else NO_OTHER_PRODUCT_NOTE,
            )
            for p in paused
        ],
        message=PAUSED_FOR_SAFETY_MESSAGE if paused else None,
    )


def save_routine(db: Session, user: User, body: RoutineIn) -> RoutineSavedOut:
    """Save the routine as the user wants it (first time and every edit): a new version."""
    def ticked(step) -> frozenset[int]:
        return frozenset(step.own_product.ingredient_ids if step.own_product else ())

    choices = [
        StepChoice(
            time_of_day=step.time_of_day,
            mapping_id=step.mapping_id,
            product_id=step.product_id,
            own_product_name=step.own_product.name.strip() if step.own_product else None,
            own_ingredient_ids=ticked(step),
            has_product=step.has_product,
            days_of_week=to_mask(step.days) if step.days else None,
        )
        for step in body.steps
    ]
    result = routine_builder_service.save(db, user, choices)
    referral_service.refresh(db, user)
    db.commit()
    return RoutineSavedOut(
        day=get_day(db, user, None),
        warnings=[
            OwnProductWarningOut(
                step_title=w.step_title,
                ingredient=w.ingredient,
                reason=w.reason,
                message=WARNING_MESSAGES[w.reason].format(ingredient=w.ingredient),
            )
            for w in result.warnings
        ],
        kept_apart=[
            KeptApartOut(
                time_of_day=k.time_of_day,
                step_title=k.step_title,
                product_name=k.product_name,
                days=from_mask(k.days),
                apart_from=k.apart_from,
                reason=k.reason,
                message=(
                    f"{k.product_name} is on {days_sentence(k.days)}: never on the same "
                    f"{k.time_of_day} as {' or '.join(k.apart_from)}. {k.reason}"
                ),
            )
            for k in result.kept_apart
        ],
    )


def mark_product_ready(db: Session, user: User, step_id: int) -> RoutineDayOut:
    """ "I have it now": the step counts from today on (reminders, streak)."""
    step = routine_repository.get_step_in_active_routine(db, user.id, step_id)
    if step is None:
        raise _step_not_found()
    if step.needs_product:  # tapping it twice changes nothing
        routine_builder_service.mark_product_ready(db, user, step)
        db.commit()
    return get_day(db, user, None)


def own_product_check(db: Session, user: User, body: OwnProductCheckIn) -> OwnProductCheckOut:
    """The warnings the save would give for these ticked ingredients, while the user ticks them."""
    return OwnProductCheckOut(
        warnings=[
            IngredientWarningOut(
                ingredient=w.ingredient,
                reason=w.reason,
                message=WARNING_MESSAGES[w.reason].format(ingredient=w.ingredient),
            )
            for w in check_own_product(db, user, body.ingredient_ids)
        ]
    )
