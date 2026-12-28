"""A notification for users whose routine step an admin's change paused

Revision ID: 0027
Revises: 0026
Create Date: 2026-12-28

Phase 7 Step 3: when an admin flags an ingredient as unsafe in pregnancy, the steps that hold it are
paused in every affected routine. Those users did nothing themselves, so they are told (the
student's decision, 2026-12-28). notifications.type gets "routine_paused".

Downgrade: these notifications are deleted first (the old type list cannot hold them).

Written by hand (autogenerate does not see CHECK constraints).
"""

from collections.abc import Sequence

from alembic import op

revision: str = "0027"
down_revision: str | None = "0026"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

OLD_TYPES = ("reminder", "weather_alert", "achievement", "appointment_update", "event_reminder")
NEW_TYPES = (*OLD_TYPES, "routine_paused")


def _types(values: tuple[str, ...]) -> str:
    return "type IN ({})".format(", ".join(f"'{v}'" for v in values))


def upgrade() -> None:
    op.drop_constraint(op.f("notifications_type_check"), "notifications", type_="check")
    op.create_check_constraint(op.f("notifications_type_check"), "notifications", _types(NEW_TYPES))


def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE type = 'routine_paused'")
    op.drop_constraint(op.f("notifications_type_check"), "notifications", type_="check")
    op.create_check_constraint(op.f("notifications_type_check"), "notifications", _types(OLD_TYPES))
