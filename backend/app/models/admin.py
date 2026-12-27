from datetime import datetime

from sqlalchemy import CheckConstraint, ForeignKey, Index, String, false, func, true
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base, CreatedAt, IntPK, UpdatedAt, check_in
from app.models.choices import ADMIN_ROLES


class Admin(Base):
    __tablename__ = "admins"
    __table_args__ = (
        check_in("role", ADMIN_ROLES),
        # clinic managers must have a clinic; other roles must not
        CheckConstraint("(role = 'clinic_manager') = (clinic_id IS NOT NULL)", name="check"),
    )

    id: Mapped[IntPK]
    full_name: Mapped[str] = mapped_column(String(150))
    email: Mapped[str] = mapped_column(String(255))
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(20), server_default="moderator")
    clinic_id: Mapped[int | None] = mapped_column(ForeignKey("clinics.id", ondelete="RESTRICT"))
    # soft delete keeps audit history intact
    is_active: Mapped[bool] = mapped_column(server_default=true())
    # the password was set by a super admin: they must choose their own (migration 0026)
    must_change_password: Mapped[bool] = mapped_column(server_default=false())
    created_at: Mapped[CreatedAt]
    updated_at: Mapped[UpdatedAt]


Index("uq_admins_email_lower", func.lower(Admin.email), unique=True)


class AdminLoginAttempt(Base):
    """Wrong passwords on the admin login since the last right one, per typed email (hashed).

    Emails without an account are counted too, so there is no link to admins (migration 0025).
    """

    __tablename__ = "admin_login_attempts"
    __table_args__ = (CheckConstraint("failures >= 1", name="failures_check"),)

    email_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    failures: Mapped[int]
    last_attempt_at: Mapped[datetime]
