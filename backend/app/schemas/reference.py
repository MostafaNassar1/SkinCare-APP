from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict

from app.models.choices import (
    ACHIEVEMENT_CRITERIA,
    DETECTION_METHODS,
    SKIN_TYPES,
    WEATHER_CONDITIONS,
)


class SkinConcernOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str  # stable code used by the API, e.g. "dark_spots"
    display_name: str  # shown in the app, e.g. "Dark spots"
    description: str | None
    # photo = the AI models; questionnaire = the skin quiz alone (e.g. redness, dark spots)
    detection_method: Literal[DETECTION_METHODS]


class AchievementOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    title: str
    description: str | None
    icon_url: str | None
    criteria_type: Literal[ACHIEVEMENT_CRITERIA]  # what is counted, e.g. "streak_days"
    criteria_value: int  # the goal, e.g. 7 (days in a row)


class NewAchievementOut(AchievementOut):
    """A badge just earned (in the answer of a tick or a scan)."""

    # what the user did, e.g. "You completed your routine 3 days in a row." (null: unknown kind)
    earned_text: str | None


class MyAchievementOut(AchievementOut):
    earned: bool
    earned_at: datetime | None
    progress: int  # towards criteria_value, e.g. 4 of 7 (equal to the goal once earned)


class WeatherTipOut(BaseModel):
    id: int
    weather_condition: Literal[WEATHER_CONDITIONS]  # e.g. "humid"
    skin_type: Literal[SKIN_TYPES] | None  # None = for every skin type
    related_concern: str | None  # skin concern code, e.g. "oiliness"
    priority: int
    tip_text: str


class SkinTipOut(BaseModel):
    """A general skin tip (screen 30); never about the user's own skin."""

    id: str
    title: str  # e.g. "Sunscreen"
    accent: str | None  # the line in italics under it, e.g. "every morning"
    text: str
