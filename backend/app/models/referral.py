from datetime import datetime

from sqlalchemy import ForeignKey, String, Text, text
from sqlalchemy.dialects.postgresql import ARRAY
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, CreatedAt, check_in
from app.models.choices import REFERRAL_CHOICES


class Referral(Base):
    """The user was told to see a dermatologist (services/referral_service.py)."""

    __tablename__ = "referrals"
    __table_args__ = (check_in("choice", REFERRAL_CHOICES),)

    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.id", ondelete="CASCADE"), primary_key=True
    )
    # the current reasons: severe concern names and / or "changing_spot"; empty = none any more
    reasons: Mapped[list[str]] = mapped_column(ARRAY(Text), server_default=text("'{}'"))
    choice: Mapped[str | None] = mapped_column(String(10))  # None = not answered: stays paused
    asked_at: Mapped[CreatedAt]
    decided_at: Mapped[datetime | None]
