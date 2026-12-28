"""What the admin website sends and gets on its content pages (Phase 7 Steps 3 to 6)."""

from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, model_validator

from app.models.choices import INGREDIENT_KINDS


def clean_name(value: str) -> str:
    value = " ".join(value.split())  # "Kojic  Acid " and "Kojic Acid" are the same name
    if not value:
        raise ValueError("A name is required")
    if not value.isprintable():
        raise ValueError("The name has a character that cannot be used")
    return value


def clean_text(value: str) -> str | None:
    if "\x00" in value:
        raise ValueError("The text has a character that cannot be used")
    return value.strip() or None


IngredientName = Annotated[str, Field(max_length=100), AfterValidator(clean_name)]
Description = Annotated[str, Field(max_length=500), AfterValidator(clean_text)]
IngredientKind = Literal[INGREDIENT_KINDS]


class AdminIngredientOut(BaseModel):
    id: int
    name: str
    description: str | None
    kind: IngredientKind
    avoid_during_pregnancy: bool  # false = not flagged; it never means "safe in pregnancy"
    products: int  # active products that contain it
    protected: bool  # the fragrance filter finds it by name: no rename, no delete


class IngredientCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: IngredientName
    kind: IngredientKind
    description: Description | None = None
    avoid_during_pregnancy: bool = False


class IngredientUpdate(BaseModel):
    """Only the fields sent are changed; a null description clears it."""

    model_config = ConfigDict(extra="forbid")

    name: IngredientName | None = None
    kind: IngredientKind | None = None
    description: Description | None = None
    avoid_during_pregnancy: bool | None = None
    # true = the admin has seen how many routines this changes (409 `confirmation_needed`)
    confirm: bool = False

    @model_validator(mode="after")
    def no_nulls(self) -> "IngredientUpdate":
        if any(getattr(self, field) is None for field in self.model_fields_set - {"description"}):
            raise ValueError("A field cannot be null: leave it out to keep it")
        return self


class SafetyImpact(BaseModel):
    """How many saved routines a change pauses or resumes. Never who; fewer than 5 users is said
    as null, so a small number cannot point at a person."""

    effect: Literal["pause", "resume"]
    users: int | None  # null = fewer than 5 (and at least 1)
    steps: int | None  # null when users is null
    products: int  # active products that contain the ingredient


class IngredientSaved(BaseModel):
    ingredient: AdminIngredientOut
    impact: SafetyImpact | None  # null = no saved routine changed


def clean_reason(value: str) -> str:
    """One sentence, ending like one: the app shows it after another sentence."""
    value = clean_name(value)
    return value if value[-1] in ".!?" else f"{value}."


ConflictReason = Annotated[str, Field(max_length=300), AfterValidator(clean_reason)]


class IngredientRef(BaseModel):
    id: int
    name: str


class ConflictOut(BaseModel):
    id: int
    first: IngredientRef  # the two by name: a conflict has no direction
    second: IngredientRef
    reason: str


class ConflictCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    ingredient_ids: Annotated[list[int], Field(min_length=2, max_length=2)]
    reason: ConflictReason

    @model_validator(mode="after")
    def two_different(self) -> "ConflictCreate":
        if self.ingredient_ids[0] == self.ingredient_ids[1]:
            raise ValueError("Choose two different ingredients")
        return self


class ConflictUpdate(BaseModel):
    """Only the reason: another pair is another conflict (add it, remove this one)."""

    model_config = ConfigDict(extra="forbid")

    reason: ConflictReason
