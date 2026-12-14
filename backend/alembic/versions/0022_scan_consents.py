"""Scan consent recorded on the server

Revision ID: 0022
Revises: 0021
Create Date: 2026-12-14

scan_consents: who agreed to the face scan, when, and to which version of the text (screen 42;
decision B of 2026-12-02). POST /me/scans is refused without an agreement to the current version.
Rows are never deleted while the account exists (proof); a withdrawal sets withdrawn_at. At most
one agreement in force per user.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0022"
down_revision: str | None = "0021"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "scan_consents",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column(
            "agreed_at", sa.DateTime(timezone=True), nullable=False,
            server_default=sa.text("CURRENT_TIMESTAMP"),
        ),
        sa.Column("withdrawn_at", sa.DateTime(timezone=True), nullable=True),
        sa.PrimaryKeyConstraint("id", name=op.f("scan_consents_pkey")),
        sa.ForeignKeyConstraint(
            ["user_id"], ["users.id"], name=op.f("scan_consents_user_id_fkey"), ondelete="CASCADE"
        ),
        sa.CheckConstraint("version >= 1", name=op.f("scan_consents_version_check")),
        sa.CheckConstraint(
            "withdrawn_at IS NULL OR withdrawn_at >= agreed_at",
            name=op.f("scan_consents_dates_check"),
        ),
    )  # fmt: skip
    op.create_index("idx_scan_consents_user_id", "scan_consents", ["user_id"])
    op.create_index(
        "uq_scan_consents_one_open", "scan_consents", ["user_id"],
        unique=True, postgresql_where=sa.text("withdrawn_at IS NULL"),
    )  # fmt: skip


def downgrade() -> None:
    op.drop_table("scan_consents")
