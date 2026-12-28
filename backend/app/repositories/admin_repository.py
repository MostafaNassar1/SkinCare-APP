from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Admin


def get_by_id(db: Session, admin_id: int) -> Admin | None:
    return db.get(Admin, admin_id)


def get_by_email(db: Session, email: str) -> Admin | None:
    # LOWER(email) matches the case-insensitive unique index uq_admins_email_lower
    return db.scalar(select(Admin).where(func.lower(Admin.email) == email.lower()))


def list_all(db: Session) -> list[Admin]:
    """Active accounts first, then by name."""
    return list(
        db.scalars(select(Admin).order_by(Admin.is_active.desc(), Admin.full_name, Admin.id))
    )


def lock(db: Session, ids: set[int]) -> list[Admin]:
    """Lock these accounts until the commit and read them again. Always in the same order, so two
    requests can never wait for each other."""
    return list(
        db.scalars(
            select(Admin)
            .where(Admin.id.in_(ids))
            .order_by(Admin.id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )
    )


def create(
    db: Session,
    *,
    full_name: str,
    email: str,
    password_hash: str,
    role: str,
    must_change_password: bool = False,
) -> Admin:
    admin = Admin(
        full_name=full_name,
        email=email,
        password_hash=password_hash,
        role=role,
        must_change_password=must_change_password,
    )
    db.add(admin)
    db.flush()
    return admin
