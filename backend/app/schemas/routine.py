from datetime import date
from typing import Literal

from pydantic import BaseModel

from app.models.choices import PAUSE_REASONS, STEP_CATEGORIES, STEP_TIMES_OF_DAY
from app.schemas.recommendation import OwnProductWarningOut, ProductCardOut
from app.schemas.reference import NewAchievementOut


class StepIngredientOut(BaseModel):
    id: int
    name: str


class RoutineStepOut(BaseModel):
    id: int
    # with time_of_day, the step of GET /me/recommendations it was saved from: the app pre-fills
    # the edit screens with it (None = saved from a rule that no longer exists)
    mapping_id: int | None
    time_of_day: Literal[STEP_TIMES_OF_DAY]
    step_order: int
    step_category: Literal[STEP_CATEGORIES]
    title: str
    description: str | None
    product_type: str  # e.g. "Salicylic acid foaming cleanser" (product types, no brands)
    ingredient: StepIngredientOut | None
    recommended_concentration: str | None  # e.g. "0.5-2%"
    days: list[str]  # scheduled weekdays, e.g. ["mon", "wed", "fri"]
    scheduled: bool  # part of THIS day (e.g. retinol only on its nights; not while waiting)
    product: ProductCardOut | None  # the catalogue product the user chose for this step
    own_product_name: str | None  # or the user's own product
    # what the user ticked their own product contains: sent back unchanged when the routine is
    # edited, or its pregnancy / allergy warnings would be lost (empty for catalogue products)
    own_product_ingredients: list[StepIngredientOut]
    needs_product: bool  # the user does not have the product yet: not counted until they do
    paused: bool  # not counted, cannot be ticked
    # referral -> GET /me/referral (may be continued); safety -> GET /me/routine/paused (may not)
    pause_reason: Literal[PAUSE_REASONS] | None
    done: bool


class SafetyProblemOut(BaseModel):
    reason: Literal["pregnancy", "allergy"]
    ingredient: str
    message: str


class UnsafeStepOut(BaseModel):
    id: int
    # the recommendation step it was saved from (as in GET /me/routine): the app opens "choose
    # another product" on it; null when its rule is gone (the step then leaves at the next save)
    mapping_id: int | None
    time_of_day: Literal[STEP_TIMES_OF_DAY]
    title: str
    product_name: str | None
    image_url: str | None  # the product's picture (null for an own product)
    problems: list[SafetyProblemOut]
    # false when today's recommendations offer no safe product for this step (e.g. every
    # anti-aging product is a retinoid during pregnancy): the step can only be removed
    can_choose_another: bool
    note: str | None  # why there is nothing else to choose (null when can_choose_another)


class PausedForSafetyOut(BaseModel):
    """Steps whose product became unsafe: no "continue" button, only another product."""

    steps: list[UnsafeStepOut]
    message: str | None  # None = nothing is paused for safety


class RoutineDayOut(BaseModel):
    date: date
    is_today: bool
    can_log: bool  # only today can be ticked; past days are view-only
    routine_id: int
    morning: list[RoutineStepOut]
    evening: list[RoutineStepOut]
    scheduled_count: int  # steps scheduled for this day
    done_count: int  # of those, how many were done
    complete: bool  # all scheduled steps done: the day counts for the streak


class StreakOut(BaseModel):
    current_days: int  # complete days in a row up to today (or yesterday if today is not done yet)
    longest_days: int
    today_complete: bool


class HistoryDayOut(BaseModel):
    date: date
    scheduled_count: int
    done_count: int
    complete: bool


class HistoryOut(BaseModel):
    start: date
    end: date
    days: list[HistoryDayOut]  # only days on which the user had a routine


class StepLogOut(BaseModel):
    """The answer to ticking / unticking a step."""

    day: RoutineDayOut  # the updated day, ready for the screen
    new_achievements: list[NewAchievementOut]  # badges earned by this tick: show a celebration


class KeptApartOut(BaseModel):
    """A step whose days the server changed so it never shares a day with a clashing product."""

    time_of_day: Literal[STEP_TIMES_OF_DAY]
    step_title: str
    product_name: str
    days: list[str]  # the days it got, e.g. ["tue", "thu", "sat", "sun"]
    apart_from: list[str]  # the products it is kept apart from
    reason: str  # why, in plain words, e.g. "Together they are too strong for your skin..."
    message: str  # the whole sentence for the screen


class RoutineSavedOut(BaseModel):
    """The answer to saving / editing the routine."""

    day: RoutineDayOut  # today's routine, ready for the screen
    warnings: list[OwnProductWarningOut]  # about the user's own products (they decide)
    kept_apart: list[KeptApartOut]  # steps the server moved to other days, and why
