"""Dark spots come from the skin quiz, not from the photo

Revision ID: 0013
Revises: 0012
Create Date: 2026-11-29

The dark-patch output of the segmentation model was rejected (Phase 3 Step 4): it had learned the
clinic setting of its training photos, not the patches. Quiz v3 asks about dark patches instead.
Only the concern's detection_method changes; its rules and products stay.

Written by hand.
"""

from collections.abc import Sequence

from alembic import op

revision: str = "0013"
down_revision: str | None = "0012"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.execute(
        "UPDATE skin_concerns SET detection_method = 'questionnaire' WHERE name = 'dark_spots'"
    )


def downgrade() -> None:
    op.execute("UPDATE skin_concerns SET detection_method = 'photo' WHERE name = 'dark_spots'")
