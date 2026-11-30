"""Dermatologist referrals: treatment steps paused until the user decides

Revision ID: 0015
Revises: 0014
Create Date: 2026-11-30

- referrals: one row per user who was told to see a dermatologist (why, and what they chose).
- routine_step_pauses: the days a step was paused. Kept as periods, so the streak and the calendar
  judge every past day as it was. A step has at most one open pause.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from alembic import op

revision: str = "0015"
down_revision: str | None = "0014"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "referrals",
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.Column(
            "reasons", postgresql.ARRAY(sa.Text()), nullable=False, server_default=sa.text("'{}'")
        ),
        sa.Column("choice", sa.String(10), nullable=True),
        sa.Column(
            "asked_at", sa.DateTime(timezone=True), nullable=False,
            server_default=sa.text("CURRENT_TIMESTAMP"),
        ),
        sa.Column("decided_at", sa.DateTime(timezone=True), nullable=True),
        sa.PrimaryKeyConstraint("user_id", name=op.f("referrals_pkey")),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("referrals_user_id_fkey"), ondelete="CASCADE"
        ),
        sa.CheckConstraint(
            "choice IN ('pause', 'continue')", name=op.f("referrals_choice_check")
        ),
    )  # fmt: skip
    op.create_table(
        "routine_step_pauses",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("routine_step_id", sa.Integer(), nullable=False),
        sa.Column("paused_on", sa.Date(), nullable=False),
        sa.Column("resumed_on", sa.Date(), nullable=True),
        sa.PrimaryKeyConstraint("id", name=op.f("routine_step_pauses_pkey")),
        sa.ForeignKeyConstraint(
            ["routine_step_id"], ["routine_steps.id"],
            name=op.f("routine_step_pauses_routine_step_id_fkey"), ondelete="CASCADE",
        ),
        sa.CheckConstraint(
            "resumed_on > paused_on", name=op.f("routine_step_pauses_dates_check")
        ),
    )  # fmt: skip
    op.create_index(
        "idx_routine_step_pauses_routine_step_id", "routine_step_pauses", ["routine_step_id"]
    )
    op.create_index(
        "uq_routine_step_pauses_one_open", "routine_step_pauses", ["routine_step_id"],
        unique=True, postgresql_where=sa.text("resumed_on IS NULL"),
    )  # fmt: skip


def downgrade() -> None:
    op.drop_table("routine_step_pauses")
    op.drop_table("referrals")
