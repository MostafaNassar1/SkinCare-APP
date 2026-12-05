"""Appointment reminders can be turned off

Revision ID: 0019
Revises: 0018
Create Date: 2026-12-05

user_profiles.appointment_reminders_enabled (default true): the "Appointment reminders" switch of
the app's Reminders and forecast screen (Phase 4 Step 7). Until now these reminders were always sent.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0019"
down_revision: str | None = "0018"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "user_profiles",
        sa.Column(
            "appointment_reminders_enabled", sa.Boolean(), server_default=sa.true(), nullable=False
        ),
    )


def downgrade() -> None:
    op.drop_column("user_profiles", "appointment_reminders_enabled")
