"""Weather tips and badges on the admin website (Phase 7 Step 6)."""

from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, model_validator

from app.models.choices import ACHIEVEMENT_CRITERIA, SKIN_TYPES, WEATHER_CONDITIONS
from app.schemas.admin_content import clean_name, clean_reason

TipText = Annotated[str, Field(max_length=300), AfterValidator(clean_reason)]  # ends with a stop
Weather = Literal[WEATHER_CONDITIONS]
SkinType = Literal[SKIN_TYPES]
Priority = Annotated[int, Field(ge=1, le=10)]

BadgeTitle = Annotated[str, Field(max_length=40), AfterValidator(clean_name)]
BadgeText = Annotated[str, Field(max_length=150), AfterValidator(clean_reason)]
GoalKind = Literal[ACHIEVEMENT_CRITERIA]
Goal = Annotated[int, Field(ge=1, le=1000)]


class NoNulls(BaseModel):
    """Only the fields sent are changed."""

    model_config = ConfigDict(extra="forbid")
    _may_be_null: frozenset[str] = frozenset()

    @model_validator(mode="after")
    def no_nulls(self) -> "NoNulls":
        if any(getattr(self, field) is None for field in self.model_fields_set - self._may_be_null):
            raise ValueError("A field cannot be null: leave it out to keep it")
        return self


class TipConcern(BaseModel):
    id: int
    name: str  # as shown to users


class TipOut(BaseModel):
    id: int
    weather_condition: Weather
    skin_type: SkinType | None  # null = any
    concern: TipConcern | None  # preferred for users with this concern; null = none
    tip_text: str
    priority: int
    is_active: bool


class TipCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    weather_condition: Weather
    skin_type: SkinType | None = None
    concern_id: int | None = None
    tip_text: TipText
    priority: Priority
    is_active: bool = True


class TipUpdate(NoNulls):
    _may_be_null = frozenset({"skin_type", "concern_id"})

    weather_condition: Weather | None = None
    skin_type: SkinType | None = None
    concern_id: int | None = None
    tip_text: TipText | None = None
    priority: Priority | None = None
    is_active: bool | None = None


class BadgeOut(BaseModel):
    id: int
    title: str
    description: str | None  # the goal in words; users read it
    icon_url: str | None  # null = the app's own icon for this kind of goal
    criteria_type: GoalKind
    criteria_value: int
    is_active: bool
    users: int | None  # how many have it; null = fewer than 5 (and at least 1)
    goal_locked: bool  # somebody has it: the kind and the goal no longer change


class BadgeCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    title: BadgeTitle
    description: BadgeText
    criteria_type: GoalKind
    criteria_value: Goal
    is_active: bool = True


class BadgeUpdate(NoNulls):
    title: BadgeTitle | None = None
    description: BadgeText | None = None
    criteria_type: GoalKind | None = None
    criteria_value: Goal | None = None
    is_active: bool | None = None
