from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

from app.models.choices import SEVERITIES, SKIN_TYPES


class QuizOptionOut(BaseModel):
    id: str
    label: str


class QuizQuestionOut(BaseModel):
    id: str
    text: str
    options: list[QuizOptionOut]


class SkinQuizOut(BaseModel):
    version: int
    questions: list[QuizQuestionOut]


class SkinQuizAnswers(BaseModel):
    # {question id: option id}, e.g. {"after_washing": "tight", ...}; checked against the quiz
    answers: dict[str, str] = Field(max_length=50)


class FoundConcernOut(BaseModel):
    name: str  # stable code, e.g. "redness"
    display_name: str  # shown in the app, e.g. "Redness"
    severity: Literal[SEVERITIES]


class SkinSummaryOut(BaseModel):
    """The result in words, for the "Your skin profile" screen: the app hard-codes no text."""

    skin_type_label: str  # e.g. "Oily"
    skin_type_description: str
    skin_tone_label: str  # e.g. "Type 3"
    skin_tone_description: str  # what the Fitzpatrick type is and why it is asked
    concerns: list[FoundConcernOut]  # the visible concerns the quiz found, most severe first
    dermatologist_message: str | None  # a severe concern: show the referral
    changing_spot_warning: str | None  # a changing spot was reported: show it first


class SkinQuizResultOut(BaseModel):
    skin_type: Literal[SKIN_TYPES]
    fitzpatrick_scale: int
    is_pregnant_or_breastfeeding: bool
    redness: Literal[SEVERITIES] | None  # the redness concern from the quiz (None = no redness)
    dark_spots: Literal[SEVERITIES] | None  # the dark spots concern (None = none)
    severe_acne: bool  # severe acne signs: the app shows the dermatologist referral
    changing_spot: bool  # idem, whatever the other answers
    completed_at: datetime
    # shown for transparency: how the skin type was reached
    oil_score: int
    dry_score: int
    summary: SkinSummaryOut
