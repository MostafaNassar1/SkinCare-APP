"""Cleansers for oiliness

Revision ID: 0017
Revises: 0016
Create Date: 2026-11-30

The approved product matrix lists two cleansers for oiliness (CeraVe Foaming Cleanser and La
Roche-Posay Effaclar Purifying Foaming Gel), but no rule used them: the Effaclar gel was never
offered to anyone. CeraVe comes first (no fragrance, suitable for sensitive skin); the Effaclar
gel (fragrance) is second. Priority 5, below the acne and whiteheads cleansers (10).

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0017"
down_revision: str | None = "0016"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

PRODUCTS = (
    ("CeraVe", "Foaming Cleanser"),
    ("La Roche-Posay", "Effaclar Purifying Foaming Gel"),
)  # best first


def upgrade() -> None:
    bind = op.get_bind()
    mapping_id = bind.scalar(
        sa.text(
            "INSERT INTO concern_recommendation_mapping (skin_concern_id, step_category, "
            "step_title, product_type, time_of_day, min_severity, priority, days_of_week, notes) "
            "VALUES ((SELECT id FROM skin_concerns WHERE name = 'oiliness'), 'cleanse', "
            "'Cleanse', 'Foaming gel cleanser', 'both', 'mild', 5, 127, "
            "'Removes excess oil without stripping the skin.') RETURNING id"
        )
    )
    for rank, (brand, name) in enumerate(PRODUCTS, start=1):
        bind.execute(
            sa.text(
                "INSERT INTO rule_products (mapping_id, product_id, rank) VALUES (:mapping_id, "
                "(SELECT id FROM products WHERE brand = :brand AND name = :name), :rank)"
            ),
            {"mapping_id": mapping_id, "brand": brand, "name": name, "rank": rank},
        )


def downgrade() -> None:
    # its rule_products go with it (CASCADE); saved steps keep their product (SET NULL)
    op.execute(
        "DELETE FROM concern_recommendation_mapping WHERE step_category = 'cleanse' AND "
        "skin_concern_id = (SELECT id FROM skin_concerns WHERE name = 'oiliness')"
    )
