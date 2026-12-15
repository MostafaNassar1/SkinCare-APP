"""GET /privacy-notice: public, cached, and TRUE (a few promises checked against the code)."""

from app.controllers import scan_controller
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
