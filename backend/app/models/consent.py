from datetime import datetime

from sqlalchemy import CheckConstraint, ForeignKey, Index, text
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, CreatedAt, IntPK


class ScanConsent(Base):
    """The user agreed to the face scan (screen 42) to one version of its text.

    Every agreement is kept as proof (who, when, which text). A withdrawal closes it
    (withdrawn_at) and stops NEW scans; scans already taken stay until the user deletes them
    (the student's choice B, 2026-12-14). A new text version asks everyone again.
    """

    __tablename__ = "scan_consents"
    __table_args__ = (
        CheckConstraint("version >= 1", name="version_check"),
        CheckConstraint("withdrawn_at IS NULL OR withdrawn_at >= agreed_at", name="dates_check"),
        Index("idx_scan_consents_user_id", "user_id"),
        # at most one agreement in force per user
        Index(
            "uq_scan_consents_one_open", "user_id", unique=True,
            postgresql_where=text("withdrawn_at IS NULL"),
        ),  # fmt: skip
    )

    id: Mapped[IntPK]
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    version: Mapped[int]
    agreed_at: Mapped[CreatedAt]
    withdrawn_at: Mapped[datetime | None]
