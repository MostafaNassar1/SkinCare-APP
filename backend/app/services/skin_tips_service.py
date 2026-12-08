"""Skin tips (screen 30): short, GENERAL advice for everyone, never about the user's own skin.

Written once here, like the skin quiz questions, and served by GET /skin-tips, so the app hard-codes
no advice and a text can be corrected without a new app version (the student's choice A,
2026-12-08; the Phase 7 admin may manage them later). Texts checked by the student.
Wording rules: visible concerns only, no disease, no medicine, no promise of results.
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class SkinTip:
    id: str  # stable, for the app's list keys
    title: str  # e.g. "Sunscreen"
    accent: str | None  # the line in italics under it, e.g. "every morning"
    text: str  # one short sentence


TIPS: tuple[SkinTip, ...] = (
    SkinTip(
        "sunscreen",
        "Sunscreen",
        "every morning",
        "Even on cloudy days, as the last step of your morning routine.",
    ),
    SkinTip(
        "routine-order",
        "The right order",
        "thin to thick",
        "Cleanser, then serum, then moisturizer, and sunscreen last in the morning.",
    ),
    SkinTip(
        "patience",
        "Patience",
        "is a step too",
        "Most products need 4 to 8 weeks to show a difference.",
    ),
    SkinTip(
        "gentle",
        "Gentle",
        "is enough",
        "Wash with lukewarm water, never hot, and pat your skin dry.",
    ),
    SkinTip(
        "one-at-a-time",
        "One new product",
        "at a time",
        "Wait about two weeks before adding the next, so you know what suits your skin.",
    ),
    SkinTip(
        "patch-test",
        "Patch test",
        "first",
        "Try a new product on a small area for a few days before using it on your face.",
    ),
    SkinTip(
        "hands-off",
        "Hands off",
        "your spots",
        "Squeezing spots can leave marks and spread breakouts.",
    ),
    SkinTip(
        "pillowcase",
        "Fresh pillowcase",
        "every week",
        "It collects oil and dirt that touch your face every night.",
    ),
)


def list_tips() -> tuple[SkinTip, ...]:
    return TIPS
