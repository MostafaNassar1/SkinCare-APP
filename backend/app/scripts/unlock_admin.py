r"""Lift the 15-minute login lock of an admin (after 5 wrong passwords).

    cd backend; .venv\Scripts\activate
    python -m app.scripts.unlock_admin --email you@example.com

Works on the database of the current settings and prints its name: for the production one, load
its settings first (deploy/README.md). The password itself is not changed.
"""

import argparse
import sys

from app.core.config import get_settings
from app.db.session import SessionLocal
from app.repositories import admin_repository
from app.services import login_lock_service


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Lift the login lock of an admin.")
    parser.add_argument("--email", required=True)
    args = parser.parse_args(argv)

    print(f"Database: {get_settings().db_name}")
    with SessionLocal() as db:
        if admin_repository.get_by_email(db, args.email.strip()) is None:
            print("No admin has this email.", file=sys.stderr)
            return 1
        cleared = login_lock_service.clear(db, args.email)
        db.commit()
    print("Unlocked: they can log in now." if cleared else "There was no lock on this email.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
