import io
from datetime import UTC, datetime, timedelta

import numpy as np
import pytest
from PIL import Image
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.controllers import scan_controller
from app.models import ScanPhotoDeletion, ScanResult, ScanResultConcern
from app.routes import scan_routes
from app.services import concern_explanation_service, concern_service, scan_service
from app.services.skin_ai.model_files import ModelsUnavailable
from app.services.skin_ai.photo_checks import MESSAGES
from tests.scans.conftest import (
    FACE,
    KEPT_HEIGHT,
    KEPT_WIDTH,
    analysis,
    placement,
    spot,
)

ACNE = [spot(x=700), spot(x=800, type="whitehead"), spot(x=900, type="whitehead")]


def count(db: Session, model) -> int:
    return db.scalar(select(func.count()).select_from(model))


# ---------- a new scan ----------


def test_a_scan_is_saved_and_answered(scan, ai, storage, db, app_user):
    ai.result = analysis(ACNE, percent=1.5, level="mild")
    response = scan(b"the photo")
    assert response.status_code == 201, response.text
    body = response.json()
    assert ai.photos == [b"the photo"]
    assert [(c["name"], c["severity"], c["source"]) for c in body["concerns"]] == [
        ("acne", "mild", "photo"), ("wrinkles", "mild", "photo"), ("whiteheads", "mild", "photo"),
    ]  # fmt: skip
    assert body["concerns"][0]["display_name"] == "Acne"
    assert body["detected_spots"]["count"] == 3
    assert body["detected_spots"]["message"] == "3 visible spots detected."
    assert [s["type"] for s in body["detected_spots"]["spots"]] == [None, "whitehead", "whitehead"]
    assert body["wrinkles"]["percent"] == 1.5
    assert body["model_version"] == "test-1" and body["see_dermatologist"] is False
    assert body["dermatologist_message"] is None
    assert body["spot_count"] == body["detected_spots"]["count"]
    assert body["low_detail"] is False and body["note"] is None
    assert "not a medical opinion" in body["disclaimer"]

    saved = db.scalar(select(ScanResult))
    assert saved.user_id == app_user.id and saved.id == body["id"]
    assert saved.image_public_id in storage.photos
    confidences = db.scalars(select(ScanResultConcern.confidence_score)).all()
    assert all(0 < float(c) <= 1 for c in confidences)


def test_the_scan_feeds_the_recommendations(scan, ai, db, app_user):
    ai.result = analysis(ACNE)
    scan_id = scan().json()["id"]
    current = concern_service.current_concerns(db, app_user)
    assert current.scan_result_id == scan_id
    assert current.concerns == {"acne": "mild", "whiteheads": "mild"}


def test_a_clear_photo_replaces_the_concerns_of_the_last_one(scan, ai, db, app_user):
    ai.result = analysis(ACNE)
    scan()
    ai.result = analysis()
    body = scan().json()
    assert body["concerns"] == []
    assert body["detected_spots"]["message"] == "No visible spots detected in this photo."
    assert concern_service.current_concerns(db, app_user).concerns == {}


@pytest.mark.parametrize(
    ("spots", "message"),
    [([spot()], "1 visible spot detected."), ([spot()] * 2, "2 visible spots detected.")],
)
def test_one_or_two_spots_are_shown_but_not_called_acne(scan, ai, spots, message):
    ai.result = analysis(spots)
    body = scan().json()
    assert body["concerns"] == [] and body["detected_spots"]["message"] == message
    assert len(body["detected_spots"]["spots"]) == len(spots)


def test_faint_and_huge_spots_are_kept_in_the_record_but_not_drawn(scan, ai, db):
    ai.result = analysis([spot(), spot(confidence=0.15), spot(size=160)])
    assert scan().json()["detected_spots"]["count"] == 1
    raw = db.scalar(select(ScanResult.raw_model_output))
    assert [(s["drawn"], s["counted"]) for s in raw["spots"]] == [
        (True, True), (False, True), (False, False),
    ]  # fmt: skip


def test_severe_acne_refers_to_a_dermatologist(scan, ai):
    ai.result = analysis([spot()] * 80)
    body = scan().json()
    assert body["concerns"][0]["severity"] == "severe" and body["see_dermatologist"] is True
    # the same advice as the quiz result's, in the server's words
    assert body["dermatologist_message"] == concern_explanation_service.SEVERE_ADVICE


def test_the_list_shows_the_spots_drawn(scan, ai, client, user_headers):
    ai.result = analysis(ACNE)
    scan()
    [listed] = client.get("/me/scans", headers=user_headers).json()["scans"]
    assert listed["spot_count"] == 3


def test_the_low_detail_note(scan, ai):
    ai.low_detail = True
    body = scan().json()
    assert body["low_detail"] is True and "Move closer" in body["note"]


def test_positions_are_shares_of_the_kept_photo(scan, ai):
    ai.result = analysis([spot(x=100 + 350, y=510, size=28)])
    body = scan().json()
    assert (body["photo"]["width"], body["photo"]["height"]) == (KEPT_WIDTH, KEPT_HEIGHT)
    (dot,) = body["detected_spots"]["spots"]
    assert dot["x"] == pytest.approx(0.25) and dot["y"] == pytest.approx(0.25)
    assert dot["radius"] == pytest.approx(14 / KEPT_WIDTH, abs=0.0001)


def test_wrinkle_lines_come_back_where_they_are_on_the_photo(scan, ai):
    """A mark drawn at a known face point must be returned at that point."""
    where = placement()
    x, y = FACE.x + 500, FACE.y + 300  # in the photo
    in_crop = (np.array([x, y]) - [where.left, where.top]) * where.shrink
    sx, sy = where.matrix[:, :2] @ in_crop + where.matrix[:, 2]
    marks = np.zeros((512, 512), bool)
    marks[int(sy) - 1 : int(sy) + 2, int(sx) - 20 : int(sx) + 21] = True
    ai.result = analysis(percent=2.0, level="mild", marks=marks)
    (line,) = scan().json()["wrinkles"]["lines"]
    middle = np.mean(line, axis=0)
    assert middle == pytest.approx([(x - 100) / KEPT_WIDTH, y / KEPT_HEIGHT], abs=0.005)
    assert np.ptp(np.array(line)[:, 0]) > 5 * np.ptp(np.array(line)[:, 1])


def test_only_the_face_area_is_kept_and_nothing_hidden(scan, storage):
    scan()
    (jpeg,) = storage.photos.values()
    with Image.open(io.BytesIO(jpeg)) as kept:
        assert kept.format == "JPEG" and kept.size == (KEPT_WIDTH, KEPT_HEIGHT)
        assert len(kept.getexif()) == 0


def test_photo_names_are_random_and_tell_nothing(scan, storage, app_user):
    scan()
    scan()
    first, second = storage.photos
    assert first != second and len(first.rsplit("/", 1)[1]) == 32


def test_the_photo_link_expires_soon_and_is_never_cached(scan):
    response = scan()
    expires = datetime.fromisoformat(response.json()["photo"]["expires_at"])
    assert timedelta(minutes=8) < expires - datetime.now(UTC) <= timedelta(minutes=10)
    assert str(int(expires.timestamp())) in response.json()["photo"]["url"]
    assert response.headers["cache-control"] == "no-store"


# ---------- refused and unavailable ----------


def test_every_problem_of_a_refused_photo_is_told(scan, ai, db, storage):
    ai.refuse = ("face_turned", "photo_too_dark")
    response = scan()
    error = response.json()["error"]
    assert response.status_code == 422 and error["code"] == "photo_refused"
    assert error["message"] == MESSAGES["face_turned"]
    assert [p["code"] for p in error["details"]["problems"]] == ["face_turned", "photo_too_dark"]
    assert count(db, ScanResult) == 0 and count(db, ScanPhotoDeletion) == 0
    assert storage.photos == {}


def test_without_models_scans_are_unavailable(scan, monkeypatch, caplog):
    def missing():
        raise ModelsUnavailable("C:/secret/path is missing")

    monkeypatch.setattr(scan_controller, "get_analyzer", missing)
    response = scan()
    assert response.status_code == 503
    assert response.json()["error"]["code"] == "scan_unavailable"
    assert "secret" not in response.text


def test_the_real_analyzer_is_off_in_tests(client, user_headers):
    response = client.post("/me/scans", content=b"x", headers=user_headers)
    assert response.status_code == 503


def test_a_failed_upload_saves_no_scan_and_is_cleaned_up_later(scan, storage, db):
    storage.fail = True
    response = scan()
    assert response.status_code == 503
    assert response.json()["error"]["code"] == "scan_unavailable"
    assert count(db, ScanResult) == 0
    waiting = db.scalar(select(ScanPhotoDeletion))  # the upload may have half worked
    assert waiting.due_at > datetime.now(UTC) + timedelta(minutes=50)


def test_a_crash_after_the_upload_leaves_the_photo_to_the_clean_up(scan, storage, db, monkeypatch):
    def crash(*args):
        raise RuntimeError("stopped")

    monkeypatch.setattr(scan_service, "_raw", crash)
    assert scan().status_code == 500
    assert len(storage.photos) == 1 and count(db, ScanResult) == 0
    assert set(db.scalars(select(ScanPhotoDeletion.public_id))) == set(storage.photos)


def test_a_saved_scan_is_not_waiting_for_deletion(scan, db):
    scan()
    assert count(db, ScanPhotoDeletion) == 0


# ---------- the upload itself ----------


def test_a_body_over_the_limit_is_refused_without_scanning(scan, ai, monkeypatch):
    monkeypatch.setattr(scan_routes, "MAX_BYTES", 10)
    response = scan(b"x" * 11)
    assert response.status_code == 422
    assert response.json()["error"]["details"]["problems"][0]["code"] == "photo_too_large"
    assert scan(b"x" * 10).status_code == 201
    assert ai.photos == [b"x" * 10]


def test_a_body_without_a_declared_size_is_limited_too(client, user_headers, ai, monkeypatch):
    monkeypatch.setattr(scan_routes, "MAX_BYTES", 10)
    pieces = (b"xxxx" for _ in range(100))
    response = client.post("/me/scans", content=pieces, headers=user_headers)
    assert response.status_code == 422 and ai.photos == []


@pytest.mark.parametrize(
    ("method", "path"),
    [("post", "/me/scans"), ("get", "/me/scans"), ("get", "/me/scans/1"),
     ("delete", "/me/scans/1")],
)  # fmt: skip
def test_a_token_is_needed(client, method, path, ai):
    assert getattr(client, method)(path).status_code == 401
    assert ai.photos == []


def test_the_docs_offer_a_file_upload(client):
    body = client.get("/openapi.json").json()["paths"]["/me/scans"]["post"]["requestBody"]
    assert body["content"]["image/jpeg"]["schema"]["format"] == "binary"


# ---------- past scans ----------


def test_a_past_scan_reads_the_same(scan, ai, client, user_headers):
    ai.result = analysis(ACNE, percent=1.5, level="mild")
    created = scan().json()
    for only_new in ("new_achievements", "referral_needs_choice"):
        created.pop(only_new)
    again = client.get(f"/me/scans/{created['id']}", headers=user_headers)
    assert again.headers["cache-control"] == "no-store"
    later = again.json()
    for answer in (created, later):
        answer.pop("photo")  # its link is signed again
    assert later == created


def test_the_list_is_newest_first_in_pages(scan, client, user_headers):
    ids = [scan().json()["id"] for _ in range(5)]
    seen, before = [], None
    for expected in (2, 2, 1):
        params = {"limit": 2} | ({"before_id": before} if before else {})
        page = client.get("/me/scans", params=params, headers=user_headers).json()
        assert len(page["scans"]) == expected
        seen += [s["id"] for s in page["scans"]]
        before = page["next_before_id"]
    assert seen == ids[::-1] and before is None


def test_no_scans_yet(client, user_headers):
    page = client.get("/me/scans", headers=user_headers)
    assert page.json() == {"scans": [], "next_before_id": None}


@pytest.mark.parametrize("params", [{"limit": 0}, {"limit": 51}, {"before_id": 0}, {"limit": "x"}])
def test_bad_list_parameters(client, user_headers, params):
    assert client.get("/me/scans", params=params, headers=user_headers).status_code == 422


def test_another_users_scans_do_not_exist(scan, client, user_headers, other_headers, db):
    scan_id = scan().json()["id"]
    for method in (client.get, client.delete):
        response = method(f"/me/scans/{scan_id}", headers=other_headers)
        assert response.status_code == 404
        assert response.json()["error"]["code"] == "scan_not_found"
    assert client.get("/me/scans", headers=other_headers).json()["scans"] == []
    assert count(db, ScanResult) == 1


# ---------- deleting ----------


def test_deleting_a_scan_queues_its_photo(scan, client, user_headers, db, storage):
    scan_id = scan().json()["id"]
    assert client.delete(f"/me/scans/{scan_id}", headers=user_headers).status_code == 204
    assert client.get(f"/me/scans/{scan_id}", headers=user_headers).status_code == 404
    assert client.delete(f"/me/scans/{scan_id}", headers=user_headers).status_code == 404
    assert count(db, ScanResultConcern) == 0
    assert list(db.scalars(select(ScanPhotoDeletion.public_id))) == list(storage.photos)


def test_deleting_the_account_queues_every_photo(scan, client, user_headers, db, storage):
    scan()
    scan()
    response = client.request(
        "DELETE", "/me", json={"password": "long-enough-1"}, headers=user_headers
    )
    assert response.status_code in (200, 204), response.text
    assert count(db, ScanResult) == 0
    assert set(db.scalars(select(ScanPhotoDeletion.public_id))) == set(storage.photos)


def test_the_answers_never_promise_health(scan, ai):
    ai.result = analysis([spot()] * 80, percent=3.0, level="moderate")
    for word in ("healthy", "disease", "diagnos", "cure", "all pimples"):
        assert word not in scan().text.lower()
