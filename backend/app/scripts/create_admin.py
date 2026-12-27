r"""Create an admin account (e.g. the first super admin) from the command line.

    cd backend; .venv\Scripts\activate
    python -m app.scripts.create_admin --name "Full Name" --email you@example.com
    python -m app.scripts.create_admin --name "..." --email ... --role moderator

The password is typed twice without being shown, so it never appears on screen, in the shell
history or in any file.
"""

import argparse
import getpass
import sys
from typing import Annotated

from pydantic import BaseModel, Field, ValidationError, field_validator
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.security import hash_password
from app.db.session import SessionLocal
from app.models import Admin
from app.models.choices import DASHBOARD_ROLES
from app.repositories import admin_repository
from app.schemas.auth import FullName, NewEmail, NewPassword

# stricter than the 8 required for app users: an admin account can change the rules for everyone
ADMIN_PASSWORD_MIN_LENGTH = 12


class NewAdmin(BaseModel):
    full_name: FullName
    email: NewEmail
    password: Annotated[NewPassword, Field(min_length=ADMIN_PASSWORD_MIN_LENGTH)]
    role: str = "super_admin"

    @field_validator("role")
    @classmethod
    def known_role(cls, value: str) -> str:
        if value not in DASHBOARD_ROLES:
            raise ValueError(f"Role must be one of: {', '.join(DASHBOARD_ROLES)}")
        return value


class AdminCreationError(Exception):
    pass


def create_admin(db: Session, data: NewAdmin) -> Admin:
    if admin_repository.get_by_email(db, data.email) is not None:
        raise AdminCreationError(f"An admin with the email {data.email} already exists")
    try:
        admin = admin_repository.create(
            db,
            full_name=data.full_name,
            email=data.email,
            password_hash=hash_password(data.password),
            role=data.role,
        )
        db.commit()
    except IntegrityError:
        db.rollback()
        raise AdminCreationError("Could not create the admin") from None
    return admin


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Create an admin account.")
    parser.add_argument("--name", required=True, help="full name")
    parser.add_argument("--email", required=True)
    parser.add_argument("--role", default="super_admin", choices=DASHBOARD_ROLES)
    args = parser.parse_args(argv)

    password = getpass.getpass(f"Password (at least {ADMIN_PASSWORD_MIN_LENGTH} characters): ")
    if getpass.getpass("Repeat the password: ") != password:
        print("The passwords do not match.", file=sys.stderr)
        return 1

    try:
        data = NewAdmin(
            full_name=args.name,
            email=args.email,
            password=password,
            role=args.role,
        )
    except ValidationError as exc:
        for error in exc.errors():
            field = ".".join(str(part) for part in error["loc"]) or "input"
            print(f"{field}: {error['msg']}", file=sys.stderr)
        return 1

    with SessionLocal() as db:
        try:
            admin = create_admin(db, data)
        except AdminCreationError as exc:
            print(exc, file=sys.stderr)
            return 1
        print(f"Created {admin.role} #{admin.id}: {admin.full_name} <{admin.email}>")
    return 0


if __name__ == "__main__":
    sys.exit(main())
