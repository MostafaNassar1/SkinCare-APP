"""Notifications can carry details for their screen

Revision ID: 0021
Revises: 0020
Create Date: 2026-12-08

notifications.details (JSONB, nullable): what a screen needs besides the text. First use: the daily
skin forecast keeps its weather numbers (max / min temperature, humidity, UV, wind, air quality),
its headline, tip and sunscreen line, so "Today's skin forecast" (screen 29) shows them as the
approved design does (the student's choice A, 2026-12-08). Older notifications have none.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from alembic import op

revision: str = "0021"
down_revision: str | None = "0020"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "notifications",
        sa.Column("details", postgresql.JSONB(astext_type=sa.Text()), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("notifications", "details")
