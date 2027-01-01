"""GET /privacy-notice: public, cached, and TRUE (a few promises checked against the code)."""

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.controllers import scan_controller
from app.models import ProductSuggestion, User
from app.repositories import user_repository
from app.schemas.admin_content import SuggestionOut
from app.schemas.admin_users import UserAccount
from app.services import maintenance_service, privacy_notice_service


def all_text() -> str:
    return " ".join(p for s in privacy_notice_service.SECTIONS for p in (s.title, *s.points))


def test_the_notice_is_public_and_cached(client):
    response = client.get("/privacy-notice")
    assert response.status_code == 200
    assert response.headers["cache-control"] == "public, max-age=3600"
    body = response.json()
    assert body["version"] == privacy_notice_service.VERSION
    assert body["updated_on"] == privacy_notice_service.UPDATED_ON.isoformat()
    ids = [s["id"] for s in body["sections"]]
    assert len(ids) == len(set(ids)) >= 5
    assert all(s["title"] and s["points"] for s in body["sections"])


def test_the_unverified_account_promise_matches_the_cleanup():
    assert f"after {maintenance_service.UNVERIFIED_MAX_AGE_HOURS} hours" in all_text()


def test_the_photo_link_promise_matches_the_link_lifetime():
    minutes = int(scan_controller.LINK_LIFETIME.total_seconds() // 60)
    assert f"{minutes} minutes" in all_text()


def test_every_outside_service_is_named():
    said = all_text()
    for service in ("Cloudinary", "Firebase", "Gmail", "Open-Meteo", "OpenStreetMap", "ngrok"):
        assert service in said


def test_the_notice_never_promises_a_diagnosis():
    words = all_text().lower()
    for banned in ("cure", "healthy skin"):
        assert banned not in words
    # "diagnos" only in the sentence that says the app never does it
    assert all("never diagnoses" in p for s in privacy_notice_service.SECTIONS
               for p in s.points if "diagnos" in p.lower())  # fmt: skip


def points(section_id: str) -> str:
    return " ".join(next(s for s in privacy_notice_service.SECTIONS if s.id == section_id).points)


def test_admins_see_exactly_what_the_notice_says():
    """A new field on the admin website fails here until the notice tells users about it."""
    said = {
        "id": "",  # a number without a meaning
        "full_name": "Your name",
        "email": "email",
        "created_at": "sign-up date",
        "signed_up_with": "signed up with email or Google",
        "email_verified": "your email is confirmed",
        "is_active": "account is active",
        "scans": "how many scans",
    }
    assert set(UserAccount.model_fields) == set(said)
    assert all(words in points("admins") for words in said.values())


def test_a_typed_product_name_reaches_admins_without_its_user():
    assert "names of products you type" in points("admins")
    assert not [f for f in SuggestionOut.model_fields if f in ("user_id", "email", "full_name")]


def test_a_typed_product_name_outlives_its_account_without_a_link(db: Session, app_user: User):
    db.add(ProductSuggestion(user_id=app_user.id, name="My cream", step_category="moisturize"))
    db.flush()
    user_repository.delete_account(db, app_user.id)
    db.expire_all()

    kept = db.scalars(select(ProductSuggestion)).one()

    assert (kept.name, kept.user_id) == ("My cream", None)
    assert "without any link to you" in points("keep")


def test_the_notice_says_what_disabling_means():
    assert "disables your account, its data is kept" in points("keep")
    assert "Older backups may still contain" in points("keep")
