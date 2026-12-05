"""What the app shows right after the skin quiz ("Your skin profile", Phase 4 Step 6).

The app hard-codes no concern, level or message (Phase 4 plan), so the words come from here:
- the skin type with a short description (texts written once here, checked by the student);
- the skin tone type (Fitzpatrick 1-6) and why it is asked;
- the visible concerns the quiz found, with their display names from the database;
- the dermatologist messages, the same texts as the recommendations (one source each).
Wording rules: "visible concern", never disease, diagnosis or cure, never "healthy skin".
"""

from dataclasses import dataclass

from sqlalchemy.orm import Session

from app.models import User
from app.repositories import skin_concern_repository
from app.services import concern_explanation_service, concern_service, skin_quiz_service

SKIN_TYPES = {
    "normal": ("Normal", "Balanced: not very oily or dry, and it rarely reacts to products."),
    "oily": (
        "Oily",
        "Your skin makes more oil than average, so it can look shiny and get clogged pores.",
    ),
    "dry": ("Dry", "Your skin makes less oil, so it can feel tight, rough or flaky."),
    "combination": (
        "Combination",
        "Oilier on the forehead, nose and chin (the T-zone), normal or dry elsewhere.",
    ),
    "sensitive": (
        "Sensitive",
        "Your skin often reacts to new products, so your routine keeps to gentle products.",
    ),
}

def skin_type_label(skin_type: str | None) -> str | None:
    """The word the app shows for a skin type code ("combination" -> "Combination")."""
    return SKIN_TYPES[skin_type][0] if skin_type in SKIN_TYPES else None


SKIN_TONE_DESCRIPTION = (
    "Type {scale} of 6 on the Fitzpatrick scale, from how your skin reacts to the sun. It helps us "
    "check that the photo analysis works equally well for every skin tone."
)

SEVERITY_ORDER = {"severe": 0, "moderate": 1, "mild": 2}


@dataclass(frozen=True)
class FoundConcern:
    name: str
    display_name: str
    severity: str


@dataclass(frozen=True)
class SkinSummary:
    skin_type: str
    skin_type_label: str
    skin_type_description: str
    skin_tone_scale: int
    skin_tone_label: str
    skin_tone_description: str
    concerns: list[FoundConcern]  # most severe first
    dermatologist_message: str | None  # a severe concern: see a dermatologist
    changing_spot_warning: str | None  # reported in the quiz: show it first


def summarize(db: Session, user: User) -> SkinSummary:
    """The saved quiz result of [user] in words (call after the quiz was saved)."""
    profile = user.profile
    label, description = SKIN_TYPES[profile.skin_type]
    found = concern_service.quiz_concerns(user)
    names = {c.name: c.display_name for c in skin_concern_repository.list_all(db)}
    concerns = sorted(
        (
            FoundConcern(name=name, display_name=names.get(name, name), severity=severity)
            for name, severity in found.items()
        ),
        key=lambda c: (SEVERITY_ORDER.get(c.severity, 9), c.display_name),
    )
    changing = skin_quiz_service.changing_spot_from_saved(profile.skin_quiz_answers)
    return SkinSummary(
        skin_type=profile.skin_type,
        skin_type_label=label,
        skin_type_description=description,
        skin_tone_scale=profile.fitzpatrick_scale,
        skin_tone_label=f"Type {profile.fitzpatrick_scale}",
        skin_tone_description=SKIN_TONE_DESCRIPTION.format(scale=profile.fitzpatrick_scale),
        concerns=concerns,
        dermatologist_message=(
            concern_explanation_service.SEVERE_ADVICE
            if any(c.severity == "severe" for c in concerns)
            else None
        ),
        changing_spot_warning=(
            concern_explanation_service.CHANGING_SPOT_WARNING if changing else None
        ),
    )
