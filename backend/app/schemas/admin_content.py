"""What the admin website sends and gets on its content pages (Phase 7 Steps 3 to 6)."""

from datetime import date, datetime
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, model_validator

from app.models.choices import INGREDIENT_KINDS, PRODUCT_SUGGESTION_STATUSES, STEP_CATEGORIES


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

    effect: Literal["pause", "resume", "both"]  # both = some steps paused, others back
    users: int | None  # null = fewer than 5 (and at least 1)
    steps: int | None  # null when users is null
    products: int  # active products the change touches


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


def required_text(value: str) -> str:
    text = clean_text(value)
    if text is None:
        raise ValueError("This text is required")
    return text


def clean_official_page(value: str) -> str:
    value = value.strip()
    if not value.startswith("https://") or not value.isprintable() or " " in value:
        raise ValueError("The official page must be a link that starts with https://")
    return value


def not_in_future(value: date) -> date:
    if value > date.today():
        raise ValueError("The date is in the future")
    return value


Brand = Annotated[str, Field(max_length=100), AfterValidator(clean_name)]
ProductName = Annotated[str, Field(max_length=200), AfterValidator(clean_name)]
StepCategory = Literal[STEP_CATEGORIES]
Directions = Annotated[str, Field(max_length=1000), AfterValidator(required_text)]
InciList = Annotated[str, Field(max_length=10_000), AfterValidator(required_text)]
OfficialPage = Annotated[str, Field(max_length=500), AfterValidator(clean_official_page)]
CheckedOn = Annotated[date, AfterValidator(not_in_future)]


class ProductContent(BaseModel):
    id: int
    name: str
    concentration: str | None


class AdminProductOut(BaseModel):
    id: int
    brand: str
    name: str
    step_category: StepCategory
    directions: str
    inci_list: str  # reference only: the filters use `ingredients`
    ingredients: list[ProductContent]
    suitable_for_sensitive: bool
    source_url: str  # the brand's official page; never shown in the app
    checked_on: date
    image_url: str | None
    is_active: bool
    rules: int  # active rules that offer it; 0 = no user is offered it yet


class ProductContentIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: int
    concentration: Annotated[str, Field(max_length=50), AfterValidator(clean_text)] | None = None


def each_once(value: list[ProductContentIn]) -> list[ProductContentIn]:
    if len({i.id for i in value}) != len(value):
        raise ValueError("An ingredient was sent twice")
    return value


ProductContents = Annotated[
    list[ProductContentIn], Field(max_length=100), AfterValidator(each_once)
]


class ProductCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    brand: Brand
    name: ProductName
    step_category: StepCategory
    directions: Directions
    inci_list: InciList
    ingredients: ProductContents  # may be empty, but must be sent: it is what the filters use
    suitable_for_sensitive: bool
    source_url: OfficialPage
    checked_on: CheckedOn
    # "Add to products" on the review list: marked as added when this product is saved
    suggestion_id: int | None = None


class ProductUpdate(BaseModel):
    """Only the fields sent are changed; `ingredients` is always the whole list."""

    model_config = ConfigDict(extra="forbid")

    brand: Brand | None = None
    name: ProductName | None = None
    step_category: StepCategory | None = None
    directions: Directions | None = None
    inci_list: InciList | None = None
    ingredients: ProductContents | None = None
    suitable_for_sensitive: bool | None = None
    source_url: OfficialPage | None = None
    checked_on: CheckedOn | None = None
    is_active: bool | None = None  # false = retired
    # true = the admin has seen how many routines this changes (409 `confirmation_needed`)
    confirm: bool = False

    @model_validator(mode="after")
    def no_nulls(self) -> "ProductUpdate":
        if any(getattr(self, field) is None for field in self.model_fields_set):
            raise ValueError("A field cannot be null: leave it out to keep it")
        return self


class ProductSaved(BaseModel):
    product: AdminProductOut
    impact: SafetyImpact | None  # null = no saved routine changed


class SuggestionOut(BaseModel):
    """A product name typed by one or more users (capitals and extra spaces do not count)."""

    id: int
    name: str  # as typed last
    step_category: StepCategory
    status: Literal[PRODUCT_SUGGESTION_STATUSES]
    sent_at: datetime  # when the last new user typed it
    users: int  # how many asked, never who
    product: str | None  # the catalogue product it became


class SuggestionUpdate(BaseModel):
    """Reject it, or put a rejected one back; adding it is saving the product."""

    model_config = ConfigDict(extra="forbid")

    status: Literal["pending", "rejected"]
