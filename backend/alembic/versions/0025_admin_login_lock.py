"""Admin login: 5 wrong passwords lock the email for 15 minutes

Revision ID: 0025
Revises: 0024
Create Date: 2026-12-27

One row per email tried on the admin login since its last success. In the database (not in the
server's memory) so that a restart never clears a lock. Emails without an account get a row too:
they must lock in the same way, or the lock would reveal which emails belong to admins. That is why
there is no foreign key to admins, and why the email is stored hashed (someone may type a password
in the wrong box).
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0025"
down_revision: str | None = "0024"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "admin_login_attempts",
        sa.Column("email_hash", sa.String(length=64), nullable=False),
        sa.Column("failures", sa.Integer(), nullable=False),
        sa.Column("last_attempt_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("failures >= 1", name=op.f("admin_login_attempts_failures_check")),
        sa.PrimaryKeyConstraint("email_hash", name=op.f("admin_login_attempts_pkey")),
    )


def downgrade() -> None:
    op.drop_table("admin_login_attempts")
