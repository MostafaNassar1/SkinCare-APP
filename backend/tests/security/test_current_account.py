"""get_current_user / get_current_admin, tested through a small test-only app."""

from collections.abc import Generator
from datetime import timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.core.dependencies import CurrentAdmin, CurrentSuperAdmin, CurrentUser, get_db
from app.core.security import create_access_token
from app.main import create_app
from app.models import Admin, Clinic, User

# A separate copy of the app with one extra route per dependency, so no test-only routes are
# added to the real app
protected_app = create_app()


@protected_app.get("/user-only")
def user_only(user: CurrentUser):
    return {"id": user.id}


@protected_app.get("/admin-only")
def admin_only(admin: CurrentAdmin):
    return {"id": admin.id}


@protected_app.get("/super-admin-only")
def super_admin_only(admin: CurrentSuperAdmin):
    return {"id": admin.id}


@pytest.fixture
def api(db: Session) -> Generator[TestClient, None, None]:
    protected_app.dependency_overrides[get_db] = lambda: db
    with TestClient(protected_app) as test_client:
        yield test_client
    protected_app.dependency_overrides.clear()


@pytest.fixture
def user(db: Session) -> User:
    user = User(full_name="Test User", email="user@example.com", password_hash="hash")
    db.add(user)
    db.flush()
    return user


@pytest.fixture
def admin(db: Session) -> Admin:
    admin = Admin(full_name="Test Admin", email="admin@example.com", password_hash="hash")
    db.add(admin)
    db.flush()
    return admin


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


# ---------- Valid tokens ----------


def test_user_token_gives_access_to_user_route(api: TestClient, user: User):
    response = api.get("/user-only", headers=bearer(create_access_token(user.id, "user")))

    assert response.status_code == 200
    assert response.json() == {"id": user.id}


def test_admin_token_gives_access_to_admin_route(api: TestClient, admin: Admin):
    response = api.get("/admin-only", headers=bearer(create_access_token(admin.id, "admin")))

    assert response.status_code == 200
    assert response.json() == {"id": admin.id}


# ---------- Rejected with 401 ----------


@pytest.mark.parametrize("path", ["/user-only", "/admin-only"])
def test_missing_token_is_rejected(api: TestClient, path: str):
    response = api.get(path)

    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"
    assert response.json()["error"]["code"] == "unauthorized"


def test_garbage_token_is_rejected(api: TestClient):
    assert api.get("/user-only", headers=bearer("not-a-jwt")).status_code == 401


def test_non_bearer_scheme_is_rejected(api: TestClient, user: User):
    token = create_access_token(user.id, "user")
    response = api.get("/user-only", headers={"Authorization": f"Basic {token}"})

    assert response.status_code == 401


def test_expired_token_is_rejected(api: TestClient, user: User):
    token = create_access_token(user.id, "user", expires_delta=timedelta(seconds=-1))
    assert api.get("/user-only", headers=bearer(token)).status_code == 401


def test_user_token_cannot_open_admin_route(api: TestClient, user: User, admin: Admin):
    # even when an admin with the same id exists
    token = create_access_token(admin.id, "user")
    assert api.get("/admin-only", headers=bearer(token)).status_code == 401


def test_admin_token_cannot_open_user_route(api: TestClient, admin: Admin):
    token = create_access_token(admin.id, "admin")
    assert api.get("/user-only", headers=bearer(token)).status_code == 401


def test_token_of_deleted_account_is_rejected(api: TestClient, db: Session, user: User):
    token = create_access_token(user.id, "user")
    db.delete(user)
    db.flush()

    assert api.get("/user-only", headers=bearer(token)).status_code == 401


# ---------- Rejected with 403 ----------


def test_disabled_user_is_forbidden(api: TestClient, db: Session, user: User):
    user.is_active = False
    db.flush()

    response = api.get("/user-only", headers=bearer(create_access_token(user.id, "user")))

    assert response.status_code == 403
    assert response.json()["error"] == {
        "code": "account_disabled",
        "message": "Account is disabled",
        "details": None,
    }


def test_disabled_admin_is_forbidden(api: TestClient, db: Session, admin: Admin):
    admin.is_active = False
    db.flush()

    response = api.get("/admin-only", headers=bearer(create_access_token(admin.id, "admin")))

    assert response.status_code == 403


# ---------- Admin roles ----------


def open_as(api: TestClient, path: str, admin: Admin):
    return api.get(path, headers=bearer(create_access_token(admin.id, "admin")))


def test_moderator_opens_admin_pages_but_not_super_admin_ones(api: TestClient, admin: Admin):
    assert admin.role == "moderator"
    assert open_as(api, "/admin-only", admin).status_code == 200

    response = open_as(api, "/super-admin-only", admin)

    assert response.status_code == 403
    assert response.json()["error"]["code"] == "super_admin_required"


def test_a_demotion_works_at_once_with_the_same_token(api: TestClient, db: Session, admin: Admin):
    admin.role = "super_admin"
    db.flush()
    headers = bearer(create_access_token(admin.id, "admin"))
    assert api.get("/super-admin-only", headers=headers).status_code == 200

    admin.role = "moderator"
    db.flush()

    assert api.get("/super-admin-only", headers=headers).status_code == 403


@pytest.mark.parametrize("path", ["/admin-only", "/super-admin-only"])
def test_clinic_manager_opens_nothing(api: TestClient, db: Session, admin: Admin, path: str):
    clinic = Clinic(name="Clinic", latitude=33.89, longitude=35.5, source="admin_added")
    db.add(clinic)
    db.flush()
    admin.role, admin.clinic_id = "clinic_manager", clinic.id
    db.flush()

    response = open_as(api, path, admin)

    assert response.status_code == 403
    assert response.json()["error"]["code"] == "role_not_allowed"


def test_disabled_super_admin_is_forbidden(api: TestClient, db: Session, admin: Admin):
    admin.role, admin.is_active = "super_admin", False
    db.flush()

    assert open_as(api, "/super-admin-only", admin).json()["error"]["code"] == "account_disabled"


@pytest.mark.parametrize("path", ["/admin-only", "/super-admin-only"])
def test_app_user_opens_no_admin_page(api: TestClient, user: User, path: str):
    headers = bearer(create_access_token(user.id, "user"))
    assert api.get(path, headers=headers).status_code == 401
