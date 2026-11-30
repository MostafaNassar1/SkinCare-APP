"""Private scan photos: no public link, and no photo is forgotten when its scan is deleted

Revision ID: 0014
Revises: 0013
Create Date: 2026-11-30

- scan_results.image_url is dropped: the photos are private, so a stored link would not work. Links
  that expire are made on request from image_public_id.
- scan_photo_deletions: photos still to be removed from Cloudinary. A trigger adds a deleted scan's
  photo, whatever deleted it (the scan itself, or the account through ON DELETE CASCADE).

Written by hand (autogenerate does not see triggers).
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0014"
down_revision: str | None = "0013"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "scan_photo_deletions",
        sa.Column("public_id", sa.String(255), nullable=False),
        sa.Column(
            "due_at", sa.DateTime(timezone=True), nullable=False,
            server_default=sa.text("CURRENT_TIMESTAMP"),
        ),
        sa.Column("attempts", sa.SmallInteger(), nullable=False, server_default=sa.text("0")),
        sa.PrimaryKeyConstraint("public_id", name=op.f("scan_photo_deletions_pkey")),
        sa.CheckConstraint("attempts >= 0", name=op.f("scan_photo_deletions_attempts_check")),
    )  # fmt: skip
    op.create_index("idx_scan_photo_deletions_due_at", "scan_photo_deletions", ["due_at"])
    op.execute("""
        CREATE FUNCTION queue_scan_photo_deletion() RETURNS TRIGGER AS $$
        BEGIN
            INSERT INTO scan_photo_deletions (public_id) VALUES (OLD.image_public_id)
            ON CONFLICT (public_id) DO UPDATE SET due_at = CURRENT_TIMESTAMP;
            RETURN OLD;
        END;
        $$ LANGUAGE plpgsql
    """)
    op.execute("""
        CREATE TRIGGER trg_scan_results_photo_deletion AFTER DELETE ON scan_results
        FOR EACH ROW EXECUTE FUNCTION queue_scan_photo_deletion()
    """)
    op.drop_column("scan_results", "image_url")


def downgrade() -> None:
    op.add_column(
        "scan_results",
        sa.Column("image_url", sa.String(500), nullable=False, server_default=sa.text("''")),
    )
    op.alter_column("scan_results", "image_url", server_default=None)
    op.execute("DROP TRIGGER trg_scan_results_photo_deletion ON scan_results")
    op.execute("DROP FUNCTION queue_scan_photo_deletion()")
    op.drop_index("idx_scan_photo_deletions_due_at", "scan_photo_deletions")
    op.drop_table("scan_photo_deletions")
