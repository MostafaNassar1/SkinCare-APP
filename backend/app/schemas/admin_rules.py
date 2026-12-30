"""Rules on the admin website (Phase 7 Step 5)."""

from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, model_validator

from app.models.choices import RULE_TIMES_OF_DAY, SEVERITIES, SKIN_TYPES, STEP_CATEGORIES
from app.schemas.admin_content import Description, clean_name
from app.services.weekdays import WEEKDAYS

# never "severe": severe concerns get no treatment, the app refers the user to a dermatologist
RULE_LEVELS = SEVERITIES[:-1]


def product_ids_once(value: list[int]) -> list[int]:
    if len(set(value)) != len(value):
        raise ValueError("A product was sent twice")
    return value


ShortText = Annotated[str, Field(max_length=100), AfterValidator(clean_name)]
StepCategory = Literal[STEP_CATEGORIES]
TimeOfDay = Literal[RULE_TIMES_OF_DAY]
Level = Literal[RULE_LEVELS]
SkinType = Literal[SKIN_TYPES]
Days = Annotated[list[Literal[WEEKDAYS]], Field(min_length=1, max_length=7)]
# base steps have 0: their products always come after those of a concern
Priority = Annotated[int, Field(ge=1, le=100)]
ProductIds = Annotated[list[int], Field(max_length=20), AfterValidator(product_ids_once)]


class RuleConcern(BaseModel):
    id: int
    name: str  # as shown to users: "Dark spots"


class RuleProductOut(BaseModel):
    id: int
    brand: str
    name: str
    image_url: str | None
    is_active: bool  # false = retired: not offered


class RuleOut(BaseModel):
    id: int
    concern: RuleConcern | None  # null = a base step, for everyone
    step_category: StepCategory
    step_title: str  # "Anti-Aging Treatment"; users read it
    product_type: str  # "Retinol serum or cream"; users read it
    description: str | None  # users read it
    time_of_day: TimeOfDay
    min_severity: Literal[SEVERITIES]
    skin_type: SkinType | None  # null = any
    days: list[Literal[WEEKDAYS]]
    priority: int
    is_active: bool
    products: list[RuleProductOut]  # best first
    # what is wrong with an active rule since a product changed; such a product is not offered
    problems: list[str]


class RuleCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    concern_id: int  # the three base steps exist already
    step_category: StepCategory
    step_title: ShortText
    product_type: ShortText
    description: Description | None = None
    time_of_day: TimeOfDay
    min_severity: Level
    skin_type: SkinType | None = None
    days: Days
    priority: Priority
    products: ProductIds  # best first
    is_active: bool


class RuleUpdate(BaseModel):
    """Only the fields sent are changed; `products` is always the whole list, best first. The
    concern and the kind of step never change."""

    model_config = ConfigDict(extra="forbid")

    step_title: ShortText | None = None
    product_type: ShortText | None = None
    description: Description | None = None  # null clears it
    time_of_day: TimeOfDay | None = None
    min_severity: Level | None = None
    skin_type: SkinType | None = None  # null = any
    days: Days | None = None
    priority: Priority | None = None
    products: ProductIds | None = None
    is_active: bool | None = None

    @model_validator(mode="after")
    def no_nulls(self) -> "RuleUpdate":
        may_be_null = {"description", "skin_type"}
        if any(getattr(self, field) is None for field in self.model_fields_set - may_be_null):
            raise ValueError("A field cannot be null: leave it out to keep it")
        return self
