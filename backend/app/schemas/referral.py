from typing import Literal

from pydantic import BaseModel, ConfigDict

from app.models.choices import REFERRAL_CHOICES, STEP_TIMES_OF_DAY


class ReferralReasonOut(BaseModel):
    code: str  # a concern name (severe) or "changing_spot"
    message: str


class PausedStepOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    time_of_day: Literal[STEP_TIMES_OF_DAY]
    title: str


class ReferralOut(BaseModel):
    reasons: list[ReferralReasonOut]  # empty = no referral now
    choice: Literal[REFERRAL_CHOICES] | None  # None = not answered: the steps stay paused
    needs_choice: bool  # show the alert with the two buttons
    recommended: Literal["pause"] = "pause"
    paused_steps: list[PausedStepOut]
    message: str | None  # what the alert says (None = nothing to say)


class ReferralIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    choice: Literal[REFERRAL_CHOICES]
