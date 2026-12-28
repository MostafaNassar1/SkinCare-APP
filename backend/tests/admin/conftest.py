from collections.abc import Callable

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.core.security import create_access_token, hash_password
from app.models import Admin

PASSWORD = "admin-password-12"


def add_admin(db: Session, name: str, email: str, role: str) -> Admin:
    admin = Admin(full_name=name, email=email, password_hash=hash_password(PASSWORD), role=role)
    db.add(admin)
    db.commit()
    return admin


@pytest.fixture
def boss(db: Session) -> Admin:
    return add_admin(db, "Boss Admin", "boss@example.com", "super_admin")


@pytest.fixture
def moderator(db: Session) -> Admin:
    return add_admin(db, "Mod Admin", "mod@example.com", "moderator")


def headers(admin: Admin) -> dict[str, str]:
    return {"Authorization": f"Bearer {create_access_token(admin.id, 'admin')}"}


def log_in(client: TestClient, email: str, password: str = PASSWORD):
    return client.post("/admin/auth/login", json={"email": email, "password": password})


@pytest.fixture
def as_boss(client: TestClient, boss: Admin) -> Callable:
    """as_boss("GET", "/admin/admins", json=...)"""
    return lambda method, path, **kw: client.request(method, path, headers=headers(boss), **kw)
