"""Admins: a password set by someone else is temporary

Revision ID: 0026
Revises: 0025
Create Date: 2026-12-27

A super admin gives a new admin (or one who forgot theirs) a password, so two people know it and
the audit log could not prove who was logged in. While must_change_password is true, the admin can
only choose their own password. Existing admins typed theirs themselves (create_admin): false.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0026"
down_revision: str | None = "0025"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "admins",
        sa.Column("must_change_password", sa.Boolean(), server_default=sa.false(), nullable=False),
    )


def downgrade() -> None:
    op.drop_column("admins", "must_change_password")
