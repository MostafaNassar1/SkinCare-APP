"""Plain-language reasons for clashing ingredients

Revision ID: 0020
Revises: 0019
Create Date: 2026-12-08

ingredient_conflicts.reason is now shown to users (Phase 5 Step 1.5): when the server puts a product
on other days, and when it refuses two products on the same night. The 5 reasons of the 32 pairs are
reworded in plain language, same meaning (approved by the student, 2026-12-08). Texts only.

Written by hand.
"""

from collections.abc import Sequence

from alembic import op

revision: str = "0020"
down_revision: str | None = "0019"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

# old text -> new text
REWORDED = {
    "Retinoid plus exfoliating acid causes over-exfoliation and irritation.": (
        "Together they are too strong for your skin and can make it red, dry and sore."
    ),
    "Two retinoids together greatly increase irritation.": (
        "Two retinol-type products at once are too strong and can make your skin red, dry and "
        "flaky."
    ),
    "Two exfoliating acids at once over-exfoliate the skin.": (
        "Two peeling acids at once are too strong and can make your skin red and sore."
    ),
    "Benzoyl peroxide can degrade retinoids and adds dryness.": (
        "Benzoyl peroxide can stop retinol from working and dries your skin."
    ),
    "Benzoyl peroxide can degrade retinol and adds dryness.": (
        "Benzoyl peroxide can stop retinol from working and dries your skin."
    ),
    "Benzoyl peroxide oxidises vitamin C, making it less effective.": (
        "Benzoyl peroxide makes vitamin C stop working."
    ),
}


def _set(old: str, new: str, extra: str = "") -> None:
    op.execute(
        f"UPDATE ingredient_conflicts SET reason = '{new}' WHERE reason = '{old}'{extra}"
    )


def upgrade() -> None:
    for old, new in REWORDED.items():
        _set(old, new)


def downgrade() -> None:
    # two old texts became one: benzoyl peroxide + Retinol said "retinol", the others "retinoids"
    with_retinol = (
        " AND (SELECT id FROM ingredients WHERE name = 'Retinol')"
        " IN (ingredient_a_id, ingredient_b_id)"
    )
    bpo_new = "Benzoyl peroxide can stop retinol from working and dries your skin."
    _set(bpo_new, "Benzoyl peroxide can degrade retinol and adds dryness.", with_retinol)
    for old, new in REWORDED.items():
        if new != bpo_new or "retinoids" in old:
            _set(new, old)
