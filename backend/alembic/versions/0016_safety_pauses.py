"""Routine steps paused because their product became unsafe (pregnancy, allergy)

Revision ID: 0016
Revises: 0015
Create Date: 2026-11-30

routine_step_pauses.reason: 'referral' (the user may continue) or 'safety' (they may not: another
product is needed). A step can be paused for both, so "one open pause" is now per reason.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0016"
down_revision: str | None = "0015"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

INDEX = "uq_routine_step_pauses_one_open"


def upgrade() -> None:
    op.add_column(
        "routine_step_pauses",
        sa.Column("reason", sa.String(10), nullable=False, server_default=sa.text("'referral'")),
    )
    op.alter_column("routine_step_pauses", "reason", server_default=None)
    op.create_check_constraint(
        op.f("routine_step_pauses_reason_check"),
        "routine_step_pauses",
        "reason IN ('referral', 'safety')",
    )
    op.drop_index(INDEX, "routine_step_pauses")
    op.create_index(
        INDEX, "routine_step_pauses", ["routine_step_id", "reason"],
        unique=True, postgresql_where=sa.text("resumed_on IS NULL"),
    )  # fmt: skip


def downgrade() -> None:
    op.execute("DELETE FROM routine_step_pauses WHERE reason = 'safety'")
    op.drop_index(INDEX, "routine_step_pauses")
    op.create_index(
        INDEX, "routine_step_pauses", ["routine_step_id"],
        unique=True, postgresql_where=sa.text("resumed_on IS NULL"),
    )  # fmt: skip
    op.drop_constraint(op.f("routine_step_pauses_reason_check"), "routine_step_pauses")
    op.drop_column("routine_step_pauses", "reason")
