"""Refresh tokens remember which token replaced them

Revision ID: 0018
Revises: 0017
Create Date: 2026-12-01

refresh_tokens.replaced_by_id: set when a token is rotated (not at logout). Lets the server tell a
phone that lost the answer (its replacement was never used) from a stolen token.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0018"
down_revision: str | None = "0017"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("refresh_tokens", sa.Column("replaced_by_id", sa.Integer(), nullable=True))
    op.create_foreign_key(
        op.f("refresh_tokens_replaced_by_id_fkey"),
        "refresh_tokens", "refresh_tokens", ["replaced_by_id"], ["id"], ondelete="SET NULL",
    )  # fmt: skip
    # without it, deleting an account would search the whole table once per token
    op.create_index("idx_refresh_tokens_replaced_by", "refresh_tokens", ["replaced_by_id"])


def downgrade() -> None:
    op.drop_column("refresh_tokens", "replaced_by_id")  # its index and foreign key go with it
