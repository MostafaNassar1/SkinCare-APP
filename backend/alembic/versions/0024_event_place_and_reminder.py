"""Personal calendar events: an optional place and a reminder 2 hours before

Revision ID: 0024
Revises: 0023
Create Date: 2026-12-25

The student's request after the real-phone test (2026-12-25): a personal event (not an
appointment) can be at a place of the map, a pharmacy too (e.g. "Buy the new sunscreen"), and
should be reminded 2 hours before, like an appointment.

- calendar_events.clinic_id: the place, optional. ON DELETE SET NULL: places are only made inactive
  by the OpenStreetMap refresh, but if one were deleted, the event stays without its place.
- calendar_events.remind_before: false for the events that already exist (they were made without
  a reminder: nobody gets a surprise push); the app sends true for new events unless switched off.
- notifications.type gets "event_reminder" (a tapped one opens the event).

Downgrade: event reminders are deleted first (the old type list cannot hold them).

Written by hand (autogenerate does not see CHECK constraints).
"""

from collections.abc import Sequence

import sqlalchemy as sa

from alembic import op

revision: str = "0024"
down_revision: str | None = "0023"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

OLD_TYPES = ("reminder", "weather_alert", "achievement", "appointment_update")
NEW_TYPES = (*OLD_TYPES, "event_reminder")


def _types(values: tuple[str, ...]) -> str:
    return "type IN ({})".format(", ".join(f"'{v}'" for v in values))


def upgrade() -> None:
    op.add_column("calendar_events", sa.Column("clinic_id", sa.Integer(), nullable=True))
    op.create_foreign_key(
        op.f("calendar_events_clinic_id_fkey"),
        "calendar_events",
        "clinics",
        ["clinic_id"],
        ["id"],
        ondelete="SET NULL",
    )
    op.add_column(
        "calendar_events",
        sa.Column("remind_before", sa.Boolean(), server_default=sa.false(), nullable=False),
    )
    op.drop_constraint(op.f("notifications_type_check"), "notifications", type_="check")
    op.create_check_constraint(op.f("notifications_type_check"), "notifications", _types(NEW_TYPES))


def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE type = 'event_reminder'")
    op.drop_constraint(op.f("notifications_type_check"), "notifications", type_="check")
    op.create_check_constraint(op.f("notifications_type_check"), "notifications", _types(OLD_TYPES))
    op.drop_column("calendar_events", "remind_before")
    op.drop_constraint(op.f("calendar_events_clinic_id_fkey"), "calendar_events", type_="foreignkey")
    op.drop_column("calendar_events", "clinic_id")
