from typing import Any

from sqlalchemy import ForeignKey, Index, String, Text, UniqueConstraint, false
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, CreatedAt, IntPK, check_in
from app.models.choices import DEVICE_PLATFORMS, NOTIFICATION_TYPES


class Notification(Base):
    __tablename__ = "notifications"
    __table_args__ = (
        check_in("type", NOTIFICATION_TYPES),
        Index("idx_notifications_user_unread", "user_id", "is_read"),
        # the same automatic notification (e.g. "forecast:2026-10-17") is never stored twice
        UniqueConstraint("user_id", "dedupe_key"),
    )

    id: Mapped[IntPK]
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    type: Mapped[str] = mapped_column(String(30))
    title: Mapped[str | None] = mapped_column(String(100))  # push title (migration 0008)
    message: Mapped[str] = mapped_column(Text)
    # identifies an automatic notification, e.g. "appointment-2h:42"; NULL for one-off ones
    dedupe_key: Mapped[str | None] = mapped_column(String(100))
    is_read: Mapped[bool] = mapped_column(server_default=false())
    sent_at: Mapped[CreatedAt]
    # what a screen needs besides the text, e.g. the forecast's weather numbers (migration 0021)
    details: Mapped[dict[str, Any] | None]

    @property
    def appointment_id(self) -> int | None:
        """The appointment an appointment reminder is about, so a tap opens it (Phase 5 Step 7);
        None for every other notification and for reminders saved before it was stored."""
        return self._id_in_details("appointment_id")

    @property
    def event_id(self) -> int | None:
        """The personal calendar event an event reminder is about (migration 0024)."""
        return self._id_in_details("event_id")

    def _id_in_details(self, key: str) -> int | None:
        value = (self.details or {}).get(key)
        return value if isinstance(value, int) and not isinstance(value, bool) else None


class UserDevice(Base):
    """Firebase Cloud Messaging token (one user can have several devices)."""

    __tablename__ = "user_devices"
    __table_args__ = (
        check_in("platform", DEVICE_PLATFORMS),
        Index("idx_user_devices_user", "user_id"),
    )

    id: Mapped[IntPK]
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    fcm_token: Mapped[str] = mapped_column(String(512), unique=True)
    platform: Mapped[str] = mapped_column(String(10))
    last_seen_at: Mapped[CreatedAt]
    created_at: Mapped[CreatedAt]
