"""An appointment may have no map place

Revision ID: 0023
Revises: 0022
Create Date: 2026-12-15

appointments.clinic_id becomes nullable: the student's decision (2026-12-15, after the Phase 6 real
run) that choosing a clinic or hospital is not required when recording an appointment. Reason:
OpenStreetMap lists only 33 doctors in Lebanon and none tagged as dermatology, so a user's own
dermatologist is often not on the map. The composite foreign key (doctor_id, clinic_id) is MATCH
SIMPLE, so a missing clinic never breaks it.

Downgrade: appointments without a place cannot be kept under NOT NULL, so they are DELETED first.

Written by hand.
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0023"
down_revision: str | None = "0022"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.alter_column("appointments", "clinic_id", existing_type=sa.Integer(), nullable=True)


def downgrade() -> None:
    op.execute("DELETE FROM appointments WHERE clinic_id IS NULL")
    op.alter_column("appointments", "clinic_id", existing_type=sa.Integer(), nullable=False)
